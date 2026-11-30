-- =====================================================================================
-- Étape 4 · Journal d'audit infalsifiable, actions de TRIX, approbations, bouton pause,
--           notifications
--
-- Principes :
--   * Le serveur classe chaque action (petit / moyen / grand / interdit). La base ne peut que
--     RELEVER ce niveau (garde-fous), jamais l'abaisser.
--   * Une action « grande » n'est exécutée qu'après approbation d'une personne autorisée,
--     sur l'empreinte exacte du contenu approuvé, avant expiration (24 h). Jamais seule.
--   * Le bouton pause est vérifié par la base au moment de CHAQUE exécution.
--   * Le journal d'audit est en ajout seul, chaîné par empreinte SHA-256, vérifiable.
-- =====================================================================================

-- -------------------------------------------------------------------------------------
-- Réglages de TRIX (une seule ligne)
-- -------------------------------------------------------------------------------------
create table public.agent_settings (
  id                           smallint primary key default 1 check (id = 1),
  paused                       boolean not null default false,
  paused_at                    timestamptz,
  paused_by                    uuid references public.members (id) on delete restrict,
  delai_moyen_secondes         integer not null default 300 check (delai_moyen_secondes between 60 and 86400),
  plafond_moyen_membre_heure   integer not null default 20 check (plafond_moyen_membre_heure between 0 and 1000),
  plafond_moyen_global_heure   integer not null default 100 check (plafond_moyen_global_heure between 0 and 10000),
  max_destinataires_moyen      integer not null default 5 check (max_destinataires_moyen between 1 and 100),
  rappel_approbation_heures    integer not null default 4 check (rappel_approbation_heures between 1 and 23),
  escalade_approbation_heures  integer not null default 12 check (escalade_approbation_heures between 1 and 23),
  expiration_approbation_heures integer not null default 24 check (expiration_approbation_heures between 1 and 24),
  updated_at                   timestamptz not null default now(),
  check (rappel_approbation_heures < escalade_approbation_heures
         and escalade_approbation_heures < expiration_approbation_heures)
);
insert into public.agent_settings (id) values (1);

-- -------------------------------------------------------------------------------------
-- Journal d'audit : ajout seul, chaîné
-- -------------------------------------------------------------------------------------
create table public.audit_log (
  id          bigint generated always as identity primary key,
  occurred_at timestamptz not null,
  actor_type  text not null check (actor_type in ('membre', 'trix', 'systeme')),
  actor_id    uuid,
  action      text not null check (char_length(action) between 1 and 100),
  table_name  text,
  record_id   text,
  details     jsonb not null default '{}'::jsonb,
  prev_hash   text,
  hash        text not null check (hash ~ '^[0-9a-f]{64}$')
);
create index audit_log_record_idx on public.audit_log (table_name, record_id);
create index audit_log_occurred_idx on public.audit_log (occurred_at desc);

create function private.empreinte_journal(
  p_prev text, p_occurred timestamptz, p_actor_type text, p_actor_id uuid, p_action text,
  p_table text, p_record text, p_details jsonb)
returns text language sql immutable set search_path = ''
as $$
  select encode(sha256(convert_to(concat_ws('|',
    coalesce(p_prev, ''), to_char(p_occurred at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US'),
    p_actor_type, coalesce(p_actor_id::text, ''), p_action, coalesce(p_table, ''),
    coalesce(p_record, ''), p_details::text), 'UTF8')), 'hex');
$$;

-- Seul point d'écriture du journal.
create function private.journaliser(
  p_action text, p_table text, p_record text, p_details jsonb, p_actor_type text default null)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  v_prev     text;
  v_moment   timestamptz := clock_timestamp();
  v_uid      uuid := (select auth.uid());
  v_type     text := coalesce(p_actor_type, case when v_uid is null then 'systeme' else 'membre' end);
  v_details  jsonb := coalesce(p_details, '{}'::jsonb);
begin
  -- Une écriture à la fois : la chaîne reste linéaire.
  perform pg_advisory_xact_lock(735019);
  select a.hash into v_prev from public.audit_log a order by a.id desc limit 1;
  insert into public.audit_log (occurred_at, actor_type, actor_id, action, table_name, record_id,
                                details, prev_hash, hash)
  values (v_moment, v_type, v_uid, p_action, p_table, p_record, v_details, v_prev,
          private.empreinte_journal(v_prev, v_moment, v_type, v_uid, p_action, p_table,
                                    p_record, v_details));
end;
$$;

-- Personne (même le propriétaire des tables) ne modifie ni n'efface le journal.
create function private.journal_immuable()
returns trigger language plpgsql set search_path = ''
as $$
begin
  raise exception 'Le journal d''audit ne peut être ni modifié ni effacé.' using errcode = '42501';
end;
$$;
create trigger journal_immuable_ligne before update or delete on public.audit_log
  for each row execute function private.journal_immuable();
create trigger journal_immuable_table before truncate on public.audit_log
  for each statement execute function private.journal_immuable();

-- Journalisation automatique des changements sensibles.
create function private.audit_ligne()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  -- Jamais de secret ni de contenu volumineux dans le journal (l'empreinte suffit).
  v_exclus text[] := array['token_hash', 'payload', 'result', 'updated_at'];
  v_new    jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) end;
  v_old    jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) end;
  v_ref    jsonb := coalesce(v_new, v_old);
  v_details jsonb;
