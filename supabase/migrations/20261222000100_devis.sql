-- =====================================================================================
-- Ventes et CRM › Devis et propositions
--   Le devis EST la facture proforma TRILLIONX (prix du catalogue, numéro TX-…-PF, quatre yeux).
--   * le commercial prépare la proforma depuis une opportunité (factures.deal_id) et la soumet ;
--     la Finance ou l'Administration l'approuve (jamais son auteur) ; le PDF numéroté est classé ;
--   * remise en % plafonnée (agent_settings.remise_max_pct, 10 % par défaut), comprise dans
--     l'empreinte relue par l'approbateur et imprimée sur la facture ;
--   * suivi commercial d'une proforma émise : envoyée, acceptée, refusée (motif) ; « expirée »
--     se déduit de la date de validité ; acceptée ⇒ l'opportunité passe en gagnée au montant du
--     devis, une activité est écrite et la Finance est prévenue pour la facture définitive ;
--   * un commercial ne voit et ne modifie que les proformas des opportunités qu'il voit, jamais
--     les factures définitives ni les paiements.
-- =====================================================================================

alter table public.agent_settings
  add column remise_max_pct numeric(5, 2) not null default 10 check (remise_max_pct between 0 and 50);

alter table public.factures
  add column deal_id         uuid references public.deals (id) on delete restrict,
  add column remise_pct      numeric(5, 2) not null default 0 check (remise_pct between 0 and 50),
  add column valide_jusqu_au date,
  add column suivi           text check (suivi in ('envoye', 'accepte', 'refuse')),
  add column suivi_le        timestamptz,
  add column suivi_motif     text check (char_length(suivi_motif) <= 500),
  add constraint facture_suivi_proforma check (suivi is null or (nature = 'proforma' and statut = 'emise')),
  add constraint facture_refus_motive check (suivi is distinct from 'refuse' or suivi_motif is not null);
create index factures_deal_idx on public.factures (deal_id);

