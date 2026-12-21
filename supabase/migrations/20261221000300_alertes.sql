-- =====================================================================================
-- Tableau de bord › Alertes
--   * mes_alertes() : tout ce qui demande l'attention du membre, calculé en direct à partir des
--     vraies données (aucune alerte stockée, rien d'inventé) :
--       - TRIX en pause ;
--       - décisions à prendre (urgentes si elles expirent dans moins de 6 heures) ;
--       - connexions d'outils à réparer ;
--       - opportunités dont la date de signature est dépassée, ou sans suivi depuis trop longtemps ;
--       - objectifs en retard ;
--       - factures impayées depuis plus de 30 jours, factures en attente d'approbation.
--   * exécutée AVEC LES DROITS DU MEMBRE (security invoker) : chaque famille d'alertes n'apparaît
--     que si le rôle a accès à l'espace, et la RLS filtre les lignes (un commercial : ses affaires).
-- =====================================================================================

-- « 9 400 000 GNF » ou « 4 affaires » (pour les phrases d'alerte).
create function private.montant_lisible(p_valeur bigint, p_indicateur text)
returns text language sql immutable set search_path = ''
as $$
  select replace(to_char(coalesce(p_valeur, 0), 'FM999,999,999,999,990'), ',', ' ')
         || case when p_indicateur = 'affaires_gagnees' then ' affaire(s)' else ' GNF' end;
$$;
revoke all on function private.montant_lisible(bigint, text) from public;
grant execute on function private.montant_lisible(bigint, text) to authenticated;

create function public.mes_alertes()
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_moi   uuid := (select auth.uid());
  v_jours integer := coalesce((select st.relance_jours from public.agent_settings st where st.id = 1), 7);
  v_a     jsonb := '[]'::jsonb;
  v_n     integer;
  v_urg   integer;
begin
  if not private.is_active_member() or private.sub_space_access('tdb_alertes') = 'aucun' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;

  -- TRIX en pause
  if coalesce((select st.paused from public.agent_settings st where st.id = 1), false) then
    v_a := v_a || jsonb_build_array(jsonb_build_object(
      'cle', 'pause', 'niveau', 'attention', 'espace', 'administration', 'sous_espace', 'adm_reglages_trix',
      'titre', 'TRIX est en pause', 'detail', 'Rien n''est envoyé ni modifié tant que la pause est active.'));
  end if;

  -- Décisions à prendre (jamais les miennes : quatre yeux)
  select count(*), count(*) filter (where a.expires_at < now() + interval '6 hours')
    into v_n, v_urg
    from public.agent_actions a
   where a.status = 'en_attente' and a.requested_by <> v_moi and private.peut_approuver(a.space_id);
  if v_urg > 0 then
    v_a := v_a || jsonb_build_array(jsonb_build_object(
      'cle', 'decisions_urgentes', 'niveau', 'critique', 'espace', 'approbations', 'sous_espace', 'app_en_attente',
      'titre', v_urg || ' décision(s) expirent dans moins de 6 heures',
      'detail', 'Sans réponse, la demande expire et TRIX ne fait rien.', 'nombre', v_urg));
  end if;
  if v_n - v_urg > 0 then
    v_a := v_a || jsonb_build_array(jsonb_build_object(
      'cle', 'decisions', 'niveau', 'attention', 'espace', 'approbations', 'sous_espace', 'app_en_attente',
      'titre', (v_n - v_urg) || ' décision(s) attendent votre accord',
      'detail', 'Demandes de TRIX ou de l''équipe à approuver ou refuser.', 'nombre', v_n - v_urg));
  end if;

  -- Connexions d'outils : les miennes, et celles de l'entreprise si je les gère
  select count(*) into v_n
    from public.integrations i
   where i.status in ('a_reconnecter', 'erreur')
     and (i.member_id = v_moi
          or (i.kind = 'entreprise' and private.sub_space_access('adm_connexions') = 'total'));
  if v_n > 0 then
    v_a := v_a || jsonb_build_array(jsonb_build_object(
      'cle', 'connexions', 'niveau', 'attention', 'espace', 'administration', 'sous_espace', 'adm_connexions',
      'titre', v_n || ' outil(s) à reconnecter',
      'detail', 'TRIX ne peut plus lire ni envoyer avec ces outils tant qu''ils ne sont pas reconnectés.',
      'nombre', v_n));
  end if;

  -- Ventes
  if public.mon_acces('ventes_crm') <> 'aucun' then
    v_a := v_a || coalesce((
      select jsonb_agg(jsonb_build_object(
               'cle', 'signature_' || d.id, 'niveau', 'attention', 'espace', 'ventes_crm',
               'sous_espace', 'crm_opportunites',
               'titre', 'Date de signature dépassée : ' || d.title,
               'detail', coalesce((select c.name from public.companies c where c.id = d.company_id) || ' · ', '')
                         || 'prévue le ' || to_char(d.expected_close_date, 'DD/MM/YYYY'),
               'montant', d.amount_gnf, 'depuis', d.expected_close_date) order by d.expected_close_date)
        from (select d.* from public.deals d join public.pipeline_stages s on s.id = d.stage_id
               where d.archived_at is null and not s.is_won and not s.is_lost
                 and d.expected_close_date < current_date
               order by d.expected_close_date limit 10) d), '[]'::jsonb);

    v_a := v_a || coalesce((
      select jsonb_agg(jsonb_build_object(
               'cle', 'suivi_' || x.id, 'niveau', 'info', 'espace', 'ventes_crm', 'sous_espace', 'crm_opportunites',
               'titre', 'Sans suivi depuis ' || x.jours || ' jours : ' || x.title,
               'detail', coalesce(x.entreprise || ' · ', '') || 'une relance s''impose (seuil : ' || v_jours || ' jours).',
               'montant', x.amount_gnf, 'depuis', x.dernier) order by x.jours desc)
        from (select d.id, d.title, d.amount_gnf,
                     (select c.name from public.companies c where c.id = d.company_id) as entreprise,
                     greatest(d.updated_at, coalesce((select max(a.occurred_at) from public.activities a
                                                       where a.deal_id = d.id), d.created_at)) as dernier,
                     extract(day from now() - greatest(d.updated_at, coalesce((select max(a.occurred_at)
                       from public.activities a where a.deal_id = d.id), d.created_at)))::int as jours
                from public.deals d join public.pipeline_stages s on s.id = d.stage_id
               where d.archived_at is null and not s.is_won and not s.is_lost) x
       where x.jours > v_jours
       limit 10), '[]'::jsonb);
  end if;

  -- Objectifs en retard
  if private.sub_space_access('tdb_objectifs') <> 'aucun' then
    v_a := v_a || coalesce((
      select jsonb_agg(jsonb_build_object(
               'cle', 'objectif_' || (o ->> 'id'), 'niveau', 'attention', 'espace', 'tableau_de_bord',
               'sous_espace', 'tdb_objectifs',
               'titre', 'Objectif en retard : ' || (o ->> 'titre'),
               'detail', 'Réalisé ' || private.montant_lisible((o ->> 'realise')::bigint, o ->> 'indicateur')
                         || ' pour ' || private.montant_lisible((o ->> 'attendu_a_date')::bigint, o ->> 'indicateur')
                         || ' attendus à ce jour.',
               'depuis', o ->> 'debut'))
        from jsonb_array_elements(public.trajectoire_objectifs()) o
       where o ->> 'statut' = 'en_retard'), '[]'::jsonb);
  end if;

  -- Facturation
  if public.mon_acces('facturation') <> 'aucun' then
    v_a := v_a || coalesce((
      select jsonb_agg(jsonb_build_object(
               'cle', 'impayee_' || x.id, 'niveau', 'critique', 'espace', 'facturation', 'sous_espace', 'fac_impayes',
               'titre', 'Facture ' || x.numero || ' impayée depuis ' || (current_date - x.date_facture) || ' jours',
               'detail', x.client_nom || ' · reste à payer',
               'montant', x.reste, 'depuis', x.date_facture) order by x.date_facture)
        from (select f.id, f.numero, f.client_nom, f.date_facture,
                     f.net_a_payer - coalesce((select sum(p.montant_gnf) from public.facture_paiements p
                                                where p.facture_id = f.id and p.annule_le is null), 0) as reste
                from public.factures f
               where f.nature = 'definitive' and f.statut = 'emise' and f.archived_at is null
                 and f.date_facture < current_date - 30) x
       where x.reste > 0
       limit 10), '[]'::jsonb);

    select count(*) into v_n from public.factures f
     where f.statut = 'a_approuver' and f.archived_at is null and f.soumise_le < now() - interval '2 days';
    if v_n > 0 then
      v_a := v_a || jsonb_build_array(jsonb_build_object(
        'cle', 'factures_a_approuver', 'niveau', 'attention', 'espace', 'facturation', 'sous_espace', 'fac_factures',
        'titre', v_n || ' facture(s) attendent une approbation depuis plus de 2 jours',
        'detail', 'Une facture n''est émise qu''après l''accord d''une autre personne.', 'nombre', v_n));
    end if;
  end if;

  return coalesce((
    select jsonb_agg(e order by case e ->> 'niveau' when 'critique' then 0 when 'attention' then 1 else 2 end,
                                e ->> 'depuis' nulls first)
      from jsonb_array_elements(v_a) e), '[]'::jsonb);
end;
$$;

revoke all on function public.mes_alertes() from public, anon;
grant execute on function public.mes_alertes() to authenticated;
