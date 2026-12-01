-- =====================================================================================
-- Étape 6 · Conversations avec TRIX
--   * chaque membre ne voit QUE ses conversations (même l'administrateur ne lit pas celles
--     des autres : ce qui compte est journalisé dans les actions) ;
--   * les messages sont en ajout seul (jamais modifiés ni supprimés) ;
--   * écriture réservée au serveur, après vérification de propriété avec le jeton du membre ;
--   * dès qu'un contenu externe (mail…) a été lu dans une conversation, elle le reste
--     (« external_content_read » ne revient jamais à faux) : tout envoi qui en découle est
--     marqué « déclenché par un contenu externe » et n'est jamais « petit ».
-- =====================================================================================

create type public.message_role as enum ('membre', 'trix', 'outil');

create table public.conversations (
  id                     uuid primary key default gen_random_uuid(),
  member_id              uuid not null references public.members (id) on delete restrict,
  space_id               text not null references public.spaces (id) on delete restrict,
  title                  text not null check (char_length(title) between 1 and 120),
  external_content_read  boolean not null default false,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),
  archived_at            timestamptz
);
create index conversations_member_idx on public.conversations (member_id, updated_at desc);
create index conversations_space_idx on public.conversations (space_id);

create table public.conversation_messages (
  id               bigint generated always as identity primary key,
  conversation_id  uuid not null references public.conversations (id) on delete restrict,
  role             public.message_role not null,
  content          text not null check (char_length(content) <= 60000),
  tool_name        text check (tool_name ~ '^[A-Za-z0-9_.]{1,100}$'),
  tool_call_id     text check (char_length(tool_call_id) <= 200),
  tool_calls       jsonb,
  action_id        uuid references public.agent_actions (id) on delete restrict,
  external         boolean not null default false,  -- contenu venu de l'extérieur (donnée)
  suspicious       boolean not null default false,  -- détecteur de manipulation déclenché
  tokens           integer not null default 0 check (tokens >= 0),
  created_at       timestamptz not null default now(),
  constraint messages_outil check ((role = 'outil') = (tool_call_id is not null))
);
create index conversation_messages_conv_idx on public.conversation_messages (conversation_id, id);
create index conversation_messages_action_idx on public.conversation_messages (action_id);

create trigger audit_conversations after insert or update or delete on public.conversations
  for each row execute function private.audit_ligne();

create function private.conversations_avant_maj()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.member_id <> old.member_id or new.space_id <> old.space_id
     or new.created_at <> old.created_at then
    raise exception 'Ces informations d''une conversation ne changent pas.' using errcode = '42501';
  end if;
  if old.external_content_read and not new.external_content_read then
    raise exception 'Un contenu externe lu ne s''oublie pas.' using errcode = '42501';
  end if;
  new.updated_at := now();
  return new;
end;
$$;
create trigger conversations_avant_maj before update on public.conversations
  for each row execute function private.conversations_avant_maj();

create function private.messages_ajout_seul()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  raise exception 'Les messages ne sont jamais modifiés ni supprimés.' using errcode = '42501';
end;
$$;
create trigger messages_ajout_seul before update or delete on public.conversation_messages
  for each row execute function private.messages_ajout_seul();

-- Plafond de messages à TRIX par membre et par heure (protège l'offre gratuite du modèle).
alter table public.agent_settings
  add column ia_messages_membre_heure integer not null default 30
    check (ia_messages_membre_heure between 0 and 1000);

alter table public.conversations enable row level security;
alter table public.conversation_messages enable row level security;

create policy conversations_select on public.conversations for select to authenticated
  using (member_id = (select auth.uid()) and private.is_active_member());
create policy conversation_messages_select on public.conversation_messages for select to authenticated
  using (private.is_active_member()
         and exists (select 1 from public.conversations c
                     where c.id = conversation_id and c.member_id = (select auth.uid())));

revoke all on public.conversations, public.conversation_messages from anon, authenticated, service_role;
grant select on public.conversations, public.conversation_messages to authenticated;
grant select, insert on public.conversations, public.conversation_messages to service_role;
grant update (title, external_content_read, archived_at) on public.conversations to service_role;
grant update (ia_messages_membre_heure) on public.agent_settings to authenticated;

revoke all on function private.conversations_avant_maj(), private.messages_ajout_seul() from public;
