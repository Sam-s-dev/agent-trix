-- =====================================================================================
-- Étape 3 · Archive numérique (un seul moteur, une archive par espace qui en a besoin)
--
--   * documents          : la fiche de chaque document (type, client, produit, montant, date,
--                          référence, étiquettes, texte cherchable, fichier privé + empreinte) ;
--   * document_versions  : l'historique de chaque modification (ajout seul) ;
--   * document_favoris   : les favoris de chacun (personnels) ;
--   * stockage « archives » : fichiers PRIVÉS, chemin <espace>/<document>/<fichier>.
--
-- Droits (selon l'accès du rôle à l'espace du document) :
--   * lecture   : voir, chercher, télécharger, mettre en favori ;
--   * limité    : + déposer, modifier et archiver SES documents ;
--   * total     : + tout modifier, épingler pour l'équipe, corbeille et restauration ;
--   * l'espace Documents (« Toutes les archives ») montre tout ce que le membre peut voir.
-- Jamais de suppression définitive : corbeille (restaurable). Un document VERROUILLÉ (ex. une
-- facture définitive) ne change plus et ne va jamais à la corbeille. Tout est journalisé.
-- =====================================================================================

-- Les archives des espaces qui en ont besoin (données : on peut en ajouter sans code).
insert into public.sub_spaces (id, space_id, name, position) values
  ('tdb_archives', 'tableau_de_bord', 'Rapports archivés',             20),
  ('crm_archives', 'ventes_crm',      'Archives commerciales',         20),
  ('cli_archives', 'clients_support', 'Documents clients',             20),
  ('reu_archives', 'reunions_agenda', 'Comptes rendus archivés',       20),
  ('fac_archives', 'facturation',     'Archives de facturation',       20),
  ('doc_archives', 'documents',       'Toutes les archives',           0);

-- array_to_string est « stable » : enveloppe immuable pour la colonne de recherche.
create function private.tags_en_texte(p_tags text[])
returns text language sql immutable set search_path = ''
as $$ select coalesce(array_to_string(p_tags, ' '), ''); $$;

create table public.documents (
  id             uuid primary key default gen_random_uuid(),
  space_id       text not null references public.spaces (id) on delete restrict,
  type           text not null check (type in ('facture', 'proforma', 'avoir', 'recu', 'devis',
                   'proposition', 'contrat', 'compte_rendu', 'rapport', 'document_client', 'autre')),
  titre          text not null check (char_length(trim(titre)) between 1 and 200),
  description    text not null default '' check (char_length(description) <= 2000),
  company_id     uuid references public.companies (id) on delete restrict,
  product_id     text references public.products (id) on update cascade on delete restrict,
  montant_gnf    bigint check (montant_gnf between 0 and 100000000000),
  date_document  date not null default current_date,
  reference      text not null default '' check (char_length(reference) <= 60),
  tags           text[] not null default '{}' check (cardinality(tags) <= 15),
  texte          text not null default '' check (char_length(texte) <= 200000),
  fichier_chemin text unique check (fichier_chemin ~ '^[a-z_]+/[0-9a-f-]{36}/[^/]{1,120}$'),
  fichier_nom    text check (char_length(fichier_nom) <= 120),
  fichier_type   text check (char_length(fichier_type) <= 100),
  fichier_taille bigint check (fichier_taille between 0 and 52428800),
  fichier_hash   text check (fichier_hash ~ '^[0-9a-f]{64}$'),
  origine        text not null default 'membre' check (origine in ('membre', 'trix', 'systeme')),
  verrouille     boolean not null default false,
  version        integer not null default 1,
  epingle_le     timestamptz,
  epingle_par    uuid references public.members (id) on delete restrict,
  supprime_le    timestamptz,
  supprime_par   uuid references public.members (id) on delete restrict,
  created_by     uuid default auth.uid() references public.members (id) on delete restrict,
  updated_by     uuid references public.members (id) on delete restrict,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  archived_at    timestamptz,
  recherche      tsvector generated always as (
    setweight(to_tsvector('french'::regconfig, coalesce(titre, '') || ' ' || coalesce(reference, '')), 'A') ||
    setweight(to_tsvector('french'::regconfig, private.tags_en_texte(tags) || ' ' || coalesce(description, '')), 'B') ||
    setweight(to_tsvector('french'::regconfig, coalesce(texte, '')), 'C')) stored,
  constraint document_fichier_complet check (
    (fichier_chemin is null) = (fichier_nom is null) and (fichier_chemin is null) = (fichier_hash is null)),
  constraint document_fichier_dans_son_espace check (
    fichier_chemin is null or split_part(fichier_chemin, '/', 1) = space_id
    and split_part(fichier_chemin, '/', 2) = id::text)
);
create index documents_recherche_idx on public.documents using gin (recherche);
create index documents_espace_idx on public.documents (space_id, date_document desc);
create index documents_company_idx on public.documents (company_id);
create index documents_product_idx on public.documents (product_id);
create index documents_created_by_idx on public.documents (created_by);
create index documents_updated_by_idx on public.documents (updated_by);
create index documents_epingle_par_idx on public.documents (epingle_par);
create index documents_supprime_par_idx on public.documents (supprime_par);