begin
  if tg_op = 'UPDATE' then
    select jsonb_object_agg(n.key, jsonb_build_object('avant', v_old -> n.key, 'apres', n.value))
      into v_details
      from jsonb_each(v_new) n
     where n.key <> all (v_exclus) and (v_old -> n.key) is distinct from n.value;
    if v_details is null then
      return null;
    end if;
  else
    v_details := v_ref - v_exclus;
  end if;
  perform private.journaliser(
    lower(tg_op), tg_table_name,
    coalesce(v_ref ->> 'id',
             concat_ws(':', v_ref ->> 'role_id', coalesce(v_ref ->> 'space_id', v_ref ->> 'sub_space_id'))),
    v_details);
  return null;
end;
$$;

do $$
declare
  t text;
begin
  foreach t in array array['roles', 'spaces', 'sub_spaces', 'role_space_permissions',
                           'role_sub_space_permissions', 'members', 'invitations', 'products',
                           'pipeline_stages', 'companies', 'contacts', 'deals', 'activities',
                           'agent_settings'] loop
    execute format('create trigger audit_%1$s after insert or update or delete on public.%1$I
                    for each row execute function private.audit_ligne()', t);
  end loop;
end;
$$;

-- Vérification de la chaîne (recalcule chaque empreinte).
create function public.verifier_journal()
returns table (valide boolean, lignes bigint, premiere_rupture bigint)
language plpgsql stable security definer set search_path = ''
as $$
declare
  r      record;
  v_prev text;
  v_n    bigint := 0;
begin
  -- Autorisé : le serveur, une connexion directe à la base (déjà privilégiée), ou un rôle
  -- ayant accès au journal d'audit.
  if coalesce((select auth.role()), 'connexion_directe') not in ('service_role', 'connexion_directe')
     and private.sub_space_access('noj_journal_audit') not in ('lecture', 'total') then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  for r in select * from public.audit_log order by id loop
    v_n := v_n + 1;
    if r.prev_hash is distinct from v_prev
       or r.hash <> private.empreinte_journal(r.prev_hash, r.occurred_at, r.actor_type, r.actor_id,
                                             r.action, r.table_name, r.record_id, r.details) then
      return query select false, v_n, r.id;
      return;
    end if;
    v_prev := r.hash;
  end loop;
  return query select true, v_n, null::bigint;
end;
$$;

-- -------------------------------------------------------------------------------------
-- Notifications
-- -------------------------------------------------------------------------------------
create type public.notification_level as enum ('info', 'a_valider', 'urgent', 'erreur');

create table public.notifications (
  id         uuid primary key default gen_random_uuid(),
  member_id  uuid not null references public.members (id) on delete restrict,
  level      public.notification_level not null,
  title      text not null check (char_length(title) between 1 and 200),
  body       text not null default '' check (char_length(body) <= 2000),
  action_id  uuid,
  created_at timestamptz not null default now(),
  read_at    timestamptz
);
create index notifications_member_idx on public.notifications (member_id, created_at desc);

create function private.notifier(p_member uuid, p_level public.notification_level, p_title text,
                                 p_body text, p_action uuid)
returns void language sql security definer set search_path = ''
as $$
  insert into public.notifications (member_id, level, title, body, action_id)
  values (p_member, p_level, p_title, p_body, p_action);
$$;

-- -------------------------------------------------------------------------------------
-- Droits d'un rôle (sans contexte de connexion) — utilisé pour les approbateurs et l'exécution
-- -------------------------------------------------------------------------------------
create function private.role_access(p_role text, p_space text)
returns public.access_level language sql stable security definer set search_path = ''
as $$
  select coalesce((select p.access from public.role_space_permissions p
                    where p.role_id = p_role and p.space_id = p_space), 'aucun');
$$;

-- Qui peut approuver une action d'un espace : l'administrateur, ou un rôle qui a un accès aux
-- Approbations ET un accès total à l'espace concerné (ex. Resp. commercial → CRM, Finance →
-- facturation, Technique → technique).
create function private.role_peut_approuver(p_role text, p_space text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select private.role_access(p_role, 'administration') = 'total'
      or (private.role_access(p_role, 'approbations') in ('limite', 'total')
          and private.role_access(p_role, p_space) = 'total');
$$;

create function private.peut_approuver(p_space text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select coalesce(private.role_peut_approuver(private.current_role_id(), p_space), false);
$$;

-- -------------------------------------------------------------------------------------
-- Actions de TRIX
-- -------------------------------------------------------------------------------------
create type public.action_level as enum ('petit', 'moyen', 'grand', 'interdit');
create type public.action_status as enum (
  'prete',        -- petit : exécutable tout de suite
  'programmee',   -- moyen : exécutable après le délai d'annulation
  'en_attente',   -- grand : attend une décision humaine
  'approuvee',    -- grand : approuvée, exécutable avant expiration
  'en_cours', 'a_reessayer', 'executee', 'echec',
  'refusee', 'annulee', 'expiree',
  'bloquee'       -- interdit : jamais exécutée
);

create table public.agent_actions (
  id               uuid primary key default gen_random_uuid(),
  requested_by     uuid not null references public.members (id) on delete restrict,
  tool             text not null check (tool ~ '^[A-Za-z0-9_.]{1,100}$'),
  space_id         text not null references public.spaces (id) on delete restrict,
  summary          text not null check (char_length(summary) between 1 and 300),
  reason           text not null default '' check (char_length(reason) <= 1000),
  payload          jsonb not null,
  payload_hash     text not null,
  approved_hash    text,
  level            public.action_level not null,
  level_reasons    text[] not null default '{}',
  status           public.action_status not null,
  recipients       text[] not null default '{}',
  external_trigger boolean not null default false,
  idempotency_key  text not null unique check (char_length(idempotency_key) between 8 and 200),
  execute_after    timestamptz,
  expires_at       timestamptz,
  decided_by       uuid references public.members (id) on delete restrict,
  decided_at       timestamptz,
  decision_comment text check (char_length(decision_comment) <= 1000),
  reminded_at      timestamptz,
  escalated_at     timestamptz,
  attempts         smallint not null default 0 check (attempts between 0 and 3),
  executed_at      timestamptz,
  result           jsonb,
  error            text check (char_length(error) <= 2000),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  check (pg_column_size(payload) <= 200000),
  check (cardinality(recipients) <= 500)
);
create index agent_actions_status_idx on public.agent_actions (status, created_at);
create index agent_actions_requested_by_idx on public.agent_actions (requested_by, created_at desc);
create index agent_actions_space_idx on public.agent_actions (space_id, status);

alter table public.notifications
  add constraint notifications_action_fk foreign key (action_id) references public.agent_actions (id) on delete restrict;
create index notifications_action_idx on public.notifications (action_id);

create function private.empreinte_contenu(p jsonb)
returns text language sql immutable set search_path = ''
as $$ select encode(sha256(convert_to(p::text, 'UTF8')), 'hex'); $$;

create function private.niveau_rang(p public.action_level)
returns int language sql immutable set search_path = ''
as $$ select array_position(array['petit', 'moyen', 'grand', 'interdit']::public.action_level[], p); $$;

-- À la création : garde-fous de la base (ne peuvent que relever le niveau) et statut initial.
create function private.actions_avant_insertion()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  r public.agent_settings%rowtype;
begin
  select * into r from public.agent_settings where id = 1;
  if r.paused then
    raise exception 'TRIX est en pause. Rien n''est envoyé ni modifié.' using errcode = 'P0001';
  end if;

  new.payload_hash := private.empreinte_contenu(new.payload);
  new.approved_hash := null;
  new.decided_by := null;
  new.decided_at := null;
  new.attempts := 0;
  new.created_at := now();

  -- Envoi déclenché par un contenu externe : jamais « petit ».
  if new.external_trigger and new.level = 'petit' then
    new.level := 'moyen';
    new.level_reasons := array_append(new.level_reasons, 'déclenché par un contenu externe');
  end if;
  if new.level = 'moyen' then
    if cardinality(new.recipients) > r.max_destinataires_moyen then
      new.level := 'grand';
      new.level_reasons := array_append(new.level_reasons, format('plus de %s destinataires', r.max_destinataires_moyen));
    elsif (select count(*) from public.agent_actions a
            where a.requested_by = new.requested_by and a.level = 'moyen'
              and a.created_at > now() - interval '1 hour') >= r.plafond_moyen_membre_heure then
      new.level := 'grand';
      new.level_reasons := array_append(new.level_reasons, 'plafond horaire du membre atteint');
    elsif (select count(*) from public.agent_actions a
            where a.level = 'moyen' and a.created_at > now() - interval '1 hour') >= r.plafond_moyen_global_heure then
      new.level := 'grand';
      new.level_reasons := array_append(new.level_reasons, 'plafond horaire de TRIX atteint');
    end if;
  end if;

  new.status := case new.level
    when 'petit' then 'prete'
    when 'moyen' then 'programmee'
    when 'grand' then 'en_attente'
    else 'bloquee' end;
  new.execute_after := case when new.level = 'moyen'
                            then now() + make_interval(secs => r.delai_moyen_secondes) end;
  new.expires_at := case when new.level = 'grand'
                         then now() + make_interval(hours => r.expiration_approbation_heures) end;
  return new;
end;
$$;

create trigger actions_avant_insertion before insert on public.agent_actions
  for each row execute function private.actions_avant_insertion();

-- Machine à états : seules les transitions prévues sont possibles ; le contenu est figé,
-- sauf modification par l'approbateur au moment même de l'approbation.
create function private.actions_avant_maj()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_ok boolean;
begin
  if new.id <> old.id or new.requested_by <> old.requested_by or new.tool <> old.tool
     or new.space_id <> old.space_id or new.idempotency_key <> old.idempotency_key
     or new.created_at <> old.created_at or new.external_trigger <> old.external_trigger
     or new.recipients <> old.recipients then
    raise exception 'Ces informations d''une action ne changent pas.' using errcode = '42501';
  end if;
  if private.niveau_rang(new.level) < private.niveau_rang(old.level) then
    raise exception 'Le niveau d''une action ne peut pas être abaissé.' using errcode = '42501';
  end if;
  if new.payload is distinct from old.payload
     and not (old.status = 'en_attente' and new.status = 'approuvee') then
    raise exception 'Le contenu d''une action ne peut plus être modifié.' using errcode = '42501';
  end if;
  new.payload_hash := private.empreinte_contenu(new.payload);

  if new.status <> old.status then
    v_ok := case old.status
      when 'prete'       then new.status in ('en_cours', 'annulee')
      when 'programmee'  then new.status in ('en_cours', 'annulee')
      when 'en_attente'  then new.status in ('approuvee', 'refusee', 'expiree', 'annulee')
      when 'approuvee'   then new.status in ('en_cours', 'expiree', 'annulee')
      when 'en_cours'    then new.status in ('executee', 'echec', 'a_reessayer')
      when 'a_reessayer' then new.status in ('en_cours', 'echec', 'annulee')
      else false
    end;
    if not v_ok then
      raise exception 'Transition interdite : % → %.', old.status, new.status using errcode = '42501';
    end if;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

create trigger actions_avant_maj before update on public.agent_actions
  for each row execute function private.actions_avant_maj();

create trigger audit_agent_actions after insert or update on public.agent_actions
  for each row execute function private.audit_ligne();

-- -------------------------------------------------------------------------------------
-- Décisions humaines (appelées avec le jeton du membre)
-- -------------------------------------------------------------------------------------
create function public.decider_action(
  p_action_id uuid, p_decision text, p_commentaire text default null, p_payload_modifie jsonb default null)
returns public.action_status
language plpgsql security definer set search_path = ''
as $$
declare
  a     public.agent_actions%rowtype;
  v_uid uuid := (select auth.uid());
begin
  if p_decision not in ('approuver', 'refuser') then
    raise exception 'Décision inconnue.' using errcode = '22023';
  end if;
  select * into a from public.agent_actions where id = p_action_id for update;
  if not found or not private.peut_approuver(a.space_id) then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  -- Quatre yeux : on n'approuve pas sa propre demande (sauf l'administrateur).
  if a.requested_by = v_uid and not private.is_admin() then
    raise exception 'Vous ne pouvez pas approuver votre propre demande.' using errcode = '42501';
  end if;
  if a.status <> 'en_attente' then
    raise exception 'Cette demande n''attend plus de décision.' using errcode = 'P0001';
  end if;
  if a.expires_at <= now() then
    -- Pas d'exception ici : elle annulerait aussi le passage à « expirée ».
    update public.agent_actions set status = 'expiree' where id = a.id;
    perform private.notifier(a.requested_by, 'info', 'Demande expirée',
      'Cette demande a expiré après 24 heures. Rien n''a été envoyé. ' || a.summary, a.id);
    return 'expiree'::public.action_status;
  end if;

  if p_decision = 'approuver' then
    update public.agent_actions
       set status = 'approuvee',
           payload = coalesce(p_payload_modifie, a.payload),
           approved_hash = private.empreinte_contenu(coalesce(p_payload_modifie, a.payload)),
           decided_by = v_uid, decided_at = now(), decision_comment = p_commentaire
     where id = a.id;
    perform private.notifier(a.requested_by, 'info', 'Action approuvée', a.summary, a.id);
    return 'approuvee'::public.action_status;
  end if;

  update public.agent_actions
     set status = 'refusee', decided_by = v_uid, decided_at = now(), decision_comment = p_commentaire
   where id = a.id;
  perform private.notifier(a.requested_by, 'info', 'Action refusée', a.summary, a.id);
  return 'refusee'::public.action_status;
end;
$$;

-- Annuler : le demandeur ou un approbateur, tant que rien n'est parti.
create function public.annuler_action(p_action_id uuid)
returns public.action_status
language plpgsql security definer set search_path = ''
as $$
declare
  a public.agent_actions%rowtype;
begin
  select * into a from public.agent_actions where id = p_action_id for update;
  if not found or not private.is_active_member()
     or not (a.requested_by = (select auth.uid()) or private.peut_approuver(a.space_id)) then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if a.status not in ('prete', 'programmee', 'en_attente', 'approuvee', 'a_reessayer') then
    raise exception 'Cette action ne peut plus être annulée.' using errcode = 'P0001';
  end if;
  update public.agent_actions set status = 'annulee', decided_by = (select auth.uid()),
         decided_at = now() where id = a.id;
  return 'annulee'::public.action_status;
end;
$$;

-- -------------------------------------------------------------------------------------
-- Bouton pause (administrateur ou droit « total » sur Réglages de TRIX)
-- -------------------------------------------------------------------------------------
create function public.definir_pause(p_pause boolean)
returns boolean
language plpgsql security definer set search_path = ''
as $$
begin
  if private.sub_space_access('adm_reglages_trix') <> 'total' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  update public.agent_settings
     set paused = p_pause,
         paused_at = case when p_pause then now() end,
         paused_by = case when p_pause then (select auth.uid()) end,
         updated_at = now()
   where id = 1;
  return p_pause;
end;
$$;

-- -------------------------------------------------------------------------------------
-- Exécution (serveur uniquement, clé secrète) : la base vérifie TOUT au dernier moment
-- -------------------------------------------------------------------------------------
-- Renvoie {"ok": true, tool, payload, payload_hash} ou {"ok": false, "raison": ...}.
-- Pas d'exception pour les refus : elle annulerait aussi les changements de statut.
create function public.commencer_execution(p_action_id uuid)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  a      public.agent_actions%rowtype;
  v_role text;
  v_stat public.member_status;
begin
  if (select s.paused from public.agent_settings s where s.id = 1) then
    return jsonb_build_object('ok', false, 'raison', 'pause');
  end if;
  select * into a from public.agent_actions where id = p_action_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'raison', 'introuvable');
  end if;

  if a.status = 'approuvee' and a.expires_at <= now() then
    update public.agent_actions set status = 'expiree' where id = a.id;
    return jsonb_build_object('ok', false, 'raison', 'expiree');
  end if;

  if not (a.status = 'prete'
          or (a.status = 'programmee' and a.execute_after <= now())
          or (a.status = 'approuvee' and a.approved_hash = a.payload_hash)
          or a.status = 'a_reessayer') then
    return jsonb_build_object('ok', false, 'raison', 'non_executable', 'statut', a.status);
  end if;

  -- Le demandeur doit toujours être actif et avoir encore accès à l'espace.
  select m.role_id, m.status into v_role, v_stat from public.members m where m.id = a.requested_by;
  if v_stat <> 'actif' or private.role_access(v_role, a.space_id) not in ('limite', 'total') then
    update public.agent_actions set status = 'annulee', error = 'Droits du demandeur retirés.'
     where id = a.id;
    return jsonb_build_object('ok', false, 'raison', 'droits_retires');
  end if;

  update public.agent_actions set status = 'en_cours', attempts = attempts + 1 where id = a.id;
  return jsonb_build_object('ok', true, 'tool', a.tool, 'payload', a.payload,
                            'payload_hash', a.payload_hash);
