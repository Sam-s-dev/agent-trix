-- =====================================================================================
-- Tableau de bord › Mode projection
--   * projection_ventes() : pour le mois, le trimestre et l'année en cours :
--       - réalisé à date (affaires gagnées) ;
--       - projection au rythme actuel (réalisé ÷ jours écoulés × durée) ;
--       - pipeline pondéré dont la signature est prévue avant la fin (montant × probabilité) ;
--     et les références historiques (180 derniers jours) qui servent aux simulations
--     « et si » faites à l'écran : nouvelles affaires par mois, taux de transformation,
--     panier moyen, durée moyenne d'une vente ;
--   * encaissements (si le rôle a accès à la facturation) : encaissé à date et reste à encaisser ;
--   * exécutée AVEC LES DROITS DU MEMBRE (security invoker) : un commercial projette ses affaires.
-- =====================================================================================

create function public.projection_ventes()
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_jour   date := current_date;
  v_ventes boolean;
  v_fact   boolean;
begin
  if not private.is_active_member() or private.sub_space_access('tdb_projection') = 'aucun' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  v_ventes := public.mon_acces('ventes_crm') <> 'aucun';
  v_fact   := public.mon_acces('facturation') <> 'aucun';

  return jsonb_build_object(
    'aujourdhui', v_jour,
    'horizons', (
      select jsonb_agg(jsonb_build_object(
               'id', h.id, 'debut', h.debut, 'fin', h.fin,
               'duree_jours', h.fin - h.debut + 1,
               'jours_ecoules', v_jour - h.debut + 1,
               'jours_restants', h.fin - v_jour,
               'realise', case when v_ventes then private.cumul_periode(true, h.debut, v_jour) end,
               'pipeline_pondere', case when v_ventes then (
                  select coalesce(round(sum(d.amount_gnf * coalesce(d.probability, s.default_probability) / 100.0)), 0)::bigint
                    from public.deals d join public.pipeline_stages s on s.id = d.stage_id
                   where not s.is_won and not s.is_lost and d.archived_at is null
                     and d.expected_close_date between v_jour and h.fin) end,
               'pipeline_brut', case when v_ventes then (
                  select coalesce(sum(d.amount_gnf), 0)::bigint
                    from public.deals d join public.pipeline_stages s on s.id = d.stage_id
                   where not s.is_won and not s.is_lost and d.archived_at is null
                     and d.expected_close_date between v_jour and h.fin) end,
               'nb_affaires_prevues', case when v_ventes then (
                  select count(*)
                    from public.deals d join public.pipeline_stages s on s.id = d.stage_id
                   where not s.is_won and not s.is_lost and d.archived_at is null
                     and d.expected_close_date between v_jour and h.fin) end,
               'encaisse', case when v_fact then private.cumul_periode(false, h.debut, v_jour) end)
             order by h.ordre)
        from (values
          (1, 'mois',      date_trunc('month', v_jour)::date,   (date_trunc('month', v_jour) + interval '1 month - 1 day')::date),
          (2, 'trimestre', date_trunc('quarter', v_jour)::date, (date_trunc('quarter', v_jour) + interval '3 months - 1 day')::date),
          (3, 'annee',     date_trunc('year', v_jour)::date,    (date_trunc('year', v_jour) + interval '1 year - 1 day')::date)
        ) as h(ordre, id, debut, fin)),
    'historique', case when v_ventes then (
      with d as (
        select d.amount_gnf, d.created_at, d.closed_at, s.is_won, s.is_lost
          from public.deals d join public.pipeline_stages s on s.id = d.stage_id
         where d.archived_at is null
      ),
      conclues as (select * from d where (is_won or is_lost) and closed_at >= v_jour - 180)
      select jsonb_build_object(
        'jours', 180,
        'nouvelles_par_mois', round((select count(*) from d where created_at >= v_jour - 180) / (180 / 30.4), 1),
        'taux_transformation', (select case when count(*) > 0
                                            then round(100.0 * count(*) filter (where is_won) / count(*)) end from conclues),
        'panier_moyen', (select round(avg(amount_gnf))::bigint from conclues where is_won),
        'cycle_jours', (select round(avg(extract(epoch from closed_at - created_at) / 86400))::int
                          from conclues where is_won),
        'pipeline_sans_date', (select count(*) from public.deals x join public.pipeline_stages s on s.id = x.stage_id
                                where not s.is_won and not s.is_lost and x.archived_at is null
                                  and x.expected_close_date is null),
        'pipeline_en_retard', (select count(*) from public.deals x join public.pipeline_stages s on s.id = x.stage_id
                                where not s.is_won and not s.is_lost and x.archived_at is null
                                  and x.expected_close_date < v_jour))) end,
    'reste_a_encaisser', case when v_fact then (
      select coalesce(sum(greatest(f.net_a_payer - coalesce((select sum(p.montant_gnf) from public.facture_paiements p
                                                              where p.facture_id = f.id and p.annule_le is null), 0), 0)), 0)::bigint
        from public.factures f
       where f.nature = 'definitive' and f.statut = 'emise' and f.archived_at is null) end
  );
end;
$$;

revoke all on function public.projection_ventes() from public, anon;
grant execute on function public.projection_ventes() to authenticated;