create table public.document_versions (
  id          bigint generated always as identity primary key,
  document_id uuid not null references public.documents (id) on delete restrict,
  version     integer not null,
  donnees     jsonb not null,
  modifie_par uuid references public.members (id) on delete restrict,
  modifie_le  timestamptz not null default now()
);
create index document_versions_doc_idx on public.document_versions (document_id, version desc);
create index document_versions_par_idx on public.document_versions (modifie_par);

create table public.document_favoris (
  member_id   uuid not null default auth.uid() references public.members (id) on delete restrict,
  document_id uuid not null references public.documents (id) on delete restrict,
  actif       boolean not null default true,
  updated_at  timestamptz not null default now(),
  primary key (member_id, document_id)
);
create index document_favoris_doc_idx on public.document_favoris (document_id);

-- -------------------------------------------------------------------------------------
-- Gardes : droits fins, verrou, corbeille, historique
-- -------------------------------------------------------------------------------------
create function private.documents_avant_maj()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_moi    uuid := (select auth.uid());
  v_acces  public.access_level := private.space_access(old.space_id);
  v_contenu boolean := new.titre <> old.titre or new.type <> old.type
    or new.description <> old.description or new.company_id is distinct from old.company_id
    or new.product_id is distinct from old.product_id or new.montant_gnf is distinct from old.montant_gnf
    or new.date_document <> old.date_document or new.reference <> old.reference
    or new.tags <> old.tags or new.texte <> old.texte
    or new.fichier_chemin is distinct from old.fichier_chemin;
