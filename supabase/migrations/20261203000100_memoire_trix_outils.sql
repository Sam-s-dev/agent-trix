-- =====================================================================================
-- Mémoire de TRIX et vitrine des outils
--   * mémoire durable PAR MEMBRE : faits et préférences que TRIX relit au début de chaque
--     conversation. Le membre voit tout, corrige, fait oublier (archivage). Personne d'autre
--     ne lit la mémoire d'un membre, pas même l'administrateur ;
--   * recherche dans SES conversations passées (messages du membre et de TRIX uniquement :
--     jamais les résultats d'outils, qui peuvent contenir du contenu externe) ;
--   * outils affichés sur la page de connexion : tirés des données, lisibles sans connexion
--     (nom et identifiant seulement).
-- =====================================================================================

create table public.trix_memoires (
  id               uuid primary key default gen_random_uuid(),
  member_id        uuid not null default auth.uid() references public.members (id) on delete restrict,
  contenu          text not null check (char_length(trim(contenu)) between 3 and 300),
  origine          text not null default 'membre' check (origine in ('membre', 'trix')),
  conversation_id  uuid references public.conversations (id) on delete restrict,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  archived_at      timestamptz
);
create index trix_memoires_member_idx on public.trix_memoires (member_id, created_at desc)
  where archived_at is null;
create index trix_memoires_conversation_idx on public.trix_memoires (conversation_id);

create function private.memoires_garde()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if (select count(*) from public.trix_memoires m
         where m.member_id = new.member_id and m.archived_at is null) >= 100 then
      raise exception 'Mémoire pleine : faites oublier des souvenirs avant d''en ajouter.'
        using errcode = 'P0001';
    end if;
    return new;
  end if;
  if new.member_id <> old.member_id or new.origine <> old.origine
     or new.created_at <> old.created_at
     or new.conversation_id is distinct from old.conversation_id then
    raise exception 'Ces informations d''un souvenir ne changent pas.' using errcode = '42501';
  end if;
  new.updated_at := now();
  return new;
end;
$$;
create trigger memoires_garde before insert or update on public.trix_memoires
  for each row execute function private.memoires_garde();
create trigger audit_trix_memoires after insert or update or delete on public.trix_memoires
  for each row execute function private.audit_ligne();

alter table public.trix_memoires enable row level security;
create policy trix_memoires_select on public.trix_memoires for select to authenticated
  using (member_id = (select auth.uid()) and private.is_active_member());
create policy trix_memoires_insert on public.trix_memoires for insert to authenticated
  with check (member_id = (select auth.uid()) and origine = 'membre' and private.is_active_member());
create policy trix_memoires_update on public.trix_memoires for update to authenticated
  using (member_id = (select auth.uid()) and private.is_active_member())
  with check (member_id = (select auth.uid()));

revoke all on public.trix_memoires from anon, authenticated, service_role;
grant select on public.trix_memoires to authenticated, service_role;
grant insert (contenu) on public.trix_memoires to authenticated;
grant update (contenu, archived_at) on public.trix_memoires to authenticated;
grant insert on public.trix_memoires to service_role;

-- Recherche plein texte (français) dans les conversations du membre connecté.
create index conversation_messages_recherche_idx on public.conversation_messages
  using gin (to_tsvector('french', content)) where role in ('membre', 'trix');

create function public.rechercher_mes_conversations(p_recherche text, p_limite integer default 8)
returns table (conversation_id uuid, titre text, role public.message_role, extrait text,
               date timestamptz)
language sql stable security invoker set search_path = ''
as $$
  select c.id, c.title, m.role,
         left(regexp_replace(m.content, '\s+', ' ', 'g'), 400),
         m.created_at
    from public.conversation_messages m
    join public.conversations c on c.id = m.conversation_id
   where c.member_id = (select auth.uid())
     and m.role in ('membre', 'trix')
     and to_tsvector('french', m.content) @@ websearch_to_tsquery('french', left(p_recherche, 200))
   order by ts_rank(to_tsvector('french', m.content),
                    websearch_to_tsquery('french', left(p_recherche, 200))) desc,
            m.created_at desc
   limit least(greatest(p_limite, 1), 20);
$$;

revoke all on function private.memoires_garde() from public;
revoke all on function public.rechercher_mes_conversations(text, integer) from public, anon;
grant execute on function public.rechercher_mes_conversations(text, integer) to authenticated;

-- ---------------------------------------------------------------------------- outils
create table public.outils (
  id                text primary key check (id ~ '^[a-z_]{1,40}$'),
  nom               text not null check (char_length(nom) between 1 and 80),
  phase             smallint not null check (phase between 1 and 9),
  position          smallint not null default 100,
  visible_connexion boolean not null default false,
  archived_at       timestamptz
);

insert into public.outils (id, nom, phase, position, visible_connexion) values
  ('gmail',          'Gmail',          1, 1, true),
  ('googlecalendar', 'Google Agenda',  1, 2, true),
  ('googledrive',    'Google Drive',   1, 3, true),
  ('googledocs',     'Google Docs',    1, 4, true),
  ('googlesheets',   'Google Sheets',  1, 5, true),
  ('whatsapp',       'WhatsApp',       2, 6, false),
  ('zoom',           'Zoom',           2, 7, false),
  ('notion',         'Notion',         2, 8, false),
  ('trello',         'Trello',         2, 9, false),
  ('typeform',       'Typeform',       2, 10, false),
  ('facebook',       'Facebook',       3, 11, false),
  ('instagram',      'Instagram',      3, 12, false),
  ('tiktok',         'TikTok',         3, 13, false),
  ('youtube',        'YouTube',        3, 14, false),
  ('mailchimp',      'Mailchimp',      3, 15, false),
  ('github',         'GitHub',         3, 16, false),
  ('sentry',         'Sentry',         3, 17, false),
  ('fedapay',        'FedaPay',        3, 18, false);

create trigger audit_outils after insert or update or delete on public.outils
  for each row execute function private.audit_ligne();

alter table public.outils enable row level security;
-- Page de connexion : seuls les outils marqués « visibles », nom et identifiant.
create policy outils_select_public on public.outils for select to anon
  using (visible_connexion and archived_at is null);
create policy outils_select on public.outils for select to authenticated
  using (private.is_active_member());
create policy outils_update on public.outils for update to authenticated
  using (private.is_admin()) with check (private.is_admin());

revoke all on public.outils from anon, authenticated, service_role;
grant select (id, nom, position) on public.outils to anon;
grant select on public.outils to authenticated, service_role;
grant update (nom, position, visible_connexion, archived_at) on public.outils to authenticated;
