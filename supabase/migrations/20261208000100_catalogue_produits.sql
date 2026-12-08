-- =====================================================================================
-- Étape 1 (référentiel commercial) · Catalogue produits et tarifs
--
--   * products        : la fiche complète de chaque produit (argumentaire validé par la direction)
--   * product_offers  : les formules vendues (prix en GNF, périodicité, contenu, échéancier)
--
-- Règles :
--   * TRIX ne cite JAMAIS un prix absent de ce catalogue (règle de la direction) ;
--   * seuls ceux qui ont le droit « total » sur « Catalogue produits et tarifs » modifient
--     (private.gere_produits) ; tout membre actif lit ;
--   * aucune suppression : archivage ; chaque changement de prix est journalisé (audit_log) ;
--   * les références clients ne sont citées que si references_autorisees = true.
-- =====================================================================================

-- -------------------------------------------------------------------------------------
-- Fiche produit
-- -------------------------------------------------------------------------------------
alter table public.products
  add column code                  text unique check (code ~ '^[A-Z]{2,5}$'),
  add column statut                text not null default 'disponible'
                                     check (statut in ('disponible', 'en_lancement')),
  add column resume                text not null default '' check (char_length(resume) <= 600),
  add column clients               text not null default '' check (char_length(clients) <= 3000),
  add column probleme              text not null default '' check (char_length(probleme) <= 3000),
  add column avantages             jsonb not null default '[]'::jsonb,
  add column distinction           text not null default '' check (char_length(distinction) <= 3000),
  add column hors_ligne            text not null default 'a_verifier'
                                     check (hors_ligne in ('total', 'partiel', 'non', 'a_verifier')),
  add column objections            jsonb not null default '[]'::jsonb,
  add column mise_en_place         text not null default '' check (char_length(mise_en_place) <= 3000),
  add column a_venir               jsonb not null default '[]'::jsonb,
  add column references_clients    text not null default '' check (char_length(references_clients) <= 2000),
  add column references_autorisees boolean not null default false,
  add column updated_at            timestamptz not null default now();

-- Listes : tableaux de textes courts ; objections : tableau de {objection, reponse}.
create function private.liste_de_textes(v jsonb, n int, longueur int)
returns boolean language sql immutable set search_path = ''
as $$
  select jsonb_typeof(v) = 'array' and jsonb_array_length(v) <= n
     and not exists (select 1 from jsonb_array_elements(v) e
                      where jsonb_typeof(e) <> 'string' or char_length(e #>> '{}') not between 1 and longueur);
$$;

create function private.objections_valides(v jsonb)
returns boolean language sql immutable set search_path = ''
as $$
  select jsonb_typeof(v) = 'array' and jsonb_array_length(v) <= 20
     and not exists (
       select 1 from jsonb_array_elements(v) e
        where jsonb_typeof(e) <> 'object'
           or (select count(*) from jsonb_object_keys(e)) <> 2
           or char_length(coalesce(e ->> 'objection', '')) not between 1 and 300
           or char_length(coalesce(e ->> 'reponse', '')) not between 1 and 1500);
$$;

alter table public.products
  add constraint products_avantages_valides  check (private.liste_de_textes(avantages, 12, 400)),
  add constraint products_a_venir_valides    check (private.liste_de_textes(a_venir, 10, 400)),
  add constraint products_objections_valides check (private.objections_valides(objections));

create function private.horodater()
returns trigger language plpgsql set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create trigger products_modifie before update on public.products
  for each row execute function private.horodater();

-- -------------------------------------------------------------------------------------
-- Formules et tarifs
-- -------------------------------------------------------------------------------------
create table public.product_offers (
  id              uuid primary key default gen_random_uuid(),
  product_id      text not null references public.products (id) on update cascade on delete restrict,
  name            text not null check (char_length(trim(name)) between 1 and 80),
  public_cible    text not null default 'tous' check (public_cible in ('tous', 'entreprise', 'particulier')),
  prix_gnf        bigint not null check (prix_gnf between 0 and 100000000000),
  periodicite     text not null check (periodicite in ('unique', 'mois', 'an')),
  contenu         jsonb not null default '[]'::jsonb,
  recommandee     boolean not null default false,
  -- Échéancier : un acompte (pourcentage ou montant fixe) à un moment donné, puis le solde
  -- réparti en mensualités égales (0 = solde payé avec l'acompte, donc paiement en une fois).
  acompte_type    text not null default 'aucun' check (acompte_type in ('aucun', 'pourcentage', 'montant')),
  acompte_valeur  bigint not null default 0 check (acompte_valeur >= 0),
  acompte_moment  text not null default '' check (char_length(acompte_moment) <= 200),
  solde_mois      smallint not null default 0 check (solde_mois between 0 and 24),
  position        smallint not null default 100,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  archived_at     timestamptz,
  unique (product_id, name, public_cible),
  constraint offre_contenu_valide check (private.liste_de_textes(contenu, 15, 200)),
  constraint offre_acompte_coherent check (
    (acompte_type = 'aucun'       and acompte_valeur = 0 and solde_mois = 0)
    or (acompte_type = 'pourcentage' and acompte_valeur between 1 and 100)
    or (acompte_type = 'montant'     and acompte_valeur between 1 and prix_gnf))
);

create index product_offers_produit on public.product_offers (product_id, position);

create trigger product_offers_modifie before update on public.product_offers
  for each row execute function private.horodater();

-- Une formule ne change pas de produit, et ne se crée pas sur un produit archivé.
create function private.offres_garde()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.product_id <> old.product_id then
    raise exception 'Une formule ne change pas de produit.' using errcode = '23514';
  end if;
  if tg_op = 'INSERT' and exists (select 1 from public.products p
                                   where p.id = new.product_id and p.archived_at is not null) then
    raise exception 'Ce produit a été supprimé : choisissez un produit actif.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger offres_garde before insert or update on public.product_offers
  for each row execute function private.offres_garde();

alter table public.product_offers enable row level security;

create policy offres_select on public.product_offers for select to authenticated
  using (private.is_active_member());
create policy offres_insert on public.product_offers for insert to authenticated
  with check (private.gere_produits());
create policy offres_update on public.product_offers for update to authenticated
  using (private.gere_produits()) with check (private.gere_produits());

revoke all on public.product_offers from anon, authenticated, service_role;
grant select, insert, update on public.product_offers to authenticated, service_role;

create trigger audit_product_offers after insert or update or delete on public.product_offers
  for each row execute function private.audit_ligne();

-- Les fonctions de contrôle (liste_de_textes, objections_valides) restent exécutables : les
-- contraintes CHECK s'évaluent avec les droits de la personne qui écrit.
revoke all on function private.offres_garde(), private.horodater() from public;