begin
  if new.space_id <> old.space_id or new.created_by is distinct from old.created_by
     or new.created_at <> old.created_at or new.origine <> old.origine then
    raise exception 'Ces informations d''un document ne changent pas.' using errcode = '42501';
  end if;

  -- Contrôles réservés aux membres (une tâche système explicitement listée n'a pas de membre).
  if v_moi is not null then
    if new.verrouille <> old.verrouille then
      raise exception 'Le verrou d''un document ne se modifie pas.' using errcode = '42501';
    end if;
    if v_acces <> 'total' and (new.epingle_le is distinct from old.epingle_le
                               or new.supprime_le is distinct from old.supprime_le) then
      raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
    end if;
    if old.supprime_le is not null and new.supprime_le is not null and v_contenu then
      raise exception 'Ce document est dans la corbeille : restaurez-le avant de le modifier.'
        using errcode = 'P0001';
    end if;
  end if;

  if old.verrouille then
    if v_contenu or (new.fichier_hash is distinct from old.fichier_hash) then
      raise exception 'Ce document est verrouillé (ex. facture définitive) : il ne se modifie plus.'
        using errcode = 'P0001';
    end if;
    if new.supprime_le is not null then
      raise exception 'Un document verrouillé ne va jamais à la corbeille.' using errcode = 'P0001';
    end if;
  end if;

  new.epingle_par  := case when new.epingle_le is null then null
                           when old.epingle_le is null then v_moi else old.epingle_par end;
  new.supprime_par := case when new.supprime_le is null then null
                           when old.supprime_le is null then v_moi else old.supprime_par end;
  new.updated_by := v_moi;
  new.updated_at := now();

  -- Historique : l'état précédent est conservé à chaque modification du contenu.
  if v_contenu or new.fichier_hash is distinct from old.fichier_hash then
    insert into public.document_versions (document_id, version, donnees, modifie_par)
    values (old.id, old.version, to_jsonb(old) - 'recherche', v_moi);
    new.version := old.version + 1;
  end if;
  return new;
end;
$$;
create trigger documents_avant_maj before update on public.documents
  for each row execute function private.documents_avant_maj();

create trigger audit_documents after insert or update or delete on public.documents
  for each row execute function private.audit_ligne();

-- Favori : bascule pour soi-même uniquement.
create function public.basculer_favori(p_document_id uuid)
returns boolean
language plpgsql security invoker set search_path = ''
as $$
declare
  v_actif boolean;
begin
  if not exists (select 1 from public.documents where id = p_document_id) then
    raise exception 'Document introuvable.' using errcode = 'P0002';
  end if;
  insert into public.document_favoris (document_id) values (p_document_id)
  on conflict (member_id, document_id)
  do update set actif = not public.document_favoris.actif, updated_at = now()
  returning actif into v_actif;
  return v_actif;
end;
$$;

-- -------------------------------------------------------------------------------------
-- RLS
-- -------------------------------------------------------------------------------------
alter table public.documents enable row level security;
alter table public.document_versions enable row level security;
alter table public.document_favoris enable row level security;

-- La corbeille n'est visible que des personnes qui ont l'accès complet à l'espace.
create policy documents_select on public.documents for select to authenticated
  using (private.is_active_member()
         and private.space_access(space_id) <> 'aucun'
         and (supprime_le is null or private.space_access(space_id) = 'total'));
create policy documents_insert on public.documents for insert to authenticated
  with check (private.is_active_member()
              and private.space_access(space_id) in ('limite', 'total')
              and created_by = (select auth.uid()) and not verrouille
              and epingle_le is null and supprime_le is null);
create policy documents_update on public.documents for update to authenticated
  using (private.is_active_member()
         and (private.space_access(space_id) = 'total'
              or (private.space_access(space_id) = 'limite' and created_by = (select auth.uid()))))
  with check (private.space_access(space_id) in ('limite', 'total'));

create policy document_versions_select on public.document_versions for select to authenticated
  using (exists (select 1 from public.documents d where d.id = document_id));

create policy document_favoris_select on public.document_favoris for select to authenticated
  using (member_id = (select auth.uid()));
create policy document_favoris_insert on public.document_favoris for insert to authenticated
  with check (member_id = (select auth.uid())
              and exists (select 1 from public.documents d where d.id = document_id));
create policy document_favoris_update on public.document_favoris for update to authenticated
  using (member_id = (select auth.uid())) with check (member_id = (select auth.uid()));

revoke all on public.documents, public.document_versions, public.document_favoris
  from anon, authenticated, service_role;
grant select on public.documents, public.document_versions, public.document_favoris
  to authenticated, service_role;
grant insert (id, space_id, type, titre, description, company_id, product_id, montant_gnf,
              date_document, reference, tags, texte, fichier_chemin, fichier_nom, fichier_type,
              fichier_taille, fichier_hash, origine)
  on public.documents to authenticated;
grant update (titre, description, type, company_id, product_id, montant_gnf, date_document,
              reference, tags, texte, fichier_chemin, fichier_nom, fichier_type, fichier_taille,
              fichier_hash, archived_at, epingle_le, supprime_le)
  on public.documents to authenticated;
-- Tâches système listées (ex. facture générée et verrouillée par le serveur).
grant insert, update on public.documents to service_role;
grant insert (document_id) , update (actif, updated_at) on public.document_favoris to authenticated;

revoke all on function private.documents_avant_maj() from public;
revoke all on function public.basculer_favori(uuid) from public, anon;
grant execute on function public.basculer_favori(uuid) to authenticated;

-- -------------------------------------------------------------------------------------
-- Fichiers privés : stockage « archives »
-- -------------------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('archives', 'archives', false, 52428800,
        array['application/pdf', 'image/png', 'image/jpeg', 'image/webp', 'text/plain', 'text/csv',
              'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
              'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
              'application/vnd.openxmlformats-officedocument.presentationml.presentation'])
on conflict (id) do nothing;

-- Déposer : uniquement dans un espace où l'on peut écrire ; lire : uniquement le fichier
-- d'un document que l'on voit. Jamais de modification ni de suppression (nouvelle version =
-- nouveau fichier ; l'ancien reste dans l'historique).
create policy archives_depot on storage.objects for insert to authenticated
  with check (bucket_id = 'archives'
              and private.space_access(split_part(name, '/', 1)) in ('limite', 'total'));
create policy archives_lecture on storage.objects for select to authenticated
  using (bucket_id = 'archives'
         and (exists (select 1 from public.documents d where d.fichier_chemin = name)
              or exists (select 1 from public.document_versions v
                          where v.donnees ->> 'fichier_chemin' = name)));
