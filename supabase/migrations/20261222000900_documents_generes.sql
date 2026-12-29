-- =====================================================================================
-- Documents › Documents générés par TRIX : courriers et rapports RÉDIGÉS par TRIX à partir
-- de la demande du membre et des vraies données du CRM (entreprise, opportunité, catalogue),
-- puis RELUS et corrigés par le membre avant d'être enregistrés.
--   * documents_generes : brouillon (titre, texte en Markdown simple), données transmises à
--     TRIX (« sources », pour la transparence), nombres introuvables dans ces données
--     (« ecartes », signalés), contenu suspect (détecteur de manipulation) ;
--   * enregistrer : le serveur produit un Word et un PDF à l'en-tête TRILLIONX ; la base les
--     range dans la bibliothèque, VERROUILLÉS, avec l'origine « trix » ; le brouillon ne se
--     modifie plus ;
--   * on ne voit un brouillon que si l'on voit son entreprise et son opportunité (RLS du
--     CRM) ; un membre « limité » ne voit que ses brouillons et les documents enregistrés ;
--   * jamais de suppression : archivage ; tout est journalisé.
-- =====================================================================================

create table public.documents_generes (
  id               uuid primary key default gen_random_uuid(),
  type             text not null check (type in ('proposition', 'compte_rendu', 'lettre', 'rapport', 'note')),
  titre            text not null check (char_length(trim(titre)) between 1 and 200),
  consigne         text not null check (char_length(trim(consigne)) between 1 and 2000),
  company_id       uuid references public.companies (id) on delete restrict,
  deal_id          uuid references public.deals (id) on delete restrict,
  corps            text not null check (char_length(trim(corps)) between 1 and 30000),
  sources          jsonb not null default '[]'::jsonb check (jsonb_typeof(sources) = 'array'),
  ecartes          jsonb not null default '[]'::jsonb check (jsonb_typeof(ecartes) = 'array'),
  origine          text not null default 'trix' check (origine in ('trix', 'membre')),
  modele           text check (char_length(modele) <= 80),
  suspect          boolean not null default false,
  statut           text not null default 'brouillon' check (statut in ('brouillon', 'enregistre')),
  document_pdf_id  uuid unique references public.documents (id) on delete restrict,
  document_word_id uuid unique references public.documents (id) on delete restrict,
  enregistre_par   uuid references public.members (id) on delete restrict,
  enregistre_le    timestamptz,
  created_by       uuid not null default auth.uid() references public.members (id) on delete restrict,
  created_at       timestamptz not null default now(),
  updated_by       uuid references public.members (id) on delete restrict,
  updated_at       timestamptz not null default now(),
  archived_at      timestamptz,
  check ((statut = 'enregistre') = (enregistre_le is not null)),
  check ((statut = 'enregistre') = (document_pdf_id is not null and document_word_id is not null)),
  check (pg_column_size(sources) + pg_column_size(ecartes) <= 64000)
);
create index documents_generes_auteur_idx on public.documents_generes (created_by, created_at desc);
create index documents_generes_company_idx on public.documents_generes (company_id);
create index documents_generes_deal_idx on public.documents_generes (deal_id);
create index documents_generes_enregistre_par_idx on public.documents_generes (enregistre_par);
create index documents_generes_updated_by_idx on public.documents_generes (updated_by);

