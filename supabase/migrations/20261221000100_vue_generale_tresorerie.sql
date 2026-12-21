-- =====================================================================================
-- Vue générale : synthèse de trésorerie (facturation)
--   * synthese_facturation() : facturé et encaissé ce mois (et le mois précédent), reste à
--     encaisser, factures en attente d'approbation, encaissements sur 6 mois ;
--   * exécutée AVEC LES DROITS DU MEMBRE (security invoker) : la RLS des factures et des
--     paiements s'applique ; un rôle sans accès à la facturation reçoit null (rien à afficher) ;
--   * seules comptent les factures DÉFINITIVES ÉMISES, hors corbeille, et les paiements non
--     annulés. Aucun chiffre n'est saisi : tout vient des factures réelles.
-- =====================================================================================

create function public.synthese_facturation()
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_mois date := date_trunc('month', current_date)::date;
  v_prec date := (date_trunc('month', current_date) - interval '1 month')::date;
begin
  if not private.is_active_member() then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if public.mon_acces('facturation') = 'aucun' then
    return null;
  end if;

  return (
    with emises as (
      select f.id, f.net_a_payer, f.date_facture
        from public.factures f
       where f.nature = 'definitive' and f.statut = 'emise' and f.archived_at is null
    ),
    paiements as (
      select p.facture_id, p.montant_gnf, p.date_paiement
        from public.facture_paiements p
       where p.annule_le is null
    ),
    soldes as (
      select e.id, e.date_facture,
             e.net_a_payer - coalesce((select sum(p.montant_gnf) from paiements p
                                        where p.facture_id = e.id), 0) as reste
        from emises e
    )
    select jsonb_build_object(
      'facture_mois',          coalesce((select sum(net_a_payer) from emises where date_facture >= v_mois), 0),
      'facture_mois_precedent', coalesce((select sum(net_a_payer) from emises
                                           where date_facture >= v_prec and date_facture < v_mois), 0),
      'encaisse_mois',         coalesce((select sum(montant_gnf) from paiements where date_paiement >= v_mois), 0),
      'encaisse_mois_precedent', coalesce((select sum(montant_gnf) from paiements
                                            where date_paiement >= v_prec and date_paiement < v_mois), 0),
      'reste_a_encaisser',     coalesce((select sum(reste) from soldes where reste > 0), 0),
      'nb_impayees',           (select count(*) from soldes where reste > 0),
      'en_retard_30j',         coalesce((select sum(reste) from soldes
                                          where reste > 0 and date_facture < current_date - 30), 0),
      'a_approuver',           (select count(*) from public.factures f
                                 where f.statut = 'a_approuver' and f.archived_at is null),
      'encaisse_par_mois', (
        select jsonb_agg(jsonb_build_object(
                 'mois', to_char(m, 'YYYY-MM'),
                 'montant', coalesce((select sum(p.montant_gnf) from paiements p
                                       where date_trunc('month', p.date_paiement) = m), 0))
               order by m)
          from generate_series(v_mois - interval '5 months', v_mois, interval '1 month') m)
    )
  );
end;
$$;

revoke all on function public.synthese_facturation() from public, anon;
grant execute on function public.synthese_facturation() to authenticated;
