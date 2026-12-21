-- =====================================================================================
-- Tableau de bord › Comparaison de périodes
--   * comparer_periodes(a_debut, a_fin, b_debut, b_fin) : les mêmes indicateurs calculés sur deux
--     périodes (A = la période étudiée, B = la période de référence) à partir des vraies données ;
--   * ventes (si le rôle a accès aux ventes) : montant et nombre d'affaires gagnées, perdues,
--     nouvelles affaires, taux de transformation, panier moyen, activités, nouveaux contacts,
--     détail par produit et courbe cumulée des ventes gagnées ;
--   * facturation (si le rôle y a accès) : facturé (factures définitives émises), encaissé
--     (paiements non annulés), nombre de factures ;
--   * exécutée AVEC LES DROITS DU MEMBRE (security invoker) : la RLS filtre les lignes
--     (un commercial compare ses propres affaires).
-- =====================================================================================

-- Ventes d'une période, avec les droits de la personne connectée.
create function private.ventes_periode(p_debut date, p_fin date)
returns jsonb
language sql stable security invoker set search_path = ''
as $$
  with d as (
    select d.amount_gnf, d.created_at, d.closed_at, s.is_won, s.is_lost
      from public.deals d join public.pipeline_stages s on s.id = d.stage_id
     where d.archived_at is null
  ),
  gagnees as (select * from d where is_won and closed_at >= p_debut and closed_at < p_fin + 1),
  perdues as (select * from d where is_lost and closed_at >= p_debut and closed_at < p_fin + 1)
  select jsonb_build_object(
    'gagne_montant',    coalesce((select sum(amount_gnf) from gagnees), 0),
    'gagne_nombre',     (select count(*) from gagnees),
    'perdu_nombre',     (select count(*) from perdues),
    'perdu_montant',    coalesce((select sum(amount_gnf) from perdues), 0),
    'nouvelles_nombre', (select count(*) from d where created_at >= p_debut and created_at < p_fin + 1),
    'nouvelles_montant', coalesce((select sum(amount_gnf) from d
                                    where created_at >= p_debut and created_at < p_fin + 1), 0),
    -- Part des affaires conclues (gagnées ou perdues) qui ont été gagnées ; null si aucune conclue.
    'taux_transformation', (select case when count(*) > 0
                                        then round(100.0 * count(*) filter (where is_won) / count(*)) end
                              from (select is_won from gagnees union all select is_won from perdues) x),
    'panier_moyen',     (select round(avg(amount_gnf))::bigint from gagnees),
    'activites',        (select count(*) from public.activities a
                          where a.occurred_at >= p_debut and a.occurred_at < p_fin + 1),
    'nouveaux_contacts', (select count(*) from public.contacts c
                           where c.archived_at is null and c.created_at >= p_debut and c.created_at < p_fin + 1)
  );
$$;

-- Facturation d'une période.
create function private.facturation_periode(p_debut date, p_fin date)
returns jsonb
language sql stable security invoker set search_path = ''
as $$
  select jsonb_build_object(
    'facture', coalesce((select sum(f.net_a_payer) from public.factures f
                          where f.nature = 'definitive' and f.statut = 'emise' and f.archived_at is null
                            and f.date_facture between p_debut and p_fin), 0),
    'nb_factures', (select count(*) from public.factures f
                     where f.nature = 'definitive' and f.statut = 'emise' and f.archived_at is null
                       and f.date_facture between p_debut and p_fin),
    'encaisse', coalesce((select sum(p.montant_gnf) from public.facture_paiements p
                           where p.annule_le is null and p.date_paiement between p_debut and p_fin), 0)
  );
$$;

create function public.comparer_periodes(a_debut date, a_fin date, b_debut date, b_fin date)
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_ventes boolean;
  v_fact   boolean;
  v_duree  integer;
  v_pas    integer;