-- Garde : la provenance (demande, données transmises, vérification, modèle) ne change pas ;
-- corriger le texte le marque « corrigé par un membre » ; un document enregistré est figé.
create function private.documents_generes_avant_maj()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_contenu boolean := new.titre <> old.titre or new.corps <> old.corps;
begin
  if new.type <> old.type or new.consigne <> old.consigne
     or new.company_id is distinct from old.company_id or new.deal_id is distinct from old.deal_id
     or new.sources <> old.sources or new.ecartes <> old.ecartes
     or new.modele is distinct from old.modele or new.suspect <> old.suspect
     or new.created_by <> old.created_by or new.created_at <> old.created_at then
    raise exception 'Ces informations d''un document généré ne changent pas.' using errcode = '42501';
  end if;
  if old.statut = 'enregistre' and (v_contenu or new.statut <> 'enregistre'
       or new.document_pdf_id is distinct from old.document_pdf_id
       or new.document_word_id is distinct from old.document_word_id) then
    raise exception 'Ce document est enregistré dans la bibliothèque : il ne se modifie plus.'
      using errcode = 'P0001';
  end if;
  new.origine := case when v_contenu then 'membre' else old.origine end;
  new.updated_by := (select auth.uid());
  new.updated_at := now();
  return new;
end;
$$;
create trigger documents_generes_avant_maj before update on public.documents_generes
  for each row execute function private.documents_generes_avant_maj();
create trigger audit_documents_generes after insert or update or delete on public.documents_generes
  for each row execute function private.audit_ligne();

alter table public.documents_generes enable row level security;
create policy documents_generes_select on public.documents_generes for select to authenticated
  using (private.is_active_member()
         and private.sub_space_access('doc_generes') <> 'aucun'
         and (private.sub_space_access('doc_generes') = 'total'
              or created_by = (select auth.uid()) or statut = 'enregistre')
         and (company_id is null or exists (select 1 from public.companies c where c.id = company_id))
         and (deal_id is null or exists (select 1 from public.deals d where d.id = deal_id)));
create policy documents_generes_insert on public.documents_generes for insert to authenticated
  with check (private.is_active_member()
              and private.sub_space_access('doc_generes') in ('limite', 'total')
              and created_by = (select auth.uid()) and statut = 'brouillon' and origine = 'trix'
              and archived_at is null
              and (company_id is null or exists (select 1 from public.companies c where c.id = company_id))
              and (deal_id is null or exists (select 1 from public.deals d where d.id = deal_id)));
create policy documents_generes_update on public.documents_generes for update to authenticated
  using (private.is_active_member()
         and (private.sub_space_access('doc_generes') = 'total'
              or (private.sub_space_access('doc_generes') = 'limite' and created_by = (select auth.uid()))))
  with check (private.sub_space_access('doc_generes') in ('limite', 'total'));

revoke all on public.documents_generes from anon, authenticated, service_role;
grant select on public.documents_generes to authenticated, service_role;
grant insert (type, titre, consigne, company_id, deal_id, corps, sources, ecartes, modele, suspect)
  on public.documents_generes to authenticated;
-- Statut et documents liés : uniquement par la fonction « enregistrer_document_genere ».
grant update (titre, corps, archived_at) on public.documents_generes to authenticated;
revoke all on function private.documents_generes_avant_maj() from public;

-- -------------------------------------------------------------------------------------
-- Enregistrer : les deux fichiers (déposés par le serveur dans le stockage privé, avec les
-- droits du membre) deviennent des documents VERROUILLÉS de la bibliothèque.
-- p_pdf / p_word : {"id", "chemin", "nom", "taille", "hash", "texte"}.
-- -------------------------------------------------------------------------------------
create function public.enregistrer_document_genere(
  p_id uuid, p_dossier text, p_pdf jsonb, p_word jsonb)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_moi     uuid := (select auth.uid());
  g         public.documents_generes;
  v_dossier text := trim(coalesce(p_dossier, ''));
  v_fichier jsonb;
  v_genre   text;
  v_type    text;
