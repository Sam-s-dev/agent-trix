-- =====================================================================================
-- Documents › Résumés : les résumés des documents, produits par TRIX à partir du texte du
-- document (jamais d'autre source) puis RELUS par un membre.
--   * document_resumes : résumé, points clés, dates, montants, actions ; statut brouillon (à
--     relire) ou validé ; lié à l'EMPREINTE du fichier résumé (document modifié = résumé
--     périmé) ; éléments écartés (montant ou date introuvable dans le document) gardés pour
--     transparence ; contenu signalé suspect par le détecteur de manipulation ;
--   * on voit un résumé seulement si l'on voit son document (RLS du document) et le
--     sous-espace Résumés ; jamais de suppression : archivage ; tout est journalisé.
-- =====================================================================================

create table public.document_resumes (
  id             uuid primary key default gen_random_uuid(),
  document_id    uuid not null references public.documents (id) on delete restrict,
  fichier_hash   text check (fichier_hash ~ '^[0-9a-f]{64}$'),
  resume         text not null check (char_length(trim(resume)) between 1 and 8000),
  points_cles    jsonb not null default '[]'::jsonb check (jsonb_typeof(points_cles) = 'array'),
  dates          jsonb not null default '[]'::jsonb check (jsonb_typeof(dates) = 'array'),
  montants       jsonb not null default '[]'::jsonb check (jsonb_typeof(montants) = 'array'),
  actions        jsonb not null default '[]'::jsonb check (jsonb_typeof(actions) = 'array'),
  ecartes        jsonb not null default '[]'::jsonb check (jsonb_typeof(ecartes) = 'array'),
  origine        text not null default 'trix' check (origine in ('trix', 'membre')),
  modele         text check (char_length(modele) <= 80),
  texte_tronque  boolean not null default false,
  suspect        boolean not null default false,
  statut         text not null default 'brouillon' check (statut in ('brouillon', 'valide')),
  valide_par     uuid references public.members (id) on delete restrict,
  valide_le      timestamptz,
  created_by     uuid not null default auth.uid() references public.members (id) on delete restrict,
  created_at     timestamptz not null default now(),
  updated_by     uuid references public.members (id) on delete restrict,
  updated_at     timestamptz not null default now(),
  archived_at    timestamptz,
  check ((statut = 'valide') = (valide_le is not null)),
  check (pg_column_size(points_cles) + pg_column_size(dates) + pg_column_size(montants)
         + pg_column_size(actions) + pg_column_size(ecartes) <= 64000)
);
create index document_resumes_document_idx on public.document_resumes (document_id, created_at desc);
create index document_resumes_auteur_idx on public.document_resumes (created_by, created_at desc);
create index document_resumes_valide_par_idx on public.document_resumes (valide_par);
create index document_resumes_updated_by_idx on public.document_resumes (updated_by);

-- Garde : document, empreinte, origine et auteur ne changent pas ; la validation est datée et
-- signée par la base ; toute correction du contenu remet le résumé « à relire » sauf si elle
-- est faite en le validant.
create function private.document_resumes_avant_maj()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_contenu boolean := new.resume <> old.resume or new.points_cles <> old.points_cles
    or new.dates <> old.dates or new.montants <> old.montants or new.actions <> old.actions;
begin
  if new.document_id <> old.document_id or new.fichier_hash is distinct from old.fichier_hash
     or new.created_by <> old.created_by or new.created_at <> old.created_at
     or new.modele is distinct from old.modele or new.ecartes <> old.ecartes
     or new.texte_tronque <> old.texte_tronque or new.suspect <> old.suspect then
    raise exception 'Ces informations d''un résumé ne changent pas.' using errcode = '42501';
  end if;
  if v_contenu then
    new.origine := 'membre';
  else
    new.origine := old.origine;
  end if;
  if new.statut = 'valide' and old.statut <> 'valide' then
    new.valide_par := (select auth.uid());
    new.valide_le := now();
  elsif new.statut = 'valide' and v_contenu then
    -- Contenu corrigé après validation : à relire de nouveau.
    new.statut := 'brouillon';
    new.valide_par := null;
    new.valide_le := null;
  elsif new.statut = 'brouillon' then
    new.valide_par := null;
    new.valide_le := null;
  else
    new.valide_par := old.valide_par;
    new.valide_le := old.valide_le;
  end if;
  new.updated_by := (select auth.uid());
  new.updated_at := now();
  return new;
end;
$$;
create trigger document_resumes_avant_maj before update on public.document_resumes
  for each row execute function private.document_resumes_avant_maj();
create trigger audit_document_resumes after insert or update or delete on public.document_resumes
  for each row execute function private.audit_ligne();

alter table public.document_resumes enable row level security;
create policy document_resumes_select on public.document_resumes for select to authenticated
  using (private.is_active_member()
         and private.sub_space_access('doc_resumes') <> 'aucun'
         and exists (select 1 from public.documents d where d.id = document_id));