end;
$$;

create function public.terminer_execution(
  p_action_id uuid, p_succes boolean, p_resultat jsonb default null, p_erreur text default null,
  p_reessayer boolean default false)
returns public.action_status
language plpgsql security definer set search_path = ''
as $$
declare
  a        public.agent_actions%rowtype;
  v_statut public.action_status;
begin
  select * into a from public.agent_actions where id = p_action_id for update;
  if not found or a.status <> 'en_cours' then
    raise exception 'Cette action n''est pas en cours.' using errcode = 'P0001';
  end if;
  v_statut := case when p_succes then 'executee'::public.action_status
                   when p_reessayer and a.attempts < 3 then 'a_reessayer'::public.action_status
                   else 'echec'::public.action_status end;
  update public.agent_actions
     set status = v_statut, result = p_resultat, error = left(p_erreur, 2000),
         executed_at = case when p_succes then now() end
   where id = a.id;
  if v_statut = 'echec' then
    perform private.notifier(a.requested_by, 'erreur', 'Action en échec', a.summary, a.id);
  end if;
  return v_statut;
end;
$$;

-- Échéances : rappel, escalade, expiration (appelée régulièrement par le serveur).
create function public.traiter_echeances()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  r          public.agent_settings%rowtype;
  a          record;
  m          record;
  v_rappels  int := 0;
  v_escalade int := 0;
  v_expirees int := 0;