begin
  if not private.is_active_member() or private.sub_space_access('tdb_comparaison') = 'aucun' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if a_debut is null or a_fin is null or b_debut is null or b_fin is null
     or a_fin < a_debut or b_fin < b_debut
     or a_fin - a_debut > 730 or b_fin - b_debut > 730 then
    raise exception 'Périodes invalides (deux ans au plus, la fin après le début).' using errcode = '22023';
  end if;

  v_ventes := public.mon_acces('ventes_crm') <> 'aucun';
  v_fact   := public.mon_acces('facturation') <> 'aucun';
  -- Courbe : au plus ~31 points, alignés sur le jour écoulé depuis le début de chaque période.
  v_duree  := greatest(a_fin - a_debut, b_fin - b_debut) + 1;
  v_pas    := greatest(1, ceil(v_duree / 31.0)::integer);

  return jsonb_build_object(
    'a', jsonb_build_object('debut', a_debut, 'fin', a_fin),
    'b', jsonb_build_object('debut', b_debut, 'fin', b_fin),
    'ventes', case when v_ventes then jsonb_build_object(
        'a', private.ventes_periode(a_debut, a_fin),
        'b', private.ventes_periode(b_debut, b_fin)) end,
    'facturation', case when v_fact then jsonb_build_object(
        'a', private.facturation_periode(a_debut, a_fin),
        'b', private.facturation_periode(b_debut, b_fin)) end,
    'par_produit', case when v_ventes then (
        select coalesce(jsonb_agg(jsonb_build_object('produit', x.id, 'nom', x.name, 'a', x.a, 'b', x.b)
                                  order by greatest(x.a, x.b) desc, x.position), '[]'::jsonb)
          from (select p.id, p.name, p.position,
                       coalesce(sum(d.amount_gnf) filter (where d.closed_at >= a_debut and d.closed_at < a_fin + 1), 0) as a,
                       coalesce(sum(d.amount_gnf) filter (where d.closed_at >= b_debut and d.closed_at < b_fin + 1), 0) as b
                  from public.products p
                  left join (select d.* from public.deals d join public.pipeline_stages s on s.id = d.stage_id
                              where s.is_won and d.archived_at is null) d on d.product_id = p.id
                 group by p.id, p.name, p.position) x
         where x.a > 0 or x.b > 0) end,
    -- Cumul jour après jour (ventes gagnées si accès aux ventes, sinon encaissements).
    'courbe', case when v_ventes or v_fact then jsonb_build_object(
        'indicateur', case when v_ventes then 'ventes_gagnees' else 'encaissements' end,
        'pas_jours', v_pas,
        'points', (
          select jsonb_agg(jsonb_build_object(
                   'jour', j,
                   'a', case when a_debut + j <= a_fin then private.cumul_periode(v_ventes, a_debut, least(a_debut + j, a_fin)) end,
                   'b', case when b_debut + j <= b_fin then private.cumul_periode(v_ventes, b_debut, least(b_debut + j, b_fin)) end)
                 order by j)
            from (select g as j from generate_series(0, v_duree - 1, v_pas) g
                  union select v_duree - 1) jours)) end
  );
end;
$$;

-- Cumul d'une période jusqu'à un jour donné (inclus).
create function private.cumul_periode(p_ventes boolean, p_debut date, p_jusqu_a date)
returns bigint
language sql stable security invoker set search_path = ''
as $$
  select case when p_ventes then
    (select coalesce(sum(d.amount_gnf), 0)::bigint
       from public.deals d join public.pipeline_stages s on s.id = d.stage_id
      where s.is_won and d.archived_at is null and d.closed_at >= p_debut and d.closed_at < p_jusqu_a + 1)
  else
    (select coalesce(sum(p.montant_gnf), 0)::bigint from public.facture_paiements p
      where p.annule_le is null and p.date_paiement between p_debut and p_jusqu_a)
  end;
$$;

revoke all on function private.ventes_periode(date, date) from public;
revoke all on function private.facturation_periode(date, date) from public;
revoke all on function private.cumul_periode(boolean, date, date) from public;
grant execute on function private.ventes_periode(date, date) to authenticated;
grant execute on function private.facturation_periode(date, date) to authenticated;
grant execute on function private.cumul_periode(boolean, date, date) to authenticated;

revoke all on function public.comparer_periodes(date, date, date, date) from public, anon;
grant execute on function public.comparer_periodes(date, date, date, date) to authenticated;