-- Les factures déjà émises gardent exactement la même empreinte (remise 0 ⇒ rien d'ajouté).
create or replace function private.empreinte_facture(f public.factures)
returns text language sql stable set search_path = ''
as $$
  select encode(sha256(convert_to(concat_ws(E'\n',
           f.nature, f.product_id, f.offer_id::text, f.quantite::text, coalesce(f.company_id::text, ''),
           f.client_responsable, f.client_nom, f.client_adresse, f.client_ville_pays,
           f.client_telephone, coalesce(f.client_email, ''), f.reference_projet, f.objet,
           f.date_facture::text, f.lignes::text, f.net_a_payer::text)
         || case when f.remise_pct > 0 then E'\nremise:' || f.remise_pct::text else '' end
         || case when f.valide_jusqu_au is not null then E'\nvalidite:' || f.valide_jusqu_au::text else '' end,
         'UTF8')), 'hex');
$$;

create or replace function private.factures_garde()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_contenu boolean;
  v_offre public.product_offers;
  v_max numeric;
  v_source public.factures;
begin
  select * into v_offre from public.product_offers where id = new.offer_id;
  if v_offre.product_id is distinct from new.product_id then
    raise exception 'Cette formule n''appartient pas à ce produit.' using errcode = 'P0001';
  end if;
  if new.nature = 'definitive' then
    new.valide_jusqu_au := null;
  end if;

  if tg_op = 'INSERT' then
    if v_offre.archived_at is not null then
      raise exception 'Cette formule est archivée.' using errcode = 'P0001';
    end if;
    new.statut := 'brouillon';
    new.numero := null; new.content_hash := null; new.document_id := null;
    new.soumise_par := null; new.soumise_le := null;
    new.approuvee_par := null; new.approuvee_le := null;
    new.suivi := null; new.suivi_le := null; new.suivi_motif := null;
  else
    if new.nature <> old.nature or new.created_by <> old.created_by
       or new.created_at <> old.created_at or new.origine <> old.origine
       or new.proforma_id is distinct from old.proforma_id
       or new.deal_id is distinct from old.deal_id then
      raise exception 'Ces informations d''une facture ne changent pas.' using errcode = '42501';
    end if;
    v_contenu := new.product_id <> old.product_id or new.offer_id <> old.offer_id
      or new.quantite <> old.quantite or new.company_id is distinct from old.company_id
      or new.client_responsable <> old.client_responsable or new.client_nom <> old.client_nom
      or new.client_adresse <> old.client_adresse or new.client_ville_pays <> old.client_ville_pays
      or new.client_telephone <> old.client_telephone
      or new.client_email is distinct from old.client_email
      or new.reference_projet <> old.reference_projet or new.objet <> old.objet
      or new.date_facture <> old.date_facture
      or new.remise_pct <> old.remise_pct
      or new.valide_jusqu_au is distinct from old.valide_jusqu_au;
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
      new.statut := 'brouillon';
      new.content_hash := null; new.soumise_par := null; new.soumise_le := null;
    end if;
  end if;

  if new.statut = 'brouillon' then
    -- Remise plafonnée ; la facture définitive reprend la remise approuvée sur sa proforma.
    if new.remise_pct > 0 then
      select * into v_source from public.factures where id = new.proforma_id;
      if v_source.id is null or new.remise_pct > v_source.remise_pct then
        select coalesce(st.remise_max_pct, 0) into v_max from public.agent_settings st where st.id = 1;
        if new.remise_pct > coalesce(v_max, 0) then
          raise exception 'La remise dépasse le plafond autorisé (% %%).', coalesce(v_max, 0) using errcode = 'P0001';
        end if;
      end if;
    end if;
    if new.nature = 'proforma' and new.valide_jusqu_au is null then
      new.valide_jusqu_au := new.date_facture + 30;
    end if;
    if new.valide_jusqu_au is not null and new.valide_jusqu_au < new.date_facture then
      raise exception 'La date de validité doit suivre la date du devis.' using errcode = 'P0001';
    end if;
    new.lignes := private.lignes_facture(new.offer_id, new.quantite);
    new.montant_brut := v_offre.prix_gnf * new.quantite;
    new.net_a_payer := new.montant_brut - round(new.montant_brut * new.remise_pct / 100)::bigint;  -- TVA 0 %
  end if;
  new.updated_at := now();
  return new;
end;
$$;

-- -------------------------------------------------------------------------------------
-- Droits du CRM sur les proformas d'opportunités
-- -------------------------------------------------------------------------------------
create function private.devis_access()
returns public.access_level language sql stable security definer set search_path = ''
as $$ select case when private.is_active_member() then private.sub_space_access('crm_devis')
                  else 'aucun'::public.access_level end; $$;
revoke all on function private.devis_access() from public;
grant execute on function private.devis_access() to authenticated;

-- Le sous-requête sur deals s'exécute avec les droits du membre : la RLS des opportunités
-- décide (un commercial : ses opportunités).
create policy factures_select_devis on public.factures for select to authenticated
  using (nature = 'proforma' and deal_id is not null and private.devis_access() <> 'aucun'
         and exists (select 1 from public.deals d where d.id = deal_id));
create policy factures_insert_devis on public.factures for insert to authenticated
  with check (nature = 'proforma' and deal_id is not null and proforma_id is null
              and private.devis_access() in ('limite', 'total')
              and created_by = (select auth.uid())
              and exists (select 1 from public.deals d where d.id = deal_id));
create policy factures_update_devis on public.factures for update to authenticated
  using (nature = 'proforma' and deal_id is not null
         and (private.devis_access() = 'total'
              or (private.devis_access() = 'limite' and created_by = (select auth.uid())))
         and exists (select 1 from public.deals d where d.id = deal_id))
  with check (nature = 'proforma' and deal_id is not null and private.devis_access() in ('limite', 'total'));

grant insert (deal_id, remise_pct, valide_jusqu_au) on public.factures to authenticated;
grant update (remise_pct, valide_jusqu_au) on public.factures to authenticated;
grant update (remise_max_pct) on public.agent_settings to authenticated;

-- Membres actifs qui approuvent les factures (accès total à la facturation).
create function private.membres_facturation()
returns setof uuid language sql stable security definer set search_path = ''
as $$
  select m.id from public.members m
    join public.role_space_permissions p on p.role_id = m.role_id and p.space_id = 'facturation'
   where m.status = 'actif' and p.access = 'total';
$$;
revoke all on function private.membres_facturation() from public;

-- -------------------------------------------------------------------------------------
-- Soumission : la Finance comme avant, ou le commercial pour ses proformas d'opportunité
-- -------------------------------------------------------------------------------------
create or replace function public.soumettre_facture(p_facture_id uuid)
returns public.factures
language plpgsql security definer set search_path = ''
as $$
declare
  v_moi uuid := (select auth.uid());
  f public.factures;
  v_fact public.access_level := private.facturation_access();
  v_devis public.access_level := private.devis_access();
  v_par_crm boolean := false;
  v_m uuid;
begin
  select * into f from public.factures where id = p_facture_id for update;
  if not found then
    raise exception 'Facture introuvable.' using errcode = 'P0002';
  end if;
  if v_fact = 'total' or (v_fact = 'limite' and f.created_by = v_moi) then
    null;
  elsif f.nature = 'proforma' and f.deal_id is not null
        and (v_devis = 'total' or (v_devis = 'limite' and f.created_by = v_moi)) then
    v_par_crm := true;
  else
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if f.statut <> 'brouillon' or f.archived_at is not null then
    raise exception 'Seul un brouillon actif peut être soumis.' using errcode = 'P0001';
  end if;
  if trim(f.client_nom) = '' then
    raise exception 'Le nom du client est obligatoire.' using errcode = 'P0001';
  end if;
  update public.factures set updated_at = now() where id = p_facture_id returning * into f;
  update public.factures
     set statut = 'a_approuver', soumise_par = v_moi, soumise_le = now(),
         content_hash = private.empreinte_facture(f)
   where id = p_facture_id
  returning * into f;
  if v_par_crm then
    for v_m in select x from private.membres_facturation() x where x <> v_moi loop
      perform private.notifier(v_m, 'a_valider', 'Devis à approuver',
        'Proforma pour ' || f.client_nom || ' : ' || replace(to_char(f.net_a_payer, 'FM999,999,999,990'), ',', ' ')
        || ' GNF' || case when f.remise_pct > 0 then ' (remise ' || f.remise_pct || ' %)' else '' end || '.', null);
    end loop;
  end if;
  return f;
end;
$$;

-- -------------------------------------------------------------------------------------
-- Suivi commercial d'un devis émis
-- -------------------------------------------------------------------------------------
create function public.suivre_devis(p_facture_id uuid, p_suivi text, p_motif text default null)
returns public.factures
language plpgsql security definer set search_path = ''
as $$
declare
  v_moi uuid := (select auth.uid());
  v_acces public.access_level := private.devis_access();
  f public.factures;
  d public.deals;
  v_gagne text;
  v_m uuid;
begin
  if v_acces not in ('limite', 'total') then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  select * into f from public.factures where id = p_facture_id for update;
  if not found or f.nature <> 'proforma' or f.deal_id is null then
    raise exception 'Devis introuvable.' using errcode = 'P0002';
  end if;
  select * into d from public.deals where id = f.deal_id;
  if v_acces = 'limite' and f.created_by <> v_moi and d.owner_id <> v_moi then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if f.statut <> 'emise' or f.archived_at is not null then
    raise exception 'Seul un devis émis (approuvé) se suit auprès du client.' using errcode = 'P0001';
  end if;
  if p_suivi not in ('envoye', 'accepte', 'refuse') then
    raise exception 'Suivi inconnu.' using errcode = 'P0001';
  end if;
  if f.suivi in ('accepte', 'refuse') then
    raise exception 'Ce devis a déjà reçu une réponse du client.' using errcode = 'P0001';
  end if;
  if p_suivi = 'envoye' and f.suivi = 'envoye' then
    raise exception 'Ce devis est déjà marqué comme envoyé.' using errcode = 'P0001';
  end if;
  if p_suivi = 'refuse' and coalesce(trim(p_motif), '') = '' then
    raise exception 'Indiquez le motif du refus : il servira à mieux vendre.' using errcode = 'P0001';
  end if;

  update public.factures
     set suivi = p_suivi, suivi_le = now(), suivi_motif = nullif(left(trim(coalesce(p_motif, '')), 500), '')
   where id = p_facture_id
  returning * into f;

  insert into public.activities (type, subject, body, company_id, deal_id, actor, author_id)
  values ('note',
          'Devis ' || f.numero || ' ' || case p_suivi when 'envoye' then 'envoyé au client'
                                                    when 'accepte' then 'accepté par le client'
                                                    else 'refusé par le client' end,
          coalesce(f.suivi_motif, ''), d.company_id, d.id, 'membre', v_moi);

  if p_suivi = 'accepte' then
    select s.id into v_gagne from public.pipeline_stages s
     where s.is_won and s.archived_at is null order by s.position limit 1;
    update public.deals set stage_id = v_gagne, amount_gnf = f.net_a_payer where id = d.id;
    for v_m in select x from private.membres_facturation() x where x <> v_moi loop
      perform private.notifier(v_m, 'info', 'Devis accepté : facture définitive à établir',
        'Le devis ' || f.numero || ' (' || f.client_nom || ') a été accepté. Préparez la facture définitive depuis la proforma.', null);
    end loop;
  end if;
  return f;
end;
$$;
revoke all on function public.suivre_devis(uuid, text, text) from public, anon;
grant execute on function public.suivre_devis(uuid, text, text) to authenticated;