create policy document_resumes_insert on public.document_resumes for insert to authenticated
  with check (private.is_active_member()
              and private.sub_space_access('doc_resumes') in ('limite', 'total')
              and created_by = (select auth.uid()) and statut = 'brouillon' and archived_at is null
              and exists (select 1 from public.documents d
                           where d.id = document_id and d.supprime_le is null));
create policy document_resumes_update on public.document_resumes for update to authenticated
  using (private.is_active_member()
         and (private.sub_space_access('doc_resumes') = 'total'
              or (private.sub_space_access('doc_resumes') = 'limite' and created_by = (select auth.uid())))
         and exists (select 1 from public.documents d where d.id = document_id))
  with check (private.sub_space_access('doc_resumes') in ('limite', 'total'));

revoke all on public.document_resumes from anon, authenticated, service_role;
grant select on public.document_resumes to authenticated, service_role;
grant insert (document_id, fichier_hash, resume, points_cles, dates, montants, actions, ecartes,
              origine, modele, texte_tronque, suspect)
  on public.document_resumes to authenticated;
grant update (resume, points_cles, dates, montants, actions, statut, archived_at)
  on public.document_resumes to authenticated;
revoke all on function private.document_resumes_avant_maj() from public;

-- -------------------------------------------------------------------------------------
-- Écran : liste filtrée, compteurs, état de chaque résumé (périmé si le fichier a changé)
-- -------------------------------------------------------------------------------------
create function public.resumes_documents(
  p_filtre    text default 'tous',
  p_recherche text default null,
  p_document  uuid default null,
  p_limite    integer default 50,
  p_decalage  integer default 0)
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_motif text;
begin
  if not private.is_active_member() or private.sub_space_access('doc_resumes') = 'aucun' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if p_filtre not in ('tous', 'a_relire', 'valides', 'perimes', 'archives')
     or p_limite not between 1 and 200 or p_decalage < 0 then
    raise exception 'Paramètre invalide.' using errcode = '22023';
  end if;
  v_motif := nullif(trim(left(coalesce(p_recherche, ''), 80)), '');
  if v_motif is not null then
    v_motif := '%' || replace(replace(replace(v_motif, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  end if;

  return (
    with r as (
      select r.*, d.titre, d.dossier, d.space_id, d.fichier_nom, d.fichier_type,
             (d.fichier_hash is distinct from r.fichier_hash) as perime,
             d.supprime_le is not null as document_supprime
        from public.document_resumes r
        join public.documents d on d.id = r.document_id
       where p_document is null or r.document_id = p_document
    ),
    f as (
      select * from r
       where (case p_filtre
                when 'archives' then archived_at is not null
                when 'a_relire' then archived_at is null and statut = 'brouillon'
                when 'valides' then archived_at is null and statut = 'valide' and not perime
                when 'perimes' then archived_at is null and perime
                else archived_at is null end)
         and (v_motif is null or titre ilike v_motif or resume ilike v_motif or dossier ilike v_motif)
    )
    select jsonb_build_object(
      'compteurs', (select jsonb_build_object(
          'tous', count(*) filter (where archived_at is null),
          'a_relire', count(*) filter (where archived_at is null and statut = 'brouillon'),
          'valides', count(*) filter (where archived_at is null and statut = 'valide' and not perime),
          'perimes', count(*) filter (where archived_at is null and perime),
          'archives', count(*) filter (where archived_at is not null))
          from r),
      'peut_creer', private.sub_space_access('doc_resumes') in ('limite', 'total'),
      'peut_tout_gerer', private.sub_space_access('doc_resumes') = 'total',
      'total', (select count(*) from f),
      'elements', coalesce((
          select jsonb_agg(jsonb_build_object(
                   'id', x.id, 'document_id', x.document_id, 'titre', x.titre, 'dossier', x.dossier,
                   'espace', x.space_id, 'fichier_nom', x.fichier_nom, 'fichier_type', x.fichier_type,
                   'resume', x.resume, 'points_cles', x.points_cles, 'dates', x.dates,
                   'montants', x.montants, 'actions', x.actions, 'ecartes', x.ecartes,
                   'origine', x.origine, 'modele', x.modele, 'texte_tronque', x.texte_tronque,
                   'suspect', x.suspect, 'statut', x.statut, 'perime', x.perime,
                   'document_supprime', x.document_supprime,
                   'valide_par', private.nom_membre(x.valide_par), 'valide_le', x.valide_le,
                   'cree_par', private.nom_membre(x.created_by), 'cree_par_id', x.created_by,
                   'cree_le', x.created_at, 'modifie_le', x.updated_at, 'archive', x.archived_at is not null)
                 order by x.created_at desc)
            from (select * from f order by created_at desc limit p_limite offset p_decalage) x),
          '[]'::jsonb)
    )
  );
end;
$$;
revoke all on function public.resumes_documents(text, text, uuid, integer, integer) from public, anon;
grant execute on function public.resumes_documents(text, text, uuid, integer, integer) to authenticated;
