-- =====================================================================================
-- Étape 5 · Connexions aux outils (Composio)
--   * connexion d'entreprise : faite une fois par l'administrateur, utilisée selon les droits ;
--   * connexion personnelle : chaque membre connecte son propre compte (plus tard).
-- Écriture réservée au serveur, après vérification du droit « total » sur le sous-espace
-- Administration › Connexions aux outils. Aucun secret ici : les jetons OAuth restent chez
-- Composio, nous ne gardons que des identifiants et un état.
-- =====================================================================================

create type public.integration_kind as enum ('entreprise', 'personnelle');
create type public.integration_status as enum (
  'non_connecte', 'connexion_en_cours', 'actif', 'a_reconnecter', 'erreur', 'en_pause');

create table public.integrations (
  id                            uuid primary key default gen_random_uuid(),
  toolkit                       text not null check (toolkit ~ '^[a-z_]{1,40}$'),
  kind                          public.integration_kind not null,
  member_id                     uuid references public.members (id) on delete restrict,
  composio_user_id              text not null check (char_length(composio_user_id) between 3 and 100),
  composio_auth_config_id       text check (char_length(composio_auth_config_id) <= 100),
  composio_connected_account_id text check (char_length(composio_connected_account_id) <= 100),
  account_email                 text check (char_length(account_email) <= 254),
  status                        public.integration_status not null default 'non_connecte',
  last_error                    text check (char_length(last_error) <= 500),
  last_activity_at              timestamptz,
  connected_by                  uuid references public.members (id) on delete restrict,
  created_at                    timestamptz not null default now(),
  updated_at                    timestamptz not null default now(),
  constraint integrations_proprietaire check ((kind = 'entreprise') = (member_id is null))
);
create unique index integrations_entreprise_unique on public.integrations (toolkit) where kind = 'entreprise';
create unique index integrations_personnelle_unique on public.integrations (toolkit, member_id) where kind = 'personnelle';
create index integrations_member_idx on public.integrations (member_id);
create index integrations_connected_by_idx on public.integrations (connected_by);

create trigger audit_integrations after insert or update or delete on public.integrations
  for each row execute function private.audit_ligne();

create function private.integrations_avant_maj()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.toolkit <> old.toolkit or new.kind <> old.kind or new.member_id is distinct from old.member_id
     or new.created_at <> old.created_at then
    raise exception 'Ces informations d''une connexion ne changent pas.' using errcode = '42501';
  end if;
  new.updated_at := now();
  return new;
end;
$$;
create trigger integrations_avant_maj before update on public.integrations
  for each row execute function private.integrations_avant_maj();

-- Droit du membre connecté sur un sous-espace (pour le serveur).
create function public.mon_acces_sous_espace(p_sous_espace text)
returns public.access_level
language sql stable security definer set search_path = ''
as $$ select private.sub_space_access(p_sous_espace); $$;

alter table public.integrations enable row level security;

-- Tout membre actif voit l'état des connexions d'entreprise (« Gmail à reconnecter ») ;
-- chacun voit ses connexions personnelles ; l'administration voit tout.
create policy integrations_select on public.integrations for select to authenticated
  using (private.is_active_member()
         and (kind = 'entreprise'
              or member_id = (select auth.uid())
              or private.sub_space_access('adm_connexions') = 'total'));

revoke all on public.integrations from anon, authenticated, service_role;
grant select on public.integrations to authenticated;
grant select, insert, update on public.integrations to service_role;

revoke all on function private.integrations_avant_maj() from public;
revoke all on function public.mon_acces_sous_espace(text) from public, anon;
grant execute on function public.mon_acces_sous_espace(text) to authenticated;
