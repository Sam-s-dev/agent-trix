-- =====================================================================================
-- Étape 7 · Menu (barre latérale) et tableau de bord
--   * le menu est entièrement tiré des données (spaces, sub_spaces, droits) : renommer,
--     réordonner, archiver ou ajouter un sous-espace ne demande aucun changement de code ;
--   * un espace n'apparaît que si le rôle y a accès (ou à au moins un de ses sous-espaces) ;
--     un sous-espace sans accès n'apparaît jamais ;
--   * le tableau de bord s'exécute AVEC LES DROITS DU MEMBRE (security invoker) : chaque
--     chiffre est filtré par les règles RLS, aucun total ne révèle des données interdites.
-- =====================================================================================

create function public.ma_navigation()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(t.espace order by t.position), '[]'::jsonb)
  from (
    select s.position,
           jsonb_build_object(
             'id', s.id,
             'nom', s.name,
             'acces', private.space_access(s.id),
             'sous_espaces', coalesce((
               select jsonb_agg(jsonb_build_object(
                        'id', ss.id, 'nom', ss.name, 'acces', private.sub_space_access(ss.id))
                      order by ss.position)
                 from public.sub_spaces ss
                where ss.space_id = s.id and ss.archived_at is null
                  and private.sub_space_access(ss.id) <> 'aucun'), '[]'::jsonb)
           ) as espace
      from public.spaces s
     where s.archived_at is null
       and private.is_active_member()
       and (private.space_access(s.id) <> 'aucun'
            or exists (select 1 from public.sub_spaces ss
                        where ss.space_id = s.id and ss.archived_at is null
                          and private.sub_space_access(ss.id) <> 'aucun'))
  ) t;
$$;

create function public.mon_tableau_de_bord()
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_moi uuid := (select auth.uid());
  v_a_decider int;
  v_non_lues int;
  v_connexions int;
  v_pause boolean;
  v_mes_actions jsonb;
  v_pipeline jsonb := null;
begin
  if not private.is_active_member() then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;

  -- Demandes que JE peux trancher (jamais les miennes : règle des quatre yeux).
  select count(*) into v_a_decider
    from public.agent_actions a
   where a.status = 'en_attente' and a.requested_by <> v_moi and private.peut_approuver(a.space_id);

  select count(*) into v_non_lues from public.notifications n where n.read_at is null;

  select count(*) into v_connexions
    from public.integrations i where i.status in ('a_reconnecter', 'erreur');

  select coalesce((select st.paused from public.agent_settings st where st.id = 1), false)
    into v_pause;

  -- Mes demandes à TRIX des 7 derniers jours, par statut.
  select coalesce(jsonb_object_agg(x.status, x.nombre), '{}'::jsonb) into v_mes_actions
    from (select a.status, count(*) as nombre
            from public.agent_actions a
           where a.requested_by = v_moi and a.created_at > now() - interval '7 days'
           group by a.status) x;

  -- Pipeline : seulement si le membre a accès aux ventes ; filtré par ses droits CRM.
  if public.mon_acces('ventes_crm') <> 'aucun' then
    select coalesce(jsonb_agg(jsonb_build_object(
             'etape', e.id, 'nom', e.name, 'nombre', p.nombre,
             'montant_gnf', p.montant_gnf, 'montant_pondere_gnf', p.montant_pondere_gnf)
           order by e.position), '[]'::jsonb)
      into v_pipeline
      from (select pl.stage_id, sum(pl.nombre)::int as nombre,
                   sum(pl.montant_gnf)::bigint as montant_gnf,
                   sum(pl.montant_pondere_gnf)::bigint as montant_pondere_gnf
              from public.pipeline pl group by pl.stage_id) p
      join public.pipeline_stages e on e.id = p.stage_id;
  end if;

  return jsonb_build_object(
    'approbations_a_decider', v_a_decider,
    'notifications_non_lues', v_non_lues,
    'connexions_a_reparer', v_connexions,
    'trix_en_pause', v_pause,
    'mes_actions_7_jours', v_mes_actions,
    'pipeline', v_pipeline,
    -- Petits compteurs affichés à côté des espaces du menu.
    'badges', jsonb_strip_nulls(jsonb_build_object(
      'approbations', nullif(v_a_decider, 0),
      'notifications_journal', nullif(v_non_lues, 0),
      'administration', case when public.mon_acces_sous_espace('adm_connexions') = 'total'
                             then nullif(v_connexions, 0) end))
  );
end;
$$;

revoke all on function public.ma_navigation(), public.mon_tableau_de_bord() from public, anon;
grant execute on function public.ma_navigation(), public.mon_tableau_de_bord() to authenticated;
