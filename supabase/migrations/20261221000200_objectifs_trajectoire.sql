-- =====================================================================================
-- Tableau de bord › Objectifs et trajectoire
--   * objectifs : cibles de l'entreprise sur une période (ventes gagnées, nombre d'affaires
--     gagnées, encaissements), éventuellement pour un seul produit ;
--   * droits : lecture pour qui a accès au sous-espace ; création et modification réservées à
--     l'accès « total » (administration, responsable commercial) ; jamais de suppression
--     (archivage) ; chaque changement est écrit dans audit_log ;
--   * trajectoire_objectifs() : réalisé, attendu à date, projection au rythme actuel, besoin par
--     mois restant, pipeline pondéré attendu avant l'échéance, cumul mois par mois.
--     Exécutée AVEC LES DROITS DU MEMBRE : chacun voit le réalisé que son rôle lui permet de
--     voir (un commercial : ses ventes) ; un objectif d'encaissement n'a aucun chiffre pour un
--     rôle sans accès à la facturation.
-- =====================================================================================

create table public.objectifs (
  id          uuid primary key default gen_random_uuid(),
  titre       text not null check (char_length(trim(titre)) between 3 and 120),
  indicateur  text not null check (indicateur in ('ventes_gagnees', 'affaires_gagnees', 'encaissements')),
  cible       bigint not null check (cible between 1 and 1000000000000),
  debut       date not null,
  fin         date not null,
  product_id  text references public.products (id) on update cascade on delete restrict,
  note        text not null default '' check (char_length(note) <= 500),
  created_by  uuid not null default auth.uid() references public.members (id) on delete restrict,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  archived_at timestamptz,
  constraint objectif_periode check (fin >= debut and fin - debut <= 731),
  constraint objectif_produit_ventes check (product_id is null or indicateur <> 'encaissements')
);
create index objectifs_periode_idx on public.objectifs (debut, fin) where archived_at is null;
create index objectifs_product_idx on public.objectifs (product_id);
create index objectifs_created_by_idx on public.objectifs (created_by);

create trigger objectifs_modifie before update on public.objectifs
  for each row execute function private.horodater();
create trigger audit_objectifs after insert or update or delete on public.objectifs
  for each row execute function private.audit_ligne();

alter table public.objectifs enable row level security;

create policy objectifs_select on public.objectifs for select to authenticated
  using (private.is_active_member() and private.sub_space_access('tdb_objectifs') <> 'aucun');
create policy objectifs_insert on public.objectifs for insert to authenticated
  with check (private.is_active_member() and private.sub_space_access('tdb_objectifs') = 'total'
              and created_by = (select auth.uid()));
create policy objectifs_update on public.objectifs for update to authenticated
  using (private.is_active_member() and private.sub_space_access('tdb_objectifs') = 'total')
  with check (private.is_active_member() and private.sub_space_access('tdb_objectifs') = 'total');

revoke all on public.objectifs from anon, authenticated, service_role;
grant select on public.objectifs to authenticated, service_role;
grant insert (titre, indicateur, cible, debut, fin, product_id, note) on public.objectifs to authenticated;
grant update (titre, indicateur, cible, debut, fin, product_id, note, archived_at) on public.objectifs to authenticated;

-- -------------------------------------------------------------------------------------
-- Trajectoire
-- -------------------------------------------------------------------------------------
-- Réalisé d'un objectif entre deux dates, avec les droits de la personne connectée.
create function private.realise_objectif(p_indicateur text, p_produit text, p_debut date, p_fin date)
returns bigint
language sql stable security invoker set search_path = ''
as $$
  select case p_indicateur
    when 'encaissements' then
      case when public.mon_acces('facturation') = 'aucun' then null else
        (select coalesce(sum(p.montant_gnf), 0)::bigint from public.facture_paiements p
          where p.annule_le is null and p.date_paiement between p_debut and p_fin) end
    else
      case when public.mon_acces('ventes_crm') = 'aucun' then null else
        (select case when p_indicateur = 'affaires_gagnees' then count(*)::bigint
                     else coalesce(sum(d.amount_gnf), 0)::bigint end
           from public.deals d join public.pipeline_stages s on s.id = d.stage_id
          where s.is_won and d.archived_at is null
            and (p_produit is null or d.product_id = p_produit)
            and d.closed_at >= p_debut and d.closed_at < p_fin + 1) end
  end;