begin
  if not private.is_active_member()
     or private.sub_space_access('doc_generes') not in ('limite', 'total')
     or private.space_access('documents') not in ('limite', 'total') then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  select * into g from public.documents_generes where id = p_id for update;
  if not found
     or (private.sub_space_access('doc_generes') <> 'total' and g.created_by <> v_moi)
     or (g.company_id is not null
         and not exists (select 1 from public.companies c where c.id = g.company_id))
     or (g.deal_id is not null and not exists (select 1 from public.deals d where d.id = g.deal_id)) then
    raise exception 'Document généré introuvable.' using errcode = 'P0002';
  end if;
  if g.statut <> 'brouillon' or g.archived_at is not null then
    raise exception 'Seul un brouillon actif s''enregistre.' using errcode = 'P0001';
  end if;
  if char_length(v_dossier) > 80 or v_dossier ~ '[/<>]' or position(chr(92) in v_dossier) > 0 then
    raise exception 'Nom de dossier invalide.' using errcode = '22023';
  end if;

  v_type := case g.type when 'proposition' then 'proposition' when 'compte_rendu' then 'compte_rendu'
                        when 'rapport' then 'rapport' else 'autre' end;
  foreach v_genre in array array['pdf', 'word'] loop
    v_fichier := case v_genre when 'pdf' then p_pdf else p_word end;
    if v_fichier is null or jsonb_typeof(v_fichier) <> 'object'
       or coalesce(v_fichier ->> 'id', '') !~ '^[0-9a-f-]{36}$'
       or coalesce(v_fichier ->> 'hash', '') !~ '^[0-9a-f]{64}$'
       or coalesce(v_fichier ->> 'nom', '') !~ ('^[A-Za-z0-9_-]{1,110}[.]'
                                                 || case v_genre when 'pdf' then 'pdf' else 'docx' end || '$')
       or (v_fichier ->> 'chemin') is distinct from
          ('documents/' || (v_fichier ->> 'id') || '/' || (v_fichier ->> 'nom'))
       or coalesce(v_fichier ->> 'taille', '') !~ '^[0-9]{1,9}$' then
      raise exception 'Fichier invalide.' using errcode = '22023';
    end if;
    -- Le fichier existe vraiment dans le stockage privé, avec la taille annoncée.
    if not exists (select 1 from storage.objects o
                    where o.bucket_id = 'archives' and o.name = v_fichier ->> 'chemin'
                      and (o.metadata ->> 'size')::bigint = (v_fichier ->> 'taille')::bigint) then
      raise exception 'Le fichier du document est introuvable.' using errcode = 'P0001';
    end if;
    insert into public.documents (id, space_id, type, titre, description, company_id, product_id,
                                  montant_gnf, texte, fichier_chemin, fichier_nom, fichier_type,
                                  fichier_taille, fichier_hash, origine, verrouille, dossier,
                                  tags, created_by)
    values ((v_fichier ->> 'id')::uuid, 'documents', v_type, g.titre,
            left('Rédigé par TRIX, relu et enregistré par ' || coalesce(private.nom_membre(v_moi), 'un membre')
                 || '.', 2000),
            g.company_id, (select d.product_id from public.deals d where d.id = g.deal_id), null,
            left(coalesce(v_fichier ->> 'texte', ''), 200000), v_fichier ->> 'chemin',
            v_fichier ->> 'nom',
            case v_genre when 'pdf' then 'application/pdf'
                 else 'application/vnd.openxmlformats-officedocument.wordprocessingml.document' end,
            (v_fichier ->> 'taille')::bigint, v_fichier ->> 'hash', 'trix', true, v_dossier,
            array['généré par TRIX'], v_moi);
  end loop;

  update public.documents_generes
     set statut = 'enregistre', document_pdf_id = (p_pdf ->> 'id')::uuid,
         document_word_id = (p_word ->> 'id')::uuid, enregistre_par = v_moi, enregistre_le = now()
   where id = p_id;
  return jsonb_build_object('pdf', p_pdf ->> 'id', 'word', p_word ->> 'id');
end;
$$;
revoke all on function public.enregistrer_document_genere(uuid, text, jsonb, jsonb) from public, anon;
grant execute on function public.enregistrer_document_genere(uuid, text, jsonb, jsonb) to authenticated;

