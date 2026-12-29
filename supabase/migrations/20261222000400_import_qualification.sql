-- =====================================================================================
-- Prospection › Import et qualification
--   * imports_prospects : la trace de chaque import (fichier, nombre de lignes importées,
--     doublons, erreurs, consentement déclaré) ; un import peut être annulé : ses prospects
--     encore « à qualifier » sont ARCHIVÉS (jamais supprimés) ;
--   * contacts : qualification BANT (Budget, Décideur, Besoin, Délai : oui / non / inconnu),
--     produit visé, résultat (qualifié, à recontacter avec date, non qualifié avec motif) ;
--   * importer_prospects(...) : vérifie chaque ligne (nom, e-mail, téléphone normalisé en
--     +224, doublons dans le fichier et dans le CRM), en simulation ou pour de vrai ;
--   * qualification_prospects(...) : la file des prospects à qualifier, les statistiques ;
--   * qualifier_prospect(...) : enregistre la grille, écrit une activité, crée l'opportunité
--     si on le demande ;
--   * tout s'exécute AVEC LES DROITS DU MEMBRE (security invoker) : la RLS décide (un
--     commercial importe et qualifie ses propres prospects).
-- =====================================================================================

-- -------------------------------------------------------------------------------------
-- Imports
-- -------------------------------------------------------------------------------------
create table public.imports_prospects (
  id             uuid primary key default gen_random_uuid(),
  fichier        text not null check (char_length(trim(fichier)) between 1 and 200),
  origine        text not null check (origine in ('fichier', 'collage')),
  lignes_total   integer not null default 0 check (lignes_total between 0 and 2000),
  importes       integer not null default 0 check (importes >= 0),
  doublons       integer not null default 0 check (doublons >= 0),
  erreurs        integer not null default 0 check (erreurs >= 0),
  consentement   public.consent_status not null default 'inconnu',
  consent_source text check (char_length(consent_source) <= 200),
  created_by     uuid not null default auth.uid() references public.members (id) on delete restrict,
  created_at     timestamptz not null default now(),
  annule_at      timestamptz,
  annule_by      uuid references public.members (id) on delete restrict,
  check (consentement <> 'oui' or consent_source is not null)
);
create index imports_prospects_auteur_idx on public.imports_prospects (created_by, created_at desc);

alter table public.imports_prospects enable row level security;
create policy imports_select on public.imports_prospects for select to authenticated
  using (private.sub_space_access('pro_import') <> 'aucun'
         and (private.crm_lecture_tout() or created_by = (select auth.uid())));
create policy imports_insert on public.imports_prospects for insert to authenticated
  with check (created_by = (select auth.uid())
              and private.sub_space_access('pro_import') in ('limite', 'total')
              and annule_at is null);
create policy imports_update on public.imports_prospects for update to authenticated
  using (private.sub_space_access('pro_import') in ('limite', 'total')
         and (private.sub_space_access('pro_import') = 'total' or created_by = (select auth.uid())))
  with check (private.sub_space_access('pro_import') in ('limite', 'total')
              and (private.sub_space_access('pro_import') = 'total' or created_by = (select auth.uid())));

revoke all on public.imports_prospects from anon, authenticated, service_role;
grant select, insert on public.imports_prospects to authenticated;
grant update (lignes_total, importes, doublons, erreurs, annule_at, annule_by)
  on public.imports_prospects to authenticated;
grant select on public.imports_prospects to service_role;

create trigger audit_imports_prospects after insert or update or delete on public.imports_prospects
  for each row execute function private.audit_ligne();