begin
  select * into r from public.agent_settings where id = 1;

  for a in update public.agent_actions set status = 'expiree'
            where status in ('en_attente', 'approuvee') and expires_at <= now()
            returning id, requested_by, summary loop
    v_expirees := v_expirees + 1;
    perform private.notifier(a.requested_by, 'info', 'Demande expirée',
      'Cette demande a expiré après 24 heures. Rien n''a été envoyé. ' || a.summary, a.id);
  end loop;

  for a in update public.agent_actions set reminded_at = now()
            where status = 'en_attente' and reminded_at is null
              and created_at <= now() - make_interval(hours => r.rappel_approbation_heures)
            returning id, space_id, summary loop
    v_rappels := v_rappels + 1;
    for m in select mb.id from public.members mb
              where mb.status = 'actif' and private.role_peut_approuver(mb.role_id, a.space_id) loop
      perform private.notifier(m.id, 'a_valider', 'Rappel : décision attendue', a.summary, a.id);
    end loop;
  end loop;

  for a in update public.agent_actions set escalated_at = now()
            where status = 'en_attente' and escalated_at is null
              and created_at <= now() - make_interval(hours => r.escalade_approbation_heures)
            returning id, summary loop
    v_escalade := v_escalade + 1;
    for m in select mb.id from public.members mb
              where mb.status = 'actif' and private.role_access(mb.role_id, 'administration') = 'total' loop
      perform private.notifier(m.id, 'urgent', 'Décision en retard', a.summary, a.id);
    end loop;
  end loop;

  return jsonb_build_object('rappels', v_rappels, 'escalades', v_escalade, 'expirees', v_expirees);
