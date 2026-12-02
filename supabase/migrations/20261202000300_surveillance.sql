-- =====================================================================================
-- Étape 10 · TRIX surveille seul
--   * résumé du matin pour chaque membre actif : demandes à trancher, opportunités sans suivi,
--     actions en échec, connexions à réparer. Calculé selon le RÔLE de chaque membre (jamais
--     plus que ce qu'il pourrait voir) ;
--   * mails importants : un mail non lu venant d'un contact du CRM est signalé au responsable
--     du contact (expéditeur et objet seulement, jamais le contenu) ;
--   * TRIX signale et propose ; il n'agit jamais seul ici. Le bouton pause arrête tout ;
--   * chaque signalement est unique (pas de doublon) et journalisé.
-- =====================================================================================

alter table public.agent_settings
  add column resume_quotidien_heure smallint not null default 8
    check (resume_quotidien_heure between 0 and 23),
  add column relance_jours integer not null default 7 check (relance_jours between 1 and 90),
  add column surveillance_mails boolean not null default true;

grant update (resume_quotidien_heure, relance_jours, surveillance_mails)
  on public.agent_settings to authenticated;

-- Signalements déjà faits (anti-doublon). Réservé au serveur.
create table public.trix_signalements (
  id         bigint generated always as identity primary key,
  kind       text not null check (kind in ('resume', 'mail')),
  ref        text not null check (char_length(ref) between 1 and 200),
  member_id  uuid not null references public.members (id) on delete restrict,
  created_at timestamptz not null default now(),
  unique (kind, ref, member_id)
);
create index trix_signalements_member_idx on public.trix_signalements (member_id);

-- Dernier passage de chaque surveillance. Réservé au serveur.
create table public.trix_surveillance (
  kind               text primary key check (kind in ('resume', 'mail')),
  derniere_execution timestamptz not null
);

alter table public.trix_signalements enable row level security;
alter table public.trix_surveillance enable row level security;
-- Aucune politique pour les membres : ces tables ne sont lisibles que par le serveur.
revoke all on public.trix_signalements, public.trix_surveillance from anon, authenticated, service_role;
grant select on public.trix_signalements, public.trix_surveillance to service_role;

-- Signaler une seule fois, notifier et journaliser.
create function public.surveillance_signaler(
  p_kind text, p_ref text, p_member uuid, p_level public.notification_level,
  p_title text, p_body text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_id bigint;
begin
  if (select st.paused from public.agent_settings st where st.id = 1) then
    return false;  -- bouton pause : rien ne part
  end if;
  if not exists (select 1 from public.members m where m.id = p_member and m.status = 'actif') then
    return false;
  end if;
  insert into public.trix_signalements (kind, ref, member_id)
  values (p_kind, left(p_ref, 200), p_member)
  on conflict do nothing
  returning id into v_id;
  if v_id is null then
    return false;  -- déjà signalé
  end if;
  perform private.notifier(p_member, p_level, left(p_title, 200), left(p_body, 2000), null);
  perform private.journaliser('signalement', 'trix_signalements', v_id::text,
                              jsonb_build_object('kind', p_kind, 'member_id', p_member), 'trix');
  return true;
end;
$$;

-- Noter le passage d'une surveillance (journalisé).
create function public.surveillance_marquer(p_kind text, p_details jsonb)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.trix_surveillance (kind, derniere_execution) values (p_kind, now())
  on conflict (kind) do update set derniere_execution = excluded.derniere_execution;
  perform private.journaliser('surveillance', 'trix_surveillance', p_kind,
                              coalesce(p_details, '{}'::jsonb), 'trix');
end;
$$;

-- Résumé du matin : une notification par membre actif qui a quelque chose à voir.
create function public.surveillance_resume_quotidien()
returns integer
language plpgsql security definer set search_path = ''
as $$
declare
  r record;
  v_jours integer;
  v_a_decider integer;
  v_echecs integer;
  v_connexions integer;
  v_relances integer;
  v_titres text;
  v_lignes text[];
  v_envoyes integer := 0;
begin
  select st.relance_jours into v_jours from public.agent_settings st where st.id = 1;
  if (select st.paused from public.agent_settings st where st.id = 1) then
    return 0;
  end if;

  for r in select m.id, m.role_id from public.members m where m.status = 'actif' loop
    v_lignes := array[]::text[];

    -- Demandes que CE rôle peut trancher (jamais les siennes).
    select count(*) into v_a_decider from public.agent_actions a
     where a.status = 'en_attente' and a.requested_by <> r.id
       and private.role_peut_approuver(r.role_id, a.space_id);
    if v_a_decider > 0 then
      v_lignes := array_append(v_lignes, format('• %s demande(s) attendent votre décision.', v_a_decider));
    end if;

    -- Ses opportunités ouvertes sans suivi depuis N jours.
    select count(*), string_agg(x.title, ', ')
      into v_relances, v_titres
      from (select d.title
              from public.deals d
              join public.pipeline_stages s on s.id = d.stage_id
             where d.owner_id = r.id and d.archived_at is null and not s.is_won and not s.is_lost
               and greatest(d.updated_at,
                            coalesce((select max(a.occurred_at) from public.activities a
                                       where a.deal_id = d.id), d.created_at))
                   < now() - make_interval(days => v_jours)
             order by d.amount_gnf desc
             limit 5) x;
    if v_relances > 0 then
      v_lignes := array_append(v_lignes, format(
        '• %s opportunité(s) sans suivi depuis %s jours : %s. Demandez à TRIX de préparer une relance.',
        v_relances, v_jours, v_titres));
    end if;

    -- Ses demandes à TRIX en échec depuis 24 h.
    select count(*) into v_echecs from public.agent_actions a
     where a.requested_by = r.id and a.status = 'echec' and a.updated_at > now() - interval '24 hours';
    if v_echecs > 0 then
      v_lignes := array_append(v_lignes, format('• %s action(s) de TRIX ont échoué depuis hier.', v_echecs));
    end if;

    -- Connexions à réparer (pour l'administration).
    if private.role_access(r.role_id, 'administration') = 'total' then
      select count(*) into v_connexions from public.integrations i
       where i.status in ('a_reconnecter', 'erreur');
      if v_connexions > 0 then
        v_lignes := array_append(v_lignes, format('• %s connexion(s) à reconnecter.', v_connexions));
      end if;
    end if;

    if cardinality(v_lignes) > 0
       and public.surveillance_signaler('resume', to_char(now(), 'YYYY-MM-DD'), r.id, 'info',
                                        'Votre résumé du jour', array_to_string(v_lignes, E'\n')) then
      v_envoyes := v_envoyes + 1;
    end if;
  end loop;
  return v_envoyes;
end;
$$;

revoke all on function public.surveillance_signaler(text, text, uuid, public.notification_level, text, text),
                       public.surveillance_marquer(text, jsonb),
                       public.surveillance_resume_quotidien() from public, anon, authenticated;
grant execute on function public.surveillance_signaler(text, text, uuid, public.notification_level, text, text),
                          public.surveillance_marquer(text, jsonb),
                          public.surveillance_resume_quotidien() to service_role;