-- -------------------------------------------------------------------------------------
-- Qualification sur les contacts
-- -------------------------------------------------------------------------------------
alter table public.contacts
  add column import_id      uuid references public.imports_prospects (id) on delete restrict,
  -- NULL = pas encore qualifié.
  add column qualification  text check (qualification in ('qualifie', 'a_recontacter', 'non_qualifie')),
  add column bant_budget    text check (bant_budget in ('oui', 'non', 'inconnu')),
  add column bant_decideur  text check (bant_decideur in ('oui', 'non', 'inconnu')),
  add column bant_besoin    text check (bant_besoin in ('oui', 'non', 'inconnu')),
  add column bant_delai     text check (bant_delai in ('oui', 'non', 'inconnu')),
  add column produit_vise   text references public.products (id) on update cascade on delete restrict,
  add column recontacter_le date,
  add column motif_qualification text check (char_length(motif_qualification) <= 300),
  add column qualifie_le    timestamptz,
  add column qualifie_par   uuid references public.members (id) on delete restrict,
  add constraint contacts_recontact_date check (qualification is distinct from 'a_recontacter' or recontacter_le is not null),
  add constraint contacts_non_qualifie_motif check (qualification is distinct from 'non_qualifie' or motif_qualification is not null);
create index contacts_import_idx on public.contacts (import_id);
create index contacts_qualification_idx on public.contacts (qualification, recontacter_le);