end;
$$;

-- Prévenir les approbateurs dès qu'une action « grande » est créée ; l'administrateur dès
-- qu'une action interdite est tentée.
create function private.actions_apres_insertion()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  m record;
begin
  if new.status = 'en_attente' then
    for m in select mb.id from public.members mb
              where mb.status = 'actif' and mb.id <> new.requested_by
                and private.role_peut_approuver(mb.role_id, new.space_id) loop
      perform private.notifier(m.id, 'a_valider', 'Décision attendue', new.summary, new.id);
    end loop;
  elsif new.status = 'bloquee' then
    for m in select mb.id from public.members mb
              where mb.status = 'actif' and private.role_access(mb.role_id, 'administration') = 'total' loop
      perform private.notifier(m.id, 'urgent', 'Action interdite bloquée', new.summary, new.id);
    end loop;
  end if;
  return null;
end;
$$;

create trigger actions_apres_insertion after insert on public.agent_actions
  for each row execute function private.actions_apres_insertion();

-- Le niveau d'accès du membre connecté à un espace (utilisé par le serveur : « TRIX hérite du
-- rôle de la personne qui lui parle »).
create function public.mon_acces(p_espace text)
returns public.access_level
language sql stable security definer set search_path = ''
as $$ select private.space_access(p_espace); $$;