-- -------------------------------------------------------------------------------------
-- Écran : liste filtrée et compteurs
-- -------------------------------------------------------------------------------------
create function public.documents_generes_liste(
  p_filtre    text default 'tous',
  p_recherche text default null,
  p_limite    integer default 50,
  p_decalage  integer default 0,
  p_id        uuid default null)
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_motif text;
begin
  if not private.is_active_member() or private.sub_space_access('doc_generes') = 'aucun' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if p_filtre not in ('tous', 'brouillons', 'enregistres', 'archives')
     or p_limite not between 1 and 200 or p_decalage < 0 then
    raise exception 'Paramètre invalide.' using errcode = '22023';
  end if;
  v_motif := nullif(trim(left(coalesce(p_recherche, ''), 80)), '');
  if v_motif is not null then
    v_motif := '%' || replace(replace(replace(v_motif, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  end if;

  return (
    with g as (
      select g.*, c.name as entreprise, d.title as opportunite,
             dp.fichier_nom as pdf_nom, dw.fichier_nom as word_nom
        from public.documents_generes g
        left join public.companies c on c.id = g.company_id
        left join public.deals d on d.id = g.deal_id
        left join public.documents dp on dp.id = g.document_pdf_id
        left join public.documents dw on dw.id = g.document_word_id
    ),
    f as (
      select * from g
       where (p_id is null or id = p_id)
         and (case p_filtre
                when 'archives' then archived_at is not null
                when 'brouillons' then archived_at is null and statut = 'brouillon'
                when 'enregistres' then archived_at is null and statut = 'enregistre'
                else archived_at is null end)
         and (v_motif is null or titre ilike v_motif or corps ilike v_motif
              or coalesce(entreprise, '') ilike v_motif)
    )
    select jsonb_build_object(
      'compteurs', (select jsonb_build_object(
          'tous', count(*) filter (where archived_at is null),
          'brouillons', count(*) filter (where archived_at is null and statut = 'brouillon'),
          'enregistres', count(*) filter (where archived_at is null and statut = 'enregistre'),
          'archives', count(*) filter (where archived_at is not null))
          from g),
      'peut_creer', private.sub_space_access('doc_generes') in ('limite', 'total'),
      'peut_enregistrer', private.sub_space_access('doc_generes') in ('limite', 'total')
                          and private.space_access('documents') in ('limite', 'total'),
      'peut_tout_gerer', private.sub_space_access('doc_generes') = 'total',
      'total', (select count(*) from f),
      'elements', coalesce((
          select jsonb_agg(jsonb_build_object(
                   'id', x.id, 'type', x.type, 'titre', x.titre, 'consigne', x.consigne,
                   'company_id', x.company_id, 'entreprise', x.entreprise,
                   'deal_id', x.deal_id, 'opportunite', x.opportunite,
                   'corps', x.corps, 'sources', x.sources, 'ecartes', x.ecartes,
                   'origine', x.origine, 'modele', x.modele, 'suspect', x.suspect,
                   'statut', x.statut, 'document_pdf_id', x.document_pdf_id,
                   'document_word_id', x.document_word_id, 'pdf_nom', x.pdf_nom, 'word_nom', x.word_nom,
                   'enregistre_par', private.nom_membre(x.enregistre_par), 'enregistre_le', x.enregistre_le,
                   'cree_par', private.nom_membre(x.created_by), 'cree_par_id', x.created_by,
                   'cree_le', x.created_at, 'modifie_le', x.updated_at, 'archive', x.archived_at is not null)
                 order by x.created_at desc)
            from (select * from f order by created_at desc limit p_limite offset p_decalage) x),
          '[]'::jsonb)
    )
  );
end;
$$;
revoke all on function public.documents_generes_liste(text, text, integer, integer, uuid) from public, anon;
grant execute on function public.documents_generes_liste(text, text, integer, integer, uuid) to authenticated;
