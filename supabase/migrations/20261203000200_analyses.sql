-- =====================================================================================
-- Tableaux de bord intelligents
--   * analyses_ventes() : indicateurs, entonnoir, chiffre gagné par mois, prévisions,
--     répartition par produit, meilleures opportunités, opportunités à relancer, équipe ;
--   * activite_trix_30j() : l'activité de TRIX jour par jour ;
--   * exécutées AVEC LES DROITS DU MEMBRE (security invoker) : un commercial ne compte que
--     ses opportunités, le responsable voit l'équipe. Aucun chiffre ne contourne la RLS ;
--   * nouveau sous-espace « Tableau de bord des ventes » en tête de Ventes et CRM (données).
-- =====================================================================================

insert into public.sub_spaces (id, space_id, name, position)
values ('crm_tableau_de_bord', 'ventes_crm', 'Tableau de bord des ventes', 0);

-- Nom affiché d'un membre (classement de l'équipe). Les membres ne lisent pas la fiche des
-- autres (RLS) ; ce nom n'est utilisé que pour les rôles qui voient déjà tout le CRM.
create function private.nom_affiche(p_membre uuid)
returns text language sql stable security definer set search_path = ''
as $$
  select coalesce(nullif(m.full_name, ''), m.email) from public.members m where m.id = p_membre;
$$;
revoke all on function private.nom_affiche(uuid) from public;
grant execute on function private.nom_affiche(uuid) to authenticated;

create function public.analyses_ventes()
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_mois  timestamptz := date_trunc('month', now());
  v_jours integer := coalesce((select st.relance_jours from public.agent_settings st where st.id = 1), 7);
  v_res   jsonb;
