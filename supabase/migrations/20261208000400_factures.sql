-- =====================================================================================
-- Étape 4 · Factures proforma et définitives (modèle TRILLIONX figé)
--
--   * factures           : une facture proforma (devis) ou définitive ; seules les
--                          informations du client changent, les LIGNES ET LES PRIX SONT
--                          CALCULÉS PAR LA BASE depuis le catalogue (jamais saisis, jamais
--                          inventés par TRIX) ; pas de TVA (exonéré) ;
--   * facture_paiements  : paiements reçus (espèces, Mobile Money, virement, chèque) ; jamais
--                          plus que le reste à payer ; une erreur s'annule, ne s'efface pas ;
--   * facture_compteurs  : numérotation TX-AAAA-CODE-NNNN (proforma : TX-AAAA-CODE-PF-NNNN),
--                          attribuée seulement à l'approbation.
--
-- Cycle : brouillon → à approuver (empreinte du contenu) → émise (numéro, cachet et
-- signature du gérant, PDF verrouillé dans l'archive de facturation).
-- Approbation à quatre yeux : ni l'auteur ni la personne qui a soumis ne peuvent approuver,
-- et l'approbation porte sur l'empreinte exacte que l'approbateur a relue. Toute modification
-- après soumission remet la facture en brouillon. Une facture émise ne change plus.
-- =====================================================================================

-- Textes de facturation de chaque produit (données : modifiables sans code).
alter table public.products
  add column facture_designation  text check (char_length(facture_designation) <= 200),
  add column facture_prestations  text check (char_length(facture_prestations) <= 300),
  add column facture_objet        text check (char_length(facture_objet) <= 300),
  add column facture_libelle_client text not null default 'Nom de l''établissement'
    check (char_length(facture_libelle_client) between 1 and 60);

grant update (facture_designation, facture_prestations, facture_objet, facture_libelle_client)
  on public.products to authenticated;

create table public.facture_compteurs (
  annee   smallint not null check (annee between 2020 and 2100),
  code    text not null check (code ~ '^[A-Z]{2,5}$'),
  nature  text not null check (nature in ('proforma', 'definitive')),
  dernier integer not null default 0 check (dernier >= 0),
  primary key (annee, code, nature)
);

create table public.factures (
  id                 uuid primary key default gen_random_uuid(),
  nature             text not null check (nature in ('proforma', 'definitive')),
  statut             text not null default 'brouillon'
                       check (statut in ('brouillon', 'a_approuver', 'emise')),
  numero             text unique check (numero ~ '^TX-[0-9]{4}-[A-Z]{2,5}-(PF-)?[0-9]{4,}$'),
  product_id         text not null references public.products (id) on update cascade on delete restrict,
  offer_id           uuid not null references public.product_offers (id) on delete restrict,
  quantite           integer not null default 1 check (quantite between 1 and 1000),
  company_id         uuid references public.companies (id) on delete restrict,
  proforma_id        uuid references public.factures (id) on delete restrict,
  client_responsable text not null default '' check (char_length(client_responsable) <= 120),
  client_nom         text not null check (char_length(trim(client_nom)) between 1 and 160),
  client_adresse     text not null default '' check (char_length(client_adresse) <= 200),
  client_ville_pays  text not null default '' check (char_length(client_ville_pays) <= 120),
  client_telephone   text not null default '' check (client_telephone ~ '^(\+?[0-9 ]{8,20})?$'),
  client_email       text check (client_email = lower(client_email)
                       and client_email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  reference_projet   text not null default '' check (char_length(reference_projet) <= 120),
  objet              text not null default '' check (char_length(objet) <= 300),
  date_facture       date not null default current_date,
  -- Calculés par la base (jamais fournis par le client de l'API ni par TRIX).
  lignes             jsonb not null default '[]'::jsonb,
  montant_brut       bigint not null default 0 check (montant_brut between 0 and 100000000000),
  net_a_payer        bigint not null default 0 check (net_a_payer between 0 and 100000000000),
  content_hash       text check (content_hash ~ '^[0-9a-f]{64}$'),
  origine            text not null default 'membre' check (origine in ('membre', 'trix')),
  soumise_par        uuid references public.members (id) on delete restrict,
  soumise_le         timestamptz,
  approuvee_par      uuid references public.members (id) on delete restrict,
  approuvee_le       timestamptz,
  document_id        uuid unique references public.documents (id) on delete restrict,
  created_by         uuid not null default auth.uid() references public.members (id) on delete restrict,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  archived_at        timestamptz,
  constraint facture_emise_complete check (
    statut <> 'emise' or (numero is not null and approuvee_par is not null and content_hash is not null)),
  constraint facture_soumise_empreinte check (statut = 'brouillon' or content_hash is not null),
  constraint facture_quatre_yeux check (approuvee_par is null
    or (approuvee_par <> created_by and approuvee_par <> soumise_par))
);
create index factures_statut_idx on public.factures (statut, date_facture desc);
create index factures_product_idx on public.factures (product_id);
create index factures_offer_idx on public.factures (offer_id);
create index factures_company_idx on public.factures (company_id);
create index factures_proforma_idx on public.factures (proforma_id);
create index factures_created_by_idx on public.factures (created_by);
create index factures_soumise_par_idx on public.factures (soumise_par);
create index factures_approuvee_par_idx on public.factures (approuvee_par);

create table public.facture_paiements (
  id            uuid primary key default gen_random_uuid(),
  facture_id    uuid not null references public.factures (id) on delete restrict,
  montant_gnf   bigint not null check (montant_gnf between 1 and 100000000000),
  mode          text not null check (mode in ('especes', 'mobile_money', 'virement', 'cheque')),
  date_paiement date not null default current_date,
  detail        text not null default '' check (char_length(detail) <= 300),
  annule_le     timestamptz,
  annule_par    uuid references public.members (id) on delete restrict,
  annule_motif  text check (char_length(annule_motif) <= 300),
  created_by    uuid not null default auth.uid() references public.members (id) on delete restrict,
  created_at    timestamptz not null default now(),
  constraint paiement_annulation_motivee check (annule_le is null or annule_motif is not null)
);
create index facture_paiements_facture_idx on public.facture_paiements (facture_id, date_paiement);
create index facture_paiements_created_by_idx on public.facture_paiements (created_by);
create index facture_paiements_annule_par_idx on public.facture_paiements (annule_par);

-- -------------------------------------------------------------------------------------
-- Calculs et empreinte
-- -------------------------------------------------------------------------------------
create function private.facturation_access()
returns public.access_level language sql stable security definer set search_path = ''
as $$ select case when private.is_active_member() then private.space_access('facturation')
                  else 'aucun'::public.access_level end; $$;

-- Lignes du modèle depuis le catalogue : la licence ou l'abonnement, puis la prestation
-- incluse. Le prix vient TOUJOURS de la formule du catalogue.
create function private.lignes_facture(p_offer_id uuid, p_quantite integer)
returns jsonb language sql stable security definer set search_path = ''
as $$
  select jsonb_build_array(jsonb_build_object(
           'code', case when o.periodicite = 'unique' then 'LIC-01' else 'ABO-01' end,
           'designation', coalesce(nullif(p.facture_designation, ''),
                                   case when o.periodicite = 'unique' then 'Licence ' else '' end
                                   || p.name || ' – ' || o.name
                                   || case o.periodicite when 'an' then ' (1 an)'
                                                         when 'mois' then ' (1 mois)' else '' end),
           'quantite', p_quantite,
           'pu_gnf', o.prix_gnf,
           'montant_gnf', o.prix_gnf * p_quantite))
         || case when coalesce(p.facture_prestations, '') = '' then '[]'::jsonb
                 else jsonb_build_array(jsonb_build_object(
                        'code', 'SRV-01', 'designation', p.facture_prestations,
                        'quantite', 1, 'pu_gnf', null, 'montant_gnf', null)) end
    from public.product_offers o
    join public.products p on p.id = o.product_id
   where o.id = p_offer_id;
$$;

create function private.empreinte_facture(f public.factures)
returns text language sql stable set search_path = ''
as $$
  select encode(sha256(convert_to(concat_ws(E'\n',
           f.nature, f.product_id, f.offer_id::text, f.quantite::text, coalesce(f.company_id::text, ''),
           f.client_responsable, f.client_nom, f.client_adresse, f.client_ville_pays,
           f.client_telephone, coalesce(f.client_email, ''), f.reference_projet, f.objet,
           f.date_facture::text, f.lignes::text, f.net_a_payer::text), 'UTF8')), 'hex');
$$;

create function private.factures_garde()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_contenu boolean;
  v_offre public.product_offers;
begin
  select * into v_offre from public.product_offers where id = new.offer_id;
  if v_offre.product_id is distinct from new.product_id then
    raise exception 'Cette formule n''appartient pas à ce produit.' using errcode = 'P0001';
  end if;

  if tg_op = 'INSERT' then
    if v_offre.archived_at is not null then
      raise exception 'Cette formule est archivée.' using errcode = 'P0001';
    end if;
    new.statut := 'brouillon';
    new.numero := null; new.content_hash := null; new.document_id := null;
    new.soumise_par := null; new.soumise_le := null;
    new.approuvee_par := null; new.approuvee_le := null;
  else
    if new.nature <> old.nature or new.created_by <> old.created_by
       or new.created_at <> old.created_at or new.origine <> old.origine
       or new.proforma_id is distinct from old.proforma_id then
      raise exception 'Ces informations d''une facture ne changent pas.' using errcode = '42501';
    end if;
    v_contenu := new.product_id <> old.product_id or new.offer_id <> old.offer_id
      or new.quantite <> old.quantite or new.company_id is distinct from old.company_id
      or new.client_responsable <> old.client_responsable or new.client_nom <> old.client_nom
      or new.client_adresse <> old.client_adresse or new.client_ville_pays <> old.client_ville_pays
      or new.client_telephone <> old.client_telephone
      or new.client_email is distinct from old.client_email
      or new.reference_projet <> old.reference_projet or new.objet <> old.objet
      or new.date_facture <> old.date_facture;
    if old.statut = 'emise' then
      if v_contenu or new.statut <> 'emise' or new.numero is distinct from old.numero
         or new.content_hash is distinct from old.content_hash
         or new.approuvee_par is distinct from old.approuvee_par
         or (old.document_id is not null and new.document_id is distinct from old.document_id) then
        raise exception 'Cette facture est émise : elle ne se modifie plus (faites un avoir ou une nouvelle facture).'
          using errcode = 'P0001';
      end if;
    elsif v_contenu then
      if old.offer_id <> new.offer_id and v_offre.archived_at is not null then
        raise exception 'Cette formule est archivée.' using errcode = 'P0001';
      end if;
      -- Un contenu modifié après soumission doit être relu à nouveau.
      new.statut := 'brouillon';
      new.content_hash := null; new.soumise_par := null; new.soumise_le := null;
    end if;
  end if;

  if new.statut = 'brouillon' then
    -- Lignes et montants recalculés depuis le catalogue tant que la facture est un brouillon ;
    -- figés dès la soumission (c'est ce contenu exact que l'approbateur relit).
    new.lignes := private.lignes_facture(new.offer_id, new.quantite);
    new.montant_brut := v_offre.prix_gnf * new.quantite;
    new.net_a_payer := new.montant_brut;  -- TVA 0 % (exonéré)
  end if;
  new.updated_at := now();
  return new;
end;
$$;
create trigger factures_garde before insert or update on public.factures
  for each row execute function private.factures_garde();
create trigger audit_factures after insert or update or delete on public.factures
  for each row execute function private.audit_ligne();

-- Paiements : seulement sur une facture définitive, jamais au-delà du reste à payer.
create function private.paiements_garde()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  f public.factures;
  v_paye bigint;
begin
  select * into f from public.factures where id = new.facture_id for update;
  if tg_op = 'INSERT' then
    if f.nature <> 'definitive' then
      raise exception 'Un paiement s''enregistre sur une facture définitive.' using errcode = 'P0001';
    end if;
    if f.archived_at is not null then
      raise exception 'Cette facture est archivée.' using errcode = 'P0001';
    end if;
    select coalesce(sum(montant_gnf), 0) into v_paye from public.facture_paiements
     where facture_id = new.facture_id and annule_le is null;
    if v_paye + new.montant_gnf > f.net_a_payer then
      raise exception 'Ce paiement dépasse le reste à payer (% GNF).', f.net_a_payer - v_paye
        using errcode = 'P0001';
    end if;
    new.annule_le := null; new.annule_par := null; new.annule_motif := null;
  else
    if new.facture_id <> old.facture_id or new.montant_gnf <> old.montant_gnf or new.mode <> old.mode
       or new.date_paiement <> old.date_paiement or new.detail <> old.detail
       or new.created_by <> old.created_by or new.created_at <> old.created_at then
      raise exception 'Un paiement ne se modifie pas : annulez-le et enregistrez-en un autre.'
        using errcode = '42501';
    end if;
    if old.annule_le is not null then
      raise exception 'Ce paiement est déjà annulé.' using errcode = 'P0001';
    end if;
    if new.annule_le is null or coalesce(trim(new.annule_motif), '') = '' then
      raise exception 'Une annulation de paiement demande un motif.' using errcode = 'P0001';
    end if;
    new.annule_par := (select auth.uid());
  end if;
  return new;
end;
$$;
create trigger paiements_garde before insert or update on public.facture_paiements
  for each row execute function private.paiements_garde();
create trigger audit_facture_paiements after insert or update or delete on public.facture_paiements
  for each row execute function private.audit_ligne();

-- -------------------------------------------------------------------------------------
-- Cycle : soumettre, renvoyer en brouillon, approuver, archiver le PDF
-- -------------------------------------------------------------------------------------
create function public.soumettre_facture(p_facture_id uuid)
returns public.factures
language plpgsql security definer set search_path = ''
as $$
declare
  f public.factures;
begin
  if private.facturation_access() not in ('limite', 'total') then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  select * into f from public.factures where id = p_facture_id for update;
  if not found then
    raise exception 'Facture introuvable.' using errcode = 'P0002';
  end if;
  if private.facturation_access() = 'limite' and f.created_by <> (select auth.uid()) then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if f.statut <> 'brouillon' or f.archived_at is not null then
    raise exception 'Seul un brouillon actif peut être soumis.' using errcode = 'P0001';
  end if;
  if trim(f.client_nom) = '' then
    raise exception 'Le nom du client est obligatoire.' using errcode = 'P0001';
  end if;
  -- Prix relus dans le catalogue à cet instant, puis empreinte de ce contenu exact.
  update public.factures set updated_at = now() where id = p_facture_id returning * into f;
  update public.factures
     set statut = 'a_approuver', soumise_par = (select auth.uid()), soumise_le = now(),
         content_hash = private.empreinte_facture(f)
   where id = p_facture_id
  returning * into f;
  return f;
end;
$$;

create function public.renvoyer_facture(p_facture_id uuid)
returns public.factures
language plpgsql security definer set search_path = ''
as $$
declare
  f public.factures;
begin
  if private.facturation_access() <> 'total' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  update public.factures
     set statut = 'brouillon', content_hash = null, soumise_par = null, soumise_le = null
   where id = p_facture_id and statut = 'a_approuver'
  returning * into f;
  if not found then
    raise exception 'Seule une facture à approuver peut être renvoyée.' using errcode = 'P0001';
  end if;
  return f;
end;
$$;

-- L'approbateur confirme l'empreinte qu'il a relue : si le contenu a bougé entre-temps, refus.
create function public.approuver_facture(p_facture_id uuid, p_empreinte text)
returns public.factures
language plpgsql security definer set search_path = ''
as $$
declare
  v_moi  uuid := (select auth.uid());
  f      public.factures;
  v_code text;
  v_num  integer;
  v_an   smallint;
begin
  if private.facturation_access() <> 'total' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  select * into f from public.factures where id = p_facture_id for update;
  if not found then
    raise exception 'Facture introuvable.' using errcode = 'P0002';
  end if;
  if f.statut <> 'a_approuver' then
    raise exception 'Cette facture n''est pas à approuver.' using errcode = 'P0001';
  end if;
  if f.created_by = v_moi or f.soumise_par = v_moi then
    raise exception 'Vous ne pouvez pas approuver une facture que vous avez préparée ou soumise : une autre personne doit la relire.'
      using errcode = 'P0001';
  end if;
  if p_empreinte is distinct from f.content_hash
     or f.content_hash <> private.empreinte_facture(f) then
    raise exception 'Le contenu de la facture a changé depuis votre relecture : relisez-la à nouveau.'
      using errcode = 'P0001';
  end if;

  select coalesce(nullif(code, ''), 'GEN') into v_code from public.products where id = f.product_id;
  v_an := extract(year from f.date_facture)::smallint;
  insert into public.facture_compteurs as c (annee, code, nature, dernier)
  values (v_an, v_code, f.nature, 1)
  on conflict (annee, code, nature) do update set dernier = c.dernier + 1
  returning dernier into v_num;

  update public.factures
     set statut = 'emise', approuvee_par = v_moi, approuvee_le = now(),
         numero = 'TX-' || v_an || '-' || v_code || '-'
                  || case when f.nature = 'proforma' then 'PF-' else '' end || lpad(v_num::text, 4, '0')
   where id = p_facture_id
  returning * into f;
  return f;
end;
$$;

-- Range le PDF de la facture émise dans l'archive de facturation, verrouillé.
create function public.archiver_facture_pdf(
  p_facture_id uuid, p_document_id uuid, p_chemin text, p_hash text, p_taille bigint, p_texte text)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  f public.factures;
begin
  if private.facturation_access() not in ('limite', 'total') then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  select * into f from public.factures where id = p_facture_id for update;
  if not found or f.statut <> 'emise' then
    raise exception 'Seule une facture émise s''archive.' using errcode = 'P0001';
  end if;
  if f.document_id is not null then
    return f.document_id;
  end if;
  if p_chemin is distinct from ('facturation/' || p_document_id || '/' || f.numero || '.pdf') then
    raise exception 'Chemin de fichier invalide.' using errcode = 'P0001';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'archives' and name = p_chemin) then
    raise exception 'Le fichier de la facture est introuvable.' using errcode = 'P0001';
  end if;
  insert into public.documents (id, space_id, type, titre, description, company_id, product_id,
                                montant_gnf, date_document, reference, tags, texte, fichier_chemin,
                                fichier_nom, fichier_type, fichier_taille, fichier_hash, origine,
                                verrouille, created_by)
  values (p_document_id, 'facturation',
          case when f.nature = 'proforma' then 'proforma' else 'facture' end,
          left(case when f.nature = 'proforma' then 'Facture proforma ' else 'Facture ' end
               || f.numero || ' – ' || f.client_nom, 200),
          left(f.objet, 2000), f.company_id, f.product_id, f.net_a_payer, f.date_facture, f.numero,
          array[case when f.nature = 'proforma' then 'proforma' else 'définitive' end],
          left(coalesce(p_texte, ''), 200000), p_chemin, f.numero || '.pdf', 'application/pdf',
          p_taille, p_hash, 'systeme', true, (select auth.uid()));
  update public.factures set document_id = p_document_id where id = p_facture_id;
  return p_document_id;
end;
$$;

-- -------------------------------------------------------------------------------------
-- RLS et droits par colonne
-- -------------------------------------------------------------------------------------
alter table public.facture_compteurs enable row level security;
alter table public.factures enable row level security;
alter table public.facture_paiements enable row level security;

create policy facture_compteurs_select on public.facture_compteurs for select to authenticated
  using (private.facturation_access() <> 'aucun');

create policy factures_select on public.factures for select to authenticated
  using (private.facturation_access() <> 'aucun');
create policy factures_insert on public.factures for insert to authenticated
  with check (private.facturation_access() in ('limite', 'total')
              and created_by = (select auth.uid()));
create policy factures_update on public.factures for update to authenticated
  using (private.facturation_access() = 'total'
         or (private.facturation_access() = 'limite' and created_by = (select auth.uid())))
  with check (private.facturation_access() in ('limite', 'total'));

create policy facture_paiements_select on public.facture_paiements for select to authenticated
  using (private.facturation_access() <> 'aucun');
create policy facture_paiements_insert on public.facture_paiements for insert to authenticated
  with check (private.facturation_access() in ('limite', 'total')
              and created_by = (select auth.uid()));
create policy facture_paiements_update on public.facture_paiements for update to authenticated
  using (private.facturation_access() = 'total')
  with check (private.facturation_access() = 'total');

revoke all on public.facture_compteurs, public.factures, public.facture_paiements
  from anon, authenticated, service_role;
grant select on public.facture_compteurs, public.factures, public.facture_paiements
  to authenticated, service_role;
grant insert (id, nature, product_id, offer_id, quantite, company_id, proforma_id,
              client_responsable, client_nom, client_adresse, client_ville_pays, client_telephone,
              client_email, reference_projet, objet, date_facture, origine)
  on public.factures to authenticated;
grant update (product_id, offer_id, quantite, company_id, client_responsable, client_nom,
              client_adresse, client_ville_pays, client_telephone, client_email,
              reference_projet, objet, date_facture, archived_at)
  on public.factures to authenticated;
grant insert (facture_id, montant_gnf, mode, date_paiement, detail)
  on public.facture_paiements to authenticated;
grant update (annule_le, annule_motif) on public.facture_paiements to authenticated;

revoke all on function private.facturation_access() from public;
grant execute on function private.facturation_access() to authenticated;  -- utilisée par la RLS
revoke all on function private.lignes_facture(uuid, integer) from public;
revoke all on function private.empreinte_facture(public.factures) from public;
revoke all on function private.factures_garde() from public;
revoke all on function private.paiements_garde() from public;
revoke all on function public.soumettre_facture(uuid) from public, anon;
revoke all on function public.renvoyer_facture(uuid) from public, anon;
revoke all on function public.approuver_facture(uuid, text) from public, anon;
revoke all on function public.archiver_facture_pdf(uuid, uuid, text, text, bigint, text) from public, anon;
grant execute on function public.soumettre_facture(uuid) to authenticated;
grant execute on function public.renvoyer_facture(uuid) to authenticated;
grant execute on function public.approuver_facture(uuid, text) to authenticated;
grant execute on function public.archiver_facture_pdf(uuid, uuid, text, text, bigint, text) to authenticated;
