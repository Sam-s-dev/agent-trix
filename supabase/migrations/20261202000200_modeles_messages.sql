-- =====================================================================================
-- Étape 8 · Modèles de messages approuvés
--   * un modèle est écrit par un membre ayant le droit d'écrire dans l'espace, puis approuvé
--     par UNE AUTRE personne ayant le droit d'approuver dans cet espace (quatre yeux) ;
--   * l'approbation est liée à l'empreinte du texte : toute modification remet le modèle en
--     brouillon (il faut le réapprouver) ;
--   * les seules variables permises sont remplies PAR LE SERVEUR depuis le CRM et le profil
--     ({{prenom}}, {{nom_complet}}, {{entreprise}}, {{mon_prenom}}) : ni le modèle IA ni le
--     client ne peuvent glisser de texte libre dans un message « approuvé » ;
--   * jamais de suppression : archivage.
-- =====================================================================================

create type public.template_status as enum ('brouillon', 'approuve');

create table public.message_templates (
  id            uuid primary key default gen_random_uuid(),
  space_id      text not null references public.spaces (id) on delete restrict,
  name          text not null check (char_length(trim(name)) between 1 and 120),
  kind          text not null check (kind in ('nouveau', 'reponse')),
  subject       text not null default '' check (char_length(subject) <= 200),
  body          text not null check (char_length(body) between 1 and 10000),
  status        public.template_status not null default 'brouillon',
  content_hash  text,
  created_by    uuid not null default auth.uid() references public.members (id) on delete restrict,
  approved_by   uuid references public.members (id) on delete restrict,
  approved_at   timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  archived_at   timestamptz,
  constraint modele_variables_permises check (
    (subject || ' ' || body) !~ '\{\{(?!(prenom|nom_complet|entreprise|mon_prenom)\}\})'),
  constraint modele_objet_si_nouveau check (kind = 'reponse' or char_length(trim(subject)) > 0),
  constraint modele_approbation_coherente check (
    (status = 'approuve') = (approved_by is not null and approved_at is not null
                             and content_hash is not null)),
  constraint modele_quatre_yeux check (approved_by is null or approved_by <> created_by)
);
create index message_templates_space_idx on public.message_templates (space_id, status);
create index message_templates_created_by_idx on public.message_templates (created_by);
create index message_templates_approved_by_idx on public.message_templates (approved_by);

create function private.empreinte_modele(p_kind text, p_subject text, p_body text)
returns text language sql immutable set search_path = ''
as $$
  select encode(sha256(convert_to(p_kind || E'\n' || p_subject || E'\n' || p_body, 'UTF8')), 'hex');
$$;

create function private.modeles_avant_maj()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.created_by <> old.created_by or new.space_id <> old.space_id or new.kind <> old.kind
     or new.created_at <> old.created_at then
    raise exception 'Ces informations d''un modèle ne changent pas.' using errcode = '42501';
  end if;
  -- Texte modifié : l'approbation ne vaut plus.
  if new.subject <> old.subject or new.body <> old.body then
    new.status := 'brouillon';
    new.approved_by := null;
    new.approved_at := null;
    new.content_hash := null;
  end if;
  new.updated_at := now();
  return new;
end;
$$;
create trigger modeles_avant_maj before update on public.message_templates
  for each row execute function private.modeles_avant_maj();
create trigger audit_message_templates after insert or update or delete on public.message_templates
  for each row execute function private.audit_ligne();

-- Approbation : quatre yeux, droit d'approuver dans l'espace, empreinte du texte exact.
create function public.approuver_modele(p_modele_id uuid)
returns public.message_templates
language plpgsql security definer set search_path = ''
as $$
declare
  v_moi uuid := (select auth.uid());
  m public.message_templates;
begin
  select * into m from public.message_templates where id = p_modele_id for update;
  if not found or not private.is_active_member()
     or private.space_access(m.space_id) = 'aucun' then
    raise exception 'Modèle introuvable.' using errcode = 'P0002';
  end if;
  if m.archived_at is not null then
    raise exception 'Ce modèle est archivé.' using errcode = 'P0001';
  end if;
  if m.created_by = v_moi then
    raise exception 'Vous ne pouvez pas approuver votre propre modèle.' using errcode = 'P0001';
  end if;
  if not private.peut_approuver(m.space_id) then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  update public.message_templates
     set status = 'approuve', approved_by = v_moi, approved_at = now(),
         content_hash = private.empreinte_modele(m.kind, m.subject, m.body)
   where id = p_modele_id
  returning * into m;
  return m;
end;
$$;

alter table public.message_templates enable row level security;

create policy message_templates_select on public.message_templates for select to authenticated
  using (private.is_active_member() and private.space_access(space_id) <> 'aucun');
create policy message_templates_insert on public.message_templates for insert to authenticated
  with check (created_by = (select auth.uid()) and status = 'brouillon'
              and private.space_access(space_id) in ('limite', 'total'));
create policy message_templates_update on public.message_templates for update to authenticated
  using (private.space_access(space_id) in ('limite', 'total'))
  with check (private.space_access(space_id) in ('limite', 'total'));

revoke all on public.message_templates from anon, authenticated, service_role;
grant select on public.message_templates to authenticated, service_role;
grant insert (space_id, name, kind, subject, body) on public.message_templates to authenticated;
grant update (name, subject, body, archived_at) on public.message_templates to authenticated;

revoke all on function private.empreinte_modele(text, text, text),
                       private.modeles_avant_maj() from public;
revoke all on function public.approuver_modele(uuid) from public, anon;
grant execute on function public.approuver_modele(uuid) to authenticated;