begin
  if not private.is_active_member() or public.mon_acces('ventes_crm') = 'aucun' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;

  with d as (
    select d.*, s.name as etape_nom, s.position as etape_pos, s.is_won, s.is_lost,
           coalesce(d.probability, s.default_probability) as proba,
           greatest(d.updated_at, coalesce((select max(a.occurred_at) from public.activities a
                                             where a.deal_id = d.id), d.created_at)) as dernier_suivi
      from public.deals d
      join public.pipeline_stages s on s.id = d.stage_id
     where d.archived_at is null
  ),
  ouvertes as (select * from d where not is_won and not is_lost),
  gagnees  as (select * from d where is_won)
  select jsonb_build_object(
    'kpis', jsonb_build_object(
      'pipeline_ouvert',     coalesce((select sum(amount_gnf) from ouvertes), 0),
      'pondere',             coalesce((select round(sum(amount_gnf * proba / 100.0)) from ouvertes), 0),
      'nb_ouvertes',         (select count(*) from ouvertes),
      'gagne_mois',          coalesce((select sum(amount_gnf) from gagnees where closed_at >= v_mois), 0),
      'gagne_mois_precedent', coalesce((select sum(amount_gnf) from gagnees
                                         where closed_at >= v_mois - interval '1 month' and closed_at < v_mois), 0),
      'nb_gagnees_mois',     (select count(*) from gagnees where closed_at >= v_mois),
      'taux_conversion',     (select round(100.0 * count(*) filter (where is_won) / nullif(count(*), 0))
                                from d where (is_won or is_lost) and closed_at > now() - interval '90 days'),
      'panier_moyen',        (select round(avg(amount_gnf)) from gagnees where closed_at > now() - interval '365 days'),
      'cycle_moyen_jours',   (select round(avg(extract(epoch from closed_at - created_at) / 86400))
                                from gagnees where closed_at > now() - interval '365 days'),
      'nouvelles_30j',       (select count(*) from d where created_at > now() - interval '30 days'),
      'nouvelles_30j_precedent', (select count(*) from d where created_at <= now() - interval '30 days'
                                     and created_at > now() - interval '60 days'),
      'relance_jours',       v_jours
    ),
    'entonnoir', coalesce((
      select jsonb_agg(jsonb_build_object(
               'etape', s.id, 'nom', s.name, 'probabilite', s.default_probability,
               'gagne', s.is_won, 'perdu', s.is_lost,
               'nombre', (select count(*) from d where d.stage_id = s.id),
               'montant', coalesce((select sum(amount_gnf) from d where d.stage_id = s.id), 0))
             order by s.position)
        from public.pipeline_stages s where s.archived_at is null), '[]'::jsonb),
    'gagne_par_mois', (
      select jsonb_agg(jsonb_build_object(
               'mois', to_char(m, 'YYYY-MM'),
               'montant', coalesce((select sum(amount_gnf) from gagnees
                                     where date_trunc('month', closed_at) = m), 0),
               'nombre', (select count(*) from gagnees where date_trunc('month', closed_at) = m))
             order by m)
        from generate_series(v_mois - interval '11 months', v_mois, interval '1 month') m),
    'creees_par_semaine', (
      select jsonb_agg(jsonb_build_object(
               'semaine', to_char(w, 'YYYY-MM-DD'),
               'nombre', (select count(*) from d where date_trunc('week', created_at) = w),
               'montant', coalesce((select sum(amount_gnf) from d where date_trunc('week', created_at) = w), 0))
             order by w)
        from generate_series(date_trunc('week', now()) - interval '11 weeks', date_trunc('week', now()),
                             interval '1 week') w),
    'previsions', (
      select jsonb_agg(jsonb_build_object(
               'mois', to_char(m, 'YYYY-MM'),
               'montant', coalesce((select sum(amount_gnf) from ouvertes
                                     where date_trunc('month', expected_close_date) = m), 0),
               'pondere', coalesce((select round(sum(amount_gnf * proba / 100.0)) from ouvertes
                                     where date_trunc('month', expected_close_date) = m), 0))
             order by m)
        from generate_series(v_mois, v_mois + interval '5 months', interval '1 month') m),
    'sans_date', jsonb_build_object(
      'nombre', (select count(*) from ouvertes where expected_close_date is null),
      'montant', coalesce((select sum(amount_gnf) from ouvertes where expected_close_date is null), 0)),
    'par_produit', coalesce((
      select jsonb_agg(jsonb_build_object('produit', p.id, 'nom', p.name, 'montant', x.montant,
                                          'nombre', x.nombre) order by x.montant desc)
        from (select product_id, sum(amount_gnf) as montant, count(*) as nombre
                from ouvertes group by product_id) x
        join public.products p on p.id = x.product_id), '[]'::jsonb),
    'top', coalesce((
      select jsonb_agg(t order by (t ->> 'montant')::bigint desc)
        from (select jsonb_build_object(
                       'id', o.id, 'titre', o.title, 'etape', o.etape_nom, 'montant', o.amount_gnf,
                       'probabilite', o.proba,
                       'entreprise', (select c.name from public.companies c where c.id = o.company_id),
                       'jours_sans_suivi', extract(day from now() - o.dernier_suivi)::int) as t
                from ouvertes o order by o.amount_gnf desc limit 6) z), '[]'::jsonb),
    'a_relancer', coalesce((
      select jsonb_agg(t order by (t ->> 'jours')::int desc)
        from (select jsonb_build_object(
                       'id', o.id, 'titre', o.title, 'montant', o.amount_gnf,
                       'entreprise', (select c.name from public.companies c where c.id = o.company_id),
                       'jours', extract(day from now() - o.dernier_suivi)::int) as t
                from ouvertes o
               where o.dernier_suivi < now() - make_interval(days => v_jours)
               order by o.dernier_suivi limit 6) z), '[]'::jsonb),
    'equipe', case when private.crm_lecture_tout() then coalesce((
      select jsonb_agg(jsonb_build_object(
               'nom', coalesce(private.nom_affiche(x.owner_id), 'Membre'),
               'ouvert', x.ouvert, 'gagne_trimestre', x.gagne, 'nombre', x.nombre)
             order by x.gagne desc, x.ouvert desc)
        from (select owner_id,
                     coalesce(sum(amount_gnf) filter (where not is_won and not is_lost), 0) as ouvert,
                     coalesce(sum(amount_gnf) filter (where is_won and closed_at >= date_trunc('quarter', now())), 0) as gagne,
                     count(*) filter (where not is_won and not is_lost) as nombre
                from d group by owner_id) x), '[]'::jsonb) end
  ) into v_res;
  return v_res;
end;
$$;

-- Activité de TRIX sur 30 jours (actions visibles par le membre : les siennes et celles qu'il
-- peut approuver).
create function public.activite_trix_30j()
returns jsonb
language sql stable security invoker set search_path = ''
as $$
  select jsonb_agg(jsonb_build_object(
           'jour', to_char(j, 'YYYY-MM-DD'),
           'executees', (select count(*) from public.agent_actions a
                          where date_trunc('day', a.created_at) = j and a.status = 'executee'),
           'en_attente', (select count(*) from public.agent_actions a
                           where date_trunc('day', a.created_at) = j
                             and a.status in ('en_attente', 'programmee', 'approuvee', 'prete')),
           'refusees', (select count(*) from public.agent_actions a
                         where date_trunc('day', a.created_at) = j
                           and a.status in ('refusee', 'annulee', 'expiree', 'bloquee', 'echec')))
         order by j)
    from generate_series(date_trunc('day', now()) - interval '29 days', date_trunc('day', now()),
                         interval '1 day') j
   where private.is_active_member();
$$;

revoke all on function public.analyses_ventes(), public.activite_trix_30j() from public, anon;
grant execute on function public.analyses_ventes(), public.activite_trix_30j() to authenticated;