-- Doublon : existe-t-il déjà un contact actif avec cet e-mail ou ce téléphone ? (oui / non
-- seulement : rien d'autre n'est révélé d'un contact qu'on ne voit pas.)
create function private.contact_existe(p_email text, p_phone text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists(select 1 from public.contacts c
                 where c.archived_at is null
                   and ((p_email is not null and c.email = p_email)
                        or (p_phone is not null and (c.phone = p_phone or c.whatsapp = p_phone))));
$$;
revoke all on function private.contact_existe(text, text) from public;
grant execute on function private.contact_existe(text, text) to authenticated;

-- Téléphone : espaces, points, tirets et parenthèses retirés ; 00 → + ; numéro guinéen à
-- 9 chiffres (6xx xx xx xx) → +224. NULL si vide ; la validité est vérifiée à part.
create function private.normaliser_telephone(p text)
returns text language sql immutable set search_path = ''
as $$
  select case
           when v is null or v = '' then null
           when v ~ '^00[0-9]+$' then '+' || substr(v, 3)
           when v ~ '^6[0-9]{8}$' then '+224' || v
           when v ~ '^224[0-9]{9}$' then '+' || v
           else v
         end
    from (select regexp_replace(trim(coalesce(p, '')), '[[:space:].()/-]', '', 'g') as v) x;
$$;
revoke all on function private.normaliser_telephone(text) from public;
grant execute on function private.normaliser_telephone(text) to authenticated;

-- -------------------------------------------------------------------------------------
-- Import
-- -------------------------------------------------------------------------------------
create function public.importer_prospects(
  p_fichier        text,
  p_origine        text,
  p_lignes         jsonb,
  p_consentement   text default 'inconnu',
  p_consent_source text default null,
  p_simulation     boolean default true)
returns jsonb
language plpgsql volatile security invoker set search_path = ''
as $$
declare
  v_import    uuid;
  v_ligne     jsonb;
  v_num       integer := 0;
  v_nom       text;
  v_email     text;
  v_tel       text;
  v_wa        text;
  v_ent       text;
  v_ville     text;
  v_ent_id    uuid;
  v_vus_mail  text[] := '{}'::text[];
  v_vus_tel   text[] := '{}'::text[];
  v_rapport   jsonb := '[]'::jsonb;
  v_ok        integer := 0;
  v_doublons  integer := 0;
  v_erreurs   integer := 0;
  v_statut    text;
  v_message   text;
  v_ents      jsonb := '{}'::jsonb;  -- entreprises créées pendant cet import
begin
  if not private.is_active_member() or private.sub_space_access('pro_import') not in ('limite', 'total') then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if p_lignes is null or jsonb_typeof(p_lignes) <> 'array' or jsonb_array_length(p_lignes) = 0 then
    raise exception 'Aucune ligne à importer.' using errcode = '22023';
  end if;
  if jsonb_array_length(p_lignes) > 2000 then
    raise exception 'Au plus 2 000 lignes par import.' using errcode = '22023';
  end if;
  if p_origine not in ('fichier', 'collage') or p_consentement not in ('inconnu', 'oui', 'non') then
    raise exception 'Paramètre invalide.' using errcode = '22023';
  end if;
  if p_consentement = 'oui' and nullif(trim(coalesce(p_consent_source, '')), '') is null then
    raise exception 'Indiquez comment le consentement a été obtenu.' using errcode = '22023';
  end if;

  if not p_simulation then
    insert into public.imports_prospects (fichier, origine, consentement, consent_source)
    values (left(trim(p_fichier), 200), p_origine, p_consentement::public.consent_status,
            nullif(trim(coalesce(p_consent_source, '')), ''))
    returning id into v_import;
  end if;

  for v_ligne in select * from jsonb_array_elements(p_lignes) loop
    v_num := v_num + 1;
    v_statut := 'ok';
    v_message := null;
    v_nom := nullif(trim(left(coalesce(v_ligne ->> 'full_name', ''), 300)), '');
    v_email := nullif(lower(trim(coalesce(v_ligne ->> 'email', ''))), '');
    v_tel := private.normaliser_telephone(v_ligne ->> 'phone');
    v_wa := private.normaliser_telephone(v_ligne ->> 'whatsapp');
    v_ent := nullif(trim(left(coalesce(v_ligne ->> 'company', ''), 300)), '');
    v_ville := trim(left(coalesce(v_ligne ->> 'city', ''), 100));

    if v_nom is null then
      v_statut := 'erreur'; v_message := 'Nom manquant.';
    elsif char_length(v_nom) > 200 then
      v_statut := 'erreur'; v_message := 'Nom trop long (200 caractères au plus).';
    elsif v_email is not null and v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
      v_statut := 'erreur'; v_message := 'E-mail invalide.';
    elsif v_tel is not null and v_tel !~ '^\+?[0-9]{8,15}$' then
      v_statut := 'erreur'; v_message := 'Téléphone invalide.';
    elsif v_wa is not null and v_wa !~ '^\+?[0-9]{8,15}$' then
      v_statut := 'erreur'; v_message := 'Numéro WhatsApp invalide.';
    elsif v_email is null and v_tel is null and v_wa is null then
      v_statut := 'erreur'; v_message := 'Ni e-mail ni téléphone : impossible de recontacter.';
    elsif (v_email is not null and v_email = any (v_vus_mail))
       or (coalesce(v_tel, v_wa) is not null and coalesce(v_tel, v_wa) = any (v_vus_tel)) then
      v_statut := 'doublon'; v_message := 'En double dans le fichier.';
    elsif private.contact_existe(v_email, coalesce(v_tel, v_wa)) then
      v_statut := 'doublon'; v_message := 'Déjà dans le CRM (même e-mail ou téléphone).';
    end if;

    if v_email is not null then v_vus_mail := v_vus_mail || v_email; end if;
    if coalesce(v_tel, v_wa) is not null then v_vus_tel := v_vus_tel || coalesce(v_tel, v_wa); end if;

    if v_statut = 'ok' and not p_simulation then
      begin
        v_ent_id := null;
        if v_ent is not null then
          if v_ents ? lower(v_ent || '|' || v_ville) then
            v_ent_id := (v_ents ->> lower(v_ent || '|' || v_ville))::uuid;
          else
            select c.id into v_ent_id from public.companies c
             where c.archived_at is null and lower(trim(c.name)) = lower(v_ent)
               and lower(trim(c.city)) = lower(v_ville)
             limit 1;
            if v_ent_id is null then
              insert into public.companies (name, city, sector)
              values (left(v_ent, 200), v_ville, trim(left(coalesce(v_ligne ->> 'sector', ''), 100)))
              returning id into v_ent_id;
            end if;
          end if;
        end if;
        insert into public.contacts (full_name, company_id, job_title, email, phone, whatsapp, city,
                                     lifecycle_stage, source, consent, consent_source, consent_at,
                                     notes, import_id)
        values (v_nom, v_ent_id, trim(left(coalesce(v_ligne ->> 'job_title', ''), 100)), v_email, v_tel, v_wa,
                v_ville, 'prospect',
                left(coalesce(nullif(trim(v_ligne ->> 'source'), ''), 'Import ' || trim(p_fichier)), 100),
                p_consentement::public.consent_status,
                case when p_consentement = 'oui' then trim(p_consent_source) end,
                case when p_consentement = 'oui' then now() end,
                trim(left(coalesce(v_ligne ->> 'notes', ''), 5000)), v_import);
        -- Retenue seulement une fois la ligne réussie (sinon l'entreprise est annulée avec elle).
        if v_ent_id is not null then
          v_ents := v_ents || jsonb_build_object(lower(v_ent || '|' || v_ville), v_ent_id);
        end if;
      exception
        when unique_violation then
          v_statut := 'doublon'; v_message := 'Déjà dans le CRM.';
        when check_violation or string_data_right_truncation or not_null_violation then
          v_statut := 'erreur'; v_message := 'Ligne refusée par les règles du CRM.';
      end;
    end if;

    if v_statut = 'ok' then v_ok := v_ok + 1;
    elsif v_statut = 'doublon' then v_doublons := v_doublons + 1;
    else v_erreurs := v_erreurs + 1; end if;
    if v_statut <> 'ok' and jsonb_array_length(v_rapport) < 500 then
      v_rapport := v_rapport || jsonb_build_object('ligne', v_num, 'nom', coalesce(v_nom, ''),
                                                   'statut', v_statut, 'message', v_message);
    end if;
  end loop;

  if not p_simulation then
    update public.imports_prospects
       set lignes_total = v_num, importes = v_ok, doublons = v_doublons, erreurs = v_erreurs
     where id = v_import;
  end if;

  return jsonb_build_object('import_id', v_import, 'simulation', p_simulation, 'total', v_num,
                            'importes', v_ok, 'doublons', v_doublons, 'erreurs', v_erreurs,
                            'problemes', v_rapport);
end;
$$;
revoke all on function public.importer_prospects(text, text, jsonb, text, text, boolean) from public, anon;
grant execute on function public.importer_prospects(text, text, jsonb, text, text, boolean) to authenticated;

-- Annuler un import : ses prospects encore non qualifiés sont archivés (jamais supprimés).
create function public.annuler_import(p_id uuid)
returns jsonb
language plpgsql volatile security invoker set search_path = ''
as $$
declare
  v_nb integer;
begin
  if not private.is_active_member() or private.sub_space_access('pro_import') not in ('limite', 'total') then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  update public.imports_prospects set annule_at = now(), annule_by = auth.uid()
   where id = p_id and annule_at is null;
  if not found then
    raise exception 'Import introuvable ou déjà annulé.' using errcode = 'P0001';
  end if;
  with archives as (
    update public.contacts set archived_at = now()
     where import_id = p_id and archived_at is null and qualification is null
       and lifecycle_stage = 'prospect'
    returning 1)
  select count(*) into v_nb from archives;
  return jsonb_build_object('archives', v_nb);
end;
$$;
revoke all on function public.annuler_import(uuid) from public, anon;
grant execute on function public.annuler_import(uuid) to authenticated;

-- -------------------------------------------------------------------------------------
-- File de qualification
-- -------------------------------------------------------------------------------------
create function public.qualification_prospects(
  p_filtre   text default 'a_qualifier',
  p_import   uuid default null,
  p_recherche text default null,
  p_limite   integer default 50,
  p_decalage integer default 0)
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_motif text;
begin
  if not private.is_active_member() or private.sub_space_access('pro_import') = 'aucun' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if p_filtre not in ('a_qualifier', 'a_recontacter', 'qualifie', 'non_qualifie', 'tous')
     or p_limite not between 1 and 200 or p_decalage < 0 then
    raise exception 'Paramètre invalide.' using errcode = '22023';
  end if;
  v_motif := nullif(trim(left(coalesce(p_recherche, ''), 80)), '');
  if v_motif is not null then
    v_motif := '%' || replace(replace(replace(v_motif, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  end if;

  return (
    with prospects as (
      select c.*, e.name as entreprise
        from public.contacts c
        left join public.companies e on e.id = c.company_id
       where c.archived_at is null
         and (c.lifecycle_stage = 'prospect' or c.qualification is not null)
         and (p_import is null or c.import_id = p_import)
    ),
    filtres as (
      select p.* from prospects p
       where (p_filtre = 'tous'
              or (p_filtre = 'a_qualifier' and p.qualification is null)
              or p.qualification = p_filtre)
         and (v_motif is null or p.full_name ilike v_motif or p.entreprise ilike v_motif
              or p.email ilike v_motif or p.phone ilike v_motif or p.job_title ilike v_motif)
    )
    select jsonb_build_object(
      'compteurs', (select jsonb_build_object(
                      'a_qualifier', count(*) filter (where p.qualification is null),
                      'a_recontacter', count(*) filter (where p.qualification = 'a_recontacter'),
                      'a_recontacter_echus', count(*) filter (where p.qualification = 'a_recontacter'
                                                               and p.recontacter_le <= current_date),
                      'qualifie', count(*) filter (where p.qualification = 'qualifie'),
                      'non_qualifie', count(*) filter (where p.qualification = 'non_qualifie'),
                      'qualifies_30j', count(*) filter (where p.qualification = 'qualifie'
                                                         and p.qualifie_le >= now() - interval '30 days'))
                      from prospects p),
      'total', (select count(*) from filtres),
      'elements', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'id', f.id, 'nom', f.full_name, 'poste', f.job_title, 'entreprise', f.entreprise,
                 'entreprise_id', f.company_id, 'email', f.email, 'telephone', f.phone, 'whatsapp', f.whatsapp,
                 'ville', f.city, 'source', f.source, 'consentement', f.consent, 'notes', left(f.notes, 1000),
                 'qualification', f.qualification, 'budget', f.bant_budget, 'decideur', f.bant_decideur,
                 'besoin', f.bant_besoin, 'delai', f.bant_delai, 'produit_vise', f.produit_vise,
                 'recontacter_le', f.recontacter_le, 'motif', f.motif_qualification,
                 'qualifie_le', f.qualifie_le, 'import_id', f.import_id, 'cree_le', f.created_at,
                 'responsable', private.nom_membre(f.owner_id))
               order by case when f.qualification = 'a_recontacter' then f.recontacter_le end nulls last,
                        f.created_at desc)
          from (select * from filtres
                 order by case when qualification = 'a_recontacter' then recontacter_le end nulls last,
                          created_at desc
                 limit p_limite offset p_decalage) f), '[]'::jsonb),
      'imports', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'id', i.id, 'fichier', i.fichier, 'origine', i.origine, 'le', i.created_at,
                 'par', private.nom_membre(i.created_by), 'lignes_total', i.lignes_total,
                 'importes', i.importes, 'doublons', i.doublons, 'erreurs', i.erreurs,
                 'annule_le', i.annule_at,
                 'qualifies', (select count(*) from public.contacts c
                                where c.import_id = i.id and c.qualification is not null))
               order by i.created_at desc)
          from (select * from public.imports_prospects order by created_at desc limit 20) i), '[]'::jsonb)
    )
  );
