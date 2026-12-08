-- =====================================================================================
-- Étape 2 · Skills de TRIX : procédures de travail de l'entreprise + fichiers joints
--
--   * un skill = une procédure (méthode, structure, ton) et des fichiers joints (références,
--     gabarits, exemples). C'est du TEXTE : aucun code n'est jamais exécuté ; TRIX n'agit
--     toujours qu'avec ses outils contrôlés (classement, approbations, pause, journal) ;
--   * écrit par une personne ayant le droit « total » sur « Skills de TRIX », approuvé par
--     UNE AUTRE personne ayant ce droit (quatre yeux) ;
--   * l'approbation est liée à l'empreinte du contenu exact (procédure + fichiers) : toute
--     modification remet le skill en brouillon. TRIX ne charge qu'un skill approuvé dont
--     l'empreinte correspond encore ;
--   * TRIX ne peut ni créer ni modifier un skill (aucun outil) : un contenu externe (mail,
--     document) ne peut jamais devenir une procédure ;
--   * jamais de suppression : archivage.
-- =====================================================================================

insert into public.sub_spaces (id, space_id, name, position)
values ('adm_skills_trix', 'administration', 'Skills de TRIX', 7);

create type public.skill_status as enum ('brouillon', 'approuve');

create table public.trix_skills (
  id           uuid primary key default gen_random_uuid(),
  slug         text not null unique check (slug ~ '^[a-z][a-z0-9_]{2,59}$'),
  name         text not null check (char_length(trim(name)) between 1 and 120),
  description  text not null check (char_length(trim(description)) between 1 and 500),
  procedure    text not null check (char_length(procedure) between 1 and 20000),
  espaces      text[] not null default '{}',
  status       public.skill_status not null default 'brouillon',
  content_hash text,
  -- null = importé par l'équipe technique (données privées de l'entreprise)
  created_by   uuid default auth.uid() references public.members (id) on delete restrict,
  approved_by  uuid references public.members (id) on delete restrict,
  approved_at  timestamptz,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  archived_at  timestamptz,
  constraint skill_espaces_valides check (cardinality(espaces) <= 13),
  constraint skill_approbation_coherente check (
    (status = 'approuve') = (approved_by is not null and approved_at is not null
                             and content_hash is not null)),
  constraint skill_quatre_yeux check (approved_by is null or created_by is null
                                      or approved_by <> created_by)
);
create index trix_skills_created_by_idx on public.trix_skills (created_by);
create index trix_skills_approved_by_idx on public.trix_skills (approved_by);

create table public.trix_skill_fichiers (
  id          uuid primary key default gen_random_uuid(),
  skill_id    uuid not null references public.trix_skills (id) on delete restrict,
  nom         text not null check (nom ~ '^[\w][\w .''-]{0,79}$'),
  genre       text not null check (genre in ('reference', 'gabarit', 'exemple')),
  contenu     text not null check (char_length(contenu) between 1 and 30000),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  archived_at timestamptz,
  unique (skill_id, nom)
);

-- Empreinte du contenu exact : procédure + fichiers actifs (ordre stable).
create function private.empreinte_skill(p_skill_id uuid)
returns text language sql stable security definer set search_path = ''
as $$
  select encode(sha256(convert_to(
           s.name || E'\n' || s.description || E'\n' || s.procedure || E'\n' ||
           coalesce((select string_agg(f.nom || E'\n' || f.genre || E'\n' || f.contenu, E'\n---\n' order by f.nom)
                       from public.trix_skill_fichiers f
                      where f.skill_id = s.id and f.archived_at is null), ''),
         'UTF8')), 'hex')
    from public.trix_skills s where s.id = p_skill_id;
$$;

-- Modification du skill : l'approbation ne vaut plus.
create function private.skills_avant_maj()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.slug <> old.slug or new.created_by is distinct from old.created_by
     or new.created_at <> old.created_at then
    raise exception 'Ces informations d''un skill ne changent pas.' using errcode = '42501';
  end if;
  if new.name <> old.name or new.description <> old.description or new.procedure <> old.procedure
     or new.espaces <> old.espaces or new.archived_at is distinct from old.archived_at then
    new.status := 'brouillon';
    new.approved_by := null;
    new.approved_at := null;
    new.content_hash := null;
  end if;
  new.updated_at := now();
  return new;
end;
$$;
create trigger skills_avant_maj before update on public.trix_skills
  for each row execute function private.skills_avant_maj();

-- Modification d'un fichier joint : le skill repasse en brouillon.
create function private.skill_fichiers_apres()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.skill_id <> old.skill_id then
    raise exception 'Un fichier ne change pas de skill.' using errcode = '42501';
  end if;
  update public.trix_skills
     set status = 'brouillon', approved_by = null, approved_at = null, content_hash = null,
         updated_at = now()
   where id = new.skill_id and status = 'approuve';
  return null;
end;
$$;
create trigger skill_fichiers_apres after insert or update on public.trix_skill_fichiers
  for each row execute function private.skill_fichiers_apres();

