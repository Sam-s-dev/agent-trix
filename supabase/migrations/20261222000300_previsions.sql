-- =====================================================================================
-- Ventes et CRM › Prévisions
--   * previsions_ventes(p_mois, p_produit, p_responsable) : la prévision pondérée
--     (montant × probabilité, celle de l'opportunité ou à défaut celle de l'étape) des
--     opportunités ouvertes, par mois de signature prévue (plus « en retard » et « sans date »),
--     classée en engagé (≥ 70 %), probable (40–69 %) et possible (< 40 %) ; par produit, par
--     étape, par responsable ; calibration sur les 365 derniers jours (taux réel de réussite,
--     cycle, panier) et prévision « ajustée au taux réel » quand il y a assez d'historique ;
--     liste des opportunités à fiabiliser (date dépassée ou absente, montant nul, sans suivi).
--   * exécutée AVEC LES DROITS DU MEMBRE (security invoker) : la RLS des opportunités décide
--     (un commercial : ses propres opportunités). Lecture seule.
-- =====================================================================================

create function public.previsions_ventes(
  p_mois        integer default 6,
  p_produit     text default null,
  p_responsable uuid default null)
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_debut date := date_trunc('month', current_date)::date;
  v_fin   date;
begin
  if not private.is_active_member() or private.sub_space_access('crm_previsions') = 'aucun' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if p_mois is null or p_mois < 1 or p_mois > 12 then
    raise exception 'Horizon invalide.' using errcode = '22023';
  end if;
  v_fin := (v_debut + make_interval(months => p_mois))::date;  -- exclu

  return (
    with ouvertes as (
      select d.id, d.title, d.product_id, d.stage_id, d.amount_gnf, d.expected_close_date,
             d.owner_id, d.company_id, d.created_at,
             coalesce(d.probability, s.default_probability)::int as proba,
             d.probability is not null as proba_perso,
             s.name as etape, s.position as etape_pos, s.default_probability as proba_etape,
             round(d.amount_gnf * coalesce(d.probability, s.default_probability) / 100.0)::bigint as pondere,
             case when d.expected_close_date is null then 'sans_date'
                  when d.expected_close_date < current_date then 'en_retard'
                  when d.expected_close_date >= v_fin then 'plus_tard'
                  else to_char(d.expected_close_date, 'YYYY-MM') end as tranche,
             case when coalesce(d.probability, s.default_probability) >= 70 then 'engage'
                  when coalesce(d.probability, s.default_probability) >= 40 then 'probable'
                  else 'possible' end as categorie
        from public.deals d
        join public.pipeline_stages s on s.id = d.stage_id
       where d.archived_at is null and not s.is_won and not s.is_lost
         and (p_produit is null or d.product_id = p_produit)
         and (p_responsable is null or d.owner_id = p_responsable)
    ),
    fermees as (
      select d.product_id, s.is_won, d.amount_gnf,
             extract(epoch from (d.closed_at - d.created_at)) / 86400.0 as cycle
        from public.deals d
        join public.pipeline_stages s on s.id = d.stage_id
       where d.archived_at is null and (s.is_won or s.is_lost)
         and d.closed_at >= now() - interval '365 days'
         and (p_produit is null or d.product_id = p_produit)
         and (p_responsable is null or d.owner_id = p_responsable)
    ),
    calib as (
      select f.product_id,
             count(*) filter (where f.is_won)::int as gagnees,
             count(*) filter (where not f.is_won)::int as perdues,
             round(avg(f.cycle) filter (where f.is_won))::int as cycle_jours,
             round(avg(f.amount_gnf) filter (where f.is_won))::bigint as panier
        from fermees f
       group by f.product_id
    ),
    suivi as (
      select a.deal_id, max(a.occurred_at) as derniere
        from public.activities a
       where a.deal_id in (select o.id from ouvertes o) and a.occurred_at <= now()
       group by a.deal_id
    ),
    mois as (
      select to_char(g, 'YYYY-MM') as cle
        from generate_series(v_debut, (v_fin - 1), interval '1 month') g
    ),
    realise as (
      select coalesce(sum(d.amount_gnf), 0)::bigint as montant, count(*)::int as nombre
        from public.deals d
        join public.pipeline_stages s on s.id = d.stage_id
       where d.archived_at is null and s.is_won and d.closed_at >= v_debut
         and (p_produit is null or d.product_id = p_produit)
         and (p_responsable is null or d.owner_id = p_responsable)
    )
    select jsonb_build_object(
      'debut', v_debut,
      'fin', v_fin - 1,
      'total', (select jsonb_build_object(
                  'nombre', count(*), 'brut', coalesce(sum(o.amount_gnf), 0),
                  'pondere', coalesce(sum(o.pondere), 0),
                  'proba_moyenne', coalesce(round(avg(o.proba)), 0))
                  from ouvertes o),
      'realise_mois', (select jsonb_build_object('montant', r.montant, 'nombre', r.nombre) from realise r),
      'tranches', (
        select jsonb_agg(jsonb_build_object(
                 'cle', t.cle,
                 'nombre', (select count(*) from ouvertes o where o.tranche = t.cle),
                 'brut', (select coalesce(sum(o.amount_gnf), 0) from ouvertes o where o.tranche = t.cle),
                 'pondere', (select coalesce(sum(o.pondere), 0) from ouvertes o where o.tranche = t.cle),
                 'engage', (select coalesce(sum(o.pondere), 0) from ouvertes o where o.tranche = t.cle and o.categorie = 'engage'),
                 'probable', (select coalesce(sum(o.pondere), 0) from ouvertes o where o.tranche = t.cle and o.categorie = 'probable'),
                 'possible', (select coalesce(sum(o.pondere), 0) from ouvertes o where o.tranche = t.cle and o.categorie = 'possible'))
               order by t.ordre)
          from (select 'en_retard' as cle, 0 as ordre
                union all select m.cle, 1 from mois m
                union all select 'plus_tard', 2
                union all select 'sans_date', 3) t
      ),
      'categories', (
        select jsonb_object_agg(c.cat, jsonb_build_object(
                 'nombre', (select count(*) from ouvertes o where o.categorie = c.cat),
                 'brut', (select coalesce(sum(o.amount_gnf), 0) from ouvertes o where o.categorie = c.cat),
                 'pondere', (select coalesce(sum(o.pondere), 0) from ouvertes o where o.categorie = c.cat)))
          from (values ('engage'), ('probable'), ('possible')) c(cat)
      ),
      'par_etape', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'etape_id', x.stage_id, 'etape', x.etape, 'proba_etape', x.proba_etape,
                 'nombre', x.nombre, 'brut', x.brut, 'pondere', x.pondere) order by x.pos)
          from (select o.stage_id, o.etape, o.proba_etape, min(o.etape_pos) as pos, count(*) as nombre,
                       sum(o.amount_gnf) as brut, sum(o.pondere) as pondere
                  from ouvertes o group by o.stage_id, o.etape, o.proba_etape) x), '[]'::jsonb),
      'par_produit', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'produit_id', p.id, 'produit', p.name,
                 'nombre', coalesce(x.nombre, 0), 'brut', coalesce(x.brut, 0),
                 'pondere', coalesce(x.pondere, 0), 'proba_moyenne', x.proba_moyenne,
                 'gagnees', coalesce(c.gagnees, 0), 'perdues', coalesce(c.perdues, 0),
                 'taux_reel', case when coalesce(c.gagnees, 0) + coalesce(c.perdues, 0) > 0
                                   then round(100.0 * c.gagnees / (c.gagnees + c.perdues)) end,
                 'cycle_jours', c.cycle_jours, 'panier', c.panier,
                 -- Ajusté au taux réel seulement avec au moins 5 affaires conclues.
                 'ajuste', case when coalesce(c.gagnees, 0) + coalesce(c.perdues, 0) >= 5
                                then round(coalesce(x.brut, 0) * c.gagnees::numeric / (c.gagnees + c.perdues))::bigint end)
               order by p.position)
          from public.products p
          left join (select o.product_id, count(*) as nombre, sum(o.amount_gnf) as brut,
                            sum(o.pondere) as pondere, round(avg(o.proba))::int as proba_moyenne
                       from ouvertes o group by o.product_id) x on x.product_id = p.id
          left join calib c on c.product_id = p.id
         where x.product_id is not null or c.product_id is not null), '[]'::jsonb),
      'calibration', (
        select jsonb_build_object(
                 'gagnees', coalesce(sum(c.gagnees), 0), 'perdues', coalesce(sum(c.perdues), 0),
                 'taux_reel', case when coalesce(sum(c.gagnees + c.perdues), 0) > 0
                                   then round(100.0 * sum(c.gagnees) / sum(c.gagnees + c.perdues)) end,
                 'suffisant', coalesce(sum(c.gagnees + c.perdues), 0) >= 5)
          from calib c),
      'par_responsable', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'responsable_id', x.owner_id, 'responsable', private.nom_membre(x.owner_id),
                 'nombre', x.nombre, 'brut', x.brut, 'pondere', x.pondere, 'engage', x.engage)
               order by x.pondere desc)
          from (select o.owner_id, count(*) as nombre, sum(o.amount_gnf) as brut, sum(o.pondere) as pondere,
                       coalesce(sum(o.pondere) filter (where o.categorie = 'engage'), 0) as engage
                  from ouvertes o group by o.owner_id) x), '[]'::jsonb),
      'affaires', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'id', o.id, 'titre', o.title, 'entreprise', c.name, 'produit_id', o.product_id,
                 'etape_id', o.stage_id, 'etape', o.etape, 'montant', o.amount_gnf, 'probabilite', o.proba,
                 'proba_perso', o.proba_perso, 'proba_etape', o.proba_etape, 'pondere', o.pondere,
                 'date_prevue', o.expected_close_date, 'tranche', o.tranche, 'categorie', o.categorie,
                 'responsable_id', o.owner_id, 'responsable', private.nom_membre(o.owner_id),
                 'derniere_activite', s.derniere,
                 'a_fiabiliser', (o.tranche in ('en_retard', 'sans_date') or o.amount_gnf = 0
                                  or coalesce(s.derniere, o.created_at) < now() - interval '30 days'))
               order by o.expected_close_date nulls last, o.pondere desc)
          from (select * from ouvertes order by expected_close_date nulls last, pondere desc limit 300) o
          left join public.companies c on c.id = o.company_id
          left join suivi s on s.deal_id = o.id), '[]'::jsonb),
      'peut_ajuster_etapes', private.gere_etapes()
    )
  );
end;
$$;

revoke all on function public.previsions_ventes(integer, text, uuid) from public, anon;
grant execute on function public.previsions_ventes(integer, text, uuid) to authenticated;