end;
$$;
revoke all on function public.qualification_prospects(text, uuid, text, integer, integer) from public, anon;
grant execute on function public.qualification_prospects(text, uuid, text, integer, integer) to authenticated;

-- -------------------------------------------------------------------------------------
-- Qualifier un prospect
-- -------------------------------------------------------------------------------------
create function public.qualifier_prospect(
  p_contact        uuid,
  p_resultat       text,
  p_budget         text,
  p_decideur       text,
  p_besoin         text,
  p_delai          text,
  p_produit        text default null,
  p_recontacter_le date default null,
  p_motif          text default null,
  p_creer_opportunite boolean default false,
  p_montant        bigint default 0)
returns jsonb
language plpgsql volatile security invoker set search_path = ''
as $$
declare
  v_c     public.contacts;
  v_deal  uuid;
  v_lib   text;
  v_resume text;
begin
  if not private.is_active_member() or private.sub_space_access('pro_import') not in ('limite', 'total') then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if p_resultat not in ('qualifie', 'a_recontacter', 'non_qualifie')
     or p_budget not in ('oui', 'non', 'inconnu') or p_decideur not in ('oui', 'non', 'inconnu')
     or p_besoin not in ('oui', 'non', 'inconnu') or p_delai not in ('oui', 'non', 'inconnu')
     or coalesce(p_montant, 0) not between 0 and 1000000000000 then
    raise exception 'Paramètre invalide.' using errcode = '22023';
  end if;
  if p_resultat = 'a_recontacter' and (p_recontacter_le is null or p_recontacter_le < current_date) then
    raise exception 'Indiquez une date de rappel à venir.' using errcode = 'P0001';
  end if;
  if p_resultat = 'non_qualifie' and nullif(trim(coalesce(p_motif, '')), '') is null then
    raise exception 'Indiquez pourquoi le prospect n''est pas qualifié.' using errcode = 'P0001';
  end if;
  if p_creer_opportunite and (p_resultat <> 'qualifie' or p_produit is null) then
    raise exception 'Une opportunité se crée pour un prospect qualifié, avec un produit visé.' using errcode = 'P0001';
  end if;

  select * into v_c from public.contacts where id = p_contact and archived_at is null;
  if not found then
    raise exception 'Prospect introuvable.' using errcode = 'P0001';
  end if;

  update public.contacts
     set qualification = p_resultat, bant_budget = p_budget, bant_decideur = p_decideur,
         bant_besoin = p_besoin, bant_delai = p_delai, produit_vise = p_produit,
         recontacter_le = case when p_resultat = 'a_recontacter' then p_recontacter_le end,
         motif_qualification = nullif(trim(left(coalesce(p_motif, ''), 300)), ''),
         qualifie_le = now(), qualifie_par = auth.uid()
   where id = p_contact;
  if not found then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;

  v_lib := case p_resultat when 'qualifie' then 'Qualifié' when 'a_recontacter' then 'À recontacter'
                           else 'Non qualifié' end;
  v_resume := format('Budget : %s · Décideur : %s · Besoin : %s · Délai : %s', p_budget, p_decideur, p_besoin, p_delai)
              || coalesce(E'\n' || nullif(trim(coalesce(p_motif, '')), ''), '')
              || case when p_resultat = 'a_recontacter' then E'\nÀ rappeler le ' || to_char(p_recontacter_le, 'DD/MM/YYYY') else '' end;

  if p_creer_opportunite then
    insert into public.deals (title, company_id, contact_id, product_id, amount_gnf, owner_id)
    values (left(coalesce((select e.name from public.companies e where e.id = v_c.company_id), v_c.full_name)
                 || ' – ' || (select p.name from public.products p where p.id = p_produit), 200),
            v_c.company_id, v_c.id, p_produit, coalesce(p_montant, 0), v_c.owner_id)
    returning id into v_deal;
  end if;

  insert into public.activities (type, subject, body, contact_id, company_id, deal_id)
  values ('note', 'Qualification : ' || v_lib, v_resume, v_c.id, v_c.company_id, v_deal);

  return jsonb_build_object('qualification', p_resultat, 'opportunite_id', v_deal);
end;
$$;
revoke all on function public.qualifier_prospect(uuid, text, text, text, text, text, text, date, text, boolean, bigint) from public, anon;
grant execute on function public.qualifier_prospect(uuid, text, text, text, text, text, text, date, text, boolean, bigint) to authenticated;