$$;

create function public.trajectoire_objectifs(p_archives boolean default false)
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_jour date := current_date;
  v_res jsonb;
begin
  if not private.is_active_member() or private.sub_space_access('tdb_objectifs') = 'aucun' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;

  with o as (
    select ob.*,
           (ob.fin - ob.debut + 1) as duree,
           greatest(0, least(v_jour, ob.fin) - ob.debut + 1) as ecoules,
           greatest(0, ob.fin - greatest(v_jour, ob.debut - 1)) as restants,
           private.realise_objectif(ob.indicateur, ob.product_id, ob.debut, least(v_jour, ob.fin)) as realise
      from public.objectifs ob
     where (ob.archived_at is null) <> p_archives
  ),
  calc as (
    select o.*,
           round(o.cible::numeric * o.ecoules / o.duree)::bigint as attendu,
           case when o.ecoules > 0 and o.realise is not null
                then round(o.realise::numeric / o.ecoules * o.duree)::bigint end as projection,
           case when o.realise is not null then greatest(o.cible - o.realise, 0) end as reste
      from o
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', c.id, 'titre', c.titre, 'indicateur', c.indicateur, 'cible', c.cible,
           'debut', c.debut, 'fin', c.fin, 'note', c.note, 'archive', c.archived_at is not null,
           'produit', c.product_id,
           'produit_nom', (select p.name from public.products p where p.id = c.product_id),
           'realise', c.realise,
           'attendu_a_date', c.attendu,
           'projection', c.projection,
           'reste', c.reste,
           'jours_ecoules', c.ecoules, 'jours_restants', c.restants, 'duree_jours', c.duree,
           'besoin_par_mois', case when c.reste > 0 and c.restants > 0
                                   then round(c.reste::numeric / (c.restants / 30.4))::bigint end,
           -- Affaires ouvertes dont la signature est prévue avant l'échéance (montant × probabilité).
           'pipeline_pondere', case when c.indicateur = 'ventes_gagnees' and c.fin >= v_jour
                                         and public.mon_acces('ventes_crm') <> 'aucun' then
             (select coalesce(round(sum(d.amount_gnf * coalesce(d.probability, s.default_probability) / 100.0)), 0)::bigint
                from public.deals d join public.pipeline_stages s on s.id = d.stage_id
               where not s.is_won and not s.is_lost and d.archived_at is null
                 and (c.product_id is null or d.product_id = c.product_id)
                 and d.expected_close_date between v_jour and c.fin) end,
           'statut', case
               when c.realise is null then 'sans_acces'
               when c.realise >= c.cible then 'atteint'
               when c.debut > v_jour then 'a_venir'
               when c.fin < v_jour then 'non_atteint'
               when c.realise >= c.attendu then 'en_avance'
               when c.realise >= c.attendu * 0.9 then 'dans_les_temps'
               else 'en_retard' end,
           -- Cumul réel mois par mois (jusqu'à aujourd'hui) et trajectoire idéale.
           'serie', (
             select jsonb_agg(jsonb_build_object(
                      'mois', to_char(m, 'YYYY-MM'),
                      'ideal', round(c.cible::numeric
                                     * (least(c.fin, (m + interval '1 month - 1 day')::date) - c.debut + 1)
                                     / c.duree)::bigint,
                      'realise', case when m <= v_jour and c.realise is not null then
                                   private.realise_objectif(c.indicateur, c.product_id, c.debut,
                                     least(v_jour, c.fin, (m + interval '1 month - 1 day')::date)) end)
                    order by m)
               from generate_series(date_trunc('month', c.debut), date_trunc('month', c.fin), interval '1 month') m)
         ) order by c.archived_at is not null, c.fin, c.titre), '[]'::jsonb)
    into v_res
    from calc c;
  return v_res;
end;
$$;

revoke all on function private.realise_objectif(text, text, date, date) from public;
grant execute on function private.realise_objectif(text, text, date, date) to authenticated;
revoke all on function public.trajectoire_objectifs(boolean) from public, anon;
grant execute on function public.trajectoire_objectifs(boolean) to authenticated;