-- -------------------------------------------------------------------------------------
-- RLS et privilèges
-- -------------------------------------------------------------------------------------
alter table public.agent_settings enable row level security;
alter table public.audit_log      enable row level security;
alter table public.notifications  enable row level security;
alter table public.agent_actions  enable row level security;

create policy agent_settings_select on public.agent_settings for select to authenticated
  using (private.is_active_member());
create policy agent_settings_update on public.agent_settings for update to authenticated
  using (private.sub_space_access('adm_reglages_trix') = 'total')
  with check (private.sub_space_access('adm_reglages_trix') = 'total');

create policy audit_log_select on public.audit_log for select to authenticated
  using (private.sub_space_access('noj_journal_audit') in ('lecture', 'total'));

create policy notifications_select on public.notifications for select to authenticated
  using (member_id = (select auth.uid()) and private.is_active_member());
create policy notifications_update on public.notifications for update to authenticated
  using (member_id = (select auth.uid()) and private.is_active_member())
  with check (member_id = (select auth.uid()));

-- Le demandeur voit ses actions ; un approbateur voit celles de son domaine.
create policy agent_actions_select on public.agent_actions for select to authenticated
  using ((requested_by = (select auth.uid()) and private.is_active_member())
         or private.peut_approuver(space_id));

revoke all on public.agent_settings, public.audit_log, public.notifications, public.agent_actions
  from anon, authenticated, service_role;