create trigger skill_fichiers_modifie before update on public.trix_skill_fichiers
  for each row execute function private.horodater();

create trigger audit_trix_skills after insert or update or delete on public.trix_skills
  for each row execute function private.audit_ligne();
create trigger audit_trix_skill_fichiers after insert or update or delete on public.trix_skill_fichiers
  for each row execute function private.audit_ligne();

-- Droit de gérer les skills (piloté par les données : sous-espace « Skills de TRIX »).
create function private.gere_skills()
returns boolean language sql stable security definer set search_path = ''
as $$ select private.is_active_member() and private.sub_space_access('adm_skills_trix') = 'total'; $$;

-- Approbation : quatre yeux, droit de gérer, empreinte du contenu exact.
create function public.approuver_skill(p_skill_id uuid)
returns public.trix_skills
language plpgsql security definer set search_path = ''
as $$
declare
  v_moi uuid := (select auth.uid());
  s public.trix_skills;
begin
  if not private.gere_skills() then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  select * into s from public.trix_skills where id = p_skill_id for update;
  if not found then
    raise exception 'Skill introuvable.' using errcode = 'P0002';
  end if;
  if s.archived_at is not null then
    raise exception 'Ce skill est archivé.' using errcode = 'P0001';
  end if;
  if s.created_by = v_moi then
    raise exception 'Vous ne pouvez pas approuver votre propre skill : une autre personne doit le relire.'
      using errcode = 'P0001';
  end if;
  update public.trix_skills
     set status = 'approuve', approved_by = v_moi, approved_at = now(),
         content_hash = private.empreinte_skill(p_skill_id)
   where id = p_skill_id
  returning * into s;
  return s;
end;
$$;

-- Ce que TRIX peut charger : uniquement un skill approuvé dont le contenu n'a pas bougé.
create function public.charger_skill(p_slug text)
returns jsonb
language sql stable security invoker set search_path = ''
as $$
  select jsonb_build_object(
           'skill', s.slug, 'nom', s.name, 'procedure', s.procedure,
           'fichiers', coalesce((select jsonb_agg(jsonb_build_object('nom', f.nom, 'genre', f.genre) order by f.nom)
                                   from public.trix_skill_fichiers f
                                  where f.skill_id = s.id and f.archived_at is null), '[]'::jsonb))
    from public.trix_skills s
   where s.slug = p_slug and s.status = 'approuve' and s.archived_at is null
     and s.content_hash = private.empreinte_skill(s.id);
$$;

create function public.lire_fichier_skill(p_slug text, p_nom text)
returns text
language sql stable security invoker set search_path = ''
as $$
  select f.contenu
    from public.trix_skills s
    join public.trix_skill_fichiers f on f.skill_id = s.id and f.archived_at is null
   where s.slug = p_slug and f.nom = p_nom and s.status = 'approuve' and s.archived_at is null
     and s.content_hash = private.empreinte_skill(s.id);
$$;

alter table public.trix_skills enable row level security;
alter table public.trix_skill_fichiers enable row level security;

-- Lecture : tout membre actif (TRIX lit avec le jeton du membre) ; écriture : droit « total ».
create policy trix_skills_select on public.trix_skills for select to authenticated
  using (private.is_active_member());
create policy trix_skills_insert on public.trix_skills for insert to authenticated
  with check (private.gere_skills() and created_by = (select auth.uid()) and status = 'brouillon');
create policy trix_skills_update on public.trix_skills for update to authenticated
  using (private.gere_skills()) with check (private.gere_skills());

create policy skill_fichiers_select on public.trix_skill_fichiers for select to authenticated
  using (private.is_active_member());
create policy skill_fichiers_insert on public.trix_skill_fichiers for insert to authenticated
  with check (private.gere_skills());
create policy skill_fichiers_update on public.trix_skill_fichiers for update to authenticated
  using (private.gere_skills()) with check (private.gere_skills());

revoke all on public.trix_skills, public.trix_skill_fichiers from anon, authenticated, service_role;
grant select on public.trix_skills, public.trix_skill_fichiers to authenticated, service_role;
grant insert (slug, name, description, procedure, espaces) on public.trix_skills to authenticated;
grant update (name, description, procedure, espaces, archived_at) on public.trix_skills to authenticated;
grant insert (skill_id, nom, genre, contenu) on public.trix_skill_fichiers to authenticated;
grant update (nom, genre, contenu, archived_at) on public.trix_skill_fichiers to authenticated;

revoke all on function private.empreinte_skill(uuid), private.skills_avant_maj(),
  private.skill_fichiers_apres(), private.gere_skills() from public;
grant execute on function private.empreinte_skill(uuid), private.gere_skills() to authenticated;
revoke all on function public.approuver_skill(uuid), public.charger_skill(text),
  public.lire_fichier_skill(text, text) from public, anon;
grant execute on function public.approuver_skill(uuid), public.charger_skill(text),
  public.lire_fichier_skill(text, text) to authenticated;