grant select on public.agent_settings to authenticated;
grant update (delai_moyen_secondes, plafond_moyen_membre_heure, plafond_moyen_global_heure,
              max_destinataires_moyen, rappel_approbation_heures, escalade_approbation_heures,
              expiration_approbation_heures) on public.agent_settings to authenticated;
grant select on public.audit_log to authenticated;
grant select on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;
grant select on public.agent_actions to authenticated;

-- Serveur : crée les actions (après classement) et lit ; les changements d'état passent par les
-- fonctions ci-dessus. Jamais de DELETE ; jamais d'écriture directe dans le journal.
grant select, insert on public.agent_actions to service_role;
grant select on public.agent_settings, public.audit_log, public.notifications to service_role;

revoke all on all functions in schema private from public;
grant execute on function private.peut_approuver(text) to authenticated;

revoke all on function public.decider_action(uuid, text, text, jsonb),
                       public.annuler_action(uuid),
                       public.definir_pause(boolean),
                       public.verifier_journal(),
                       public.commencer_execution(uuid),
                       public.terminer_execution(uuid, boolean, jsonb, text, boolean),
                       public.traiter_echeances()
  from public, anon, authenticated;
revoke all on function public.mon_acces(text) from public, anon;
grant execute on function public.decider_action(uuid, text, text, jsonb),
                          public.annuler_action(uuid),
                          public.definir_pause(boolean),
                          public.verifier_journal(),
                          public.mon_acces(text) to authenticated;
grant execute on function public.commencer_execution(uuid),
                          public.terminer_execution(uuid, boolean, jsonb, text, boolean),
                          public.traiter_echeances(),
                          public.verifier_journal() to service_role;
