-- =====================================================================================
-- Étape 3 · CRM : produits, étapes, entreprises, contacts, opportunités, activités, pipeline
--
-- Droits (matrice : espaces Prospection et Ventes et CRM) :
--   * lecture ou total sur l'un des deux espaces → voit tout le CRM ;
--   * total → modifie tout (et peut réattribuer un responsable) ;
--   * limité (commercial) → crée et gère SES éléments (owner_id = lui) ;
--   * les entreprises sont visibles par tout rôle ayant accès au CRM (éviter les doublons),
--     mais pas les contacts ni les opportunités des autres.
-- Aucune suppression : archivage (archived_at). Activités : ajout seul (historique intact).
-- =====================================================================================

-- -------------------------------------------------------------------------------------
-- Types
-- -------------------------------------------------------------------------------------
create type public.contact_lifecycle as enum ('prospect', 'client', 'ancien_client');
create type public.consent_status as enum ('inconnu', 'oui', 'non');
create type public.activity_type as enum ('appel', 'email', 'whatsapp', 'reunion', 'note', 'tache');
create type public.activity_actor as enum ('membre', 'trix');

-- -------------------------------------------------------------------------------------
-- Référentiels modifiables par l'administrateur
-- -------------------------------------------------------------------------------------
create table public.products (
  id          text primary key check (id ~ '^[a-z_]+$'),
  name        text not null unique check (char_length(name) between 1 and 80),
  position    smallint not null unique,
  archived_at timestamptz
);

create table public.pipeline_stages (
  id                  text primary key check (id ~ '^[a-z_]+$'),
  name                text not null unique check (char_length(name) between 1 and 80),
  position            smallint not null unique,
  default_probability smallint not null check (default_probability between 0 and 100),
  is_won              boolean not null default false,
  is_lost             boolean not null default false,
  archived_at         timestamptz,
  check (not (is_won and is_lost))
);

-- -------------------------------------------------------------------------------------
-- Entreprises, contacts, opportunités, activités
-- -------------------------------------------------------------------------------------
create table public.companies (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(trim(name)) between 1 and 200),
  sector      text not null default '' check (char_length(sector) <= 100),
  city        text not null default '' check (char_length(city) <= 100),
  phone       text check (phone ~ '^\+?[0-9]{8,15}$'),
  email       text check (email = lower(email) and email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  website     text check (char_length(website) <= 300),
  notes       text not null default '' check (char_length(notes) <= 5000),
  owner_id    uuid not null default auth.uid() references public.members (id) on delete restrict,
  created_by  uuid not null default auth.uid() references public.members (id) on delete restrict,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  archived_at timestamptz
);
-- Pas deux fois la même entreprise dans la même ville.
create unique index companies_nom_ville_unique
  on public.companies (lower(trim(name)), lower(trim(city))) where archived_at is null;
create index companies_owner_idx on public.companies (owner_id);

create table public.contacts (
  id              uuid primary key default gen_random_uuid(),
  company_id      uuid references public.companies (id) on delete restrict,
  full_name       text not null check (char_length(trim(full_name)) between 1 and 200),
  job_title       text not null default '' check (char_length(job_title) <= 100),
  email           text check (email = lower(email) and email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  phone           text check (phone ~ '^\+?[0-9]{8,15}$'),
  whatsapp        text check (whatsapp ~ '^\+?[0-9]{8,15}$'),
  city            text not null default '' check (char_length(city) <= 100),
  lifecycle_stage public.contact_lifecycle not null default 'prospect',
  source          text not null default '' check (char_length(source) <= 100),
  -- Consentement : TRIX n'écrira jamais à un contact sans « oui » (règle 9).
  consent         public.consent_status not null default 'inconnu',
  consent_source  text check (char_length(consent_source) <= 200),
  consent_at      timestamptz,
  notes           text not null default '' check (char_length(notes) <= 5000),
  owner_id        uuid not null default auth.uid() references public.members (id) on delete restrict,
  created_by      uuid not null default auth.uid() references public.members (id) on delete restrict,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  archived_at     timestamptz,
  constraint contacts_consentement_justifie check (consent <> 'oui' or consent_source is not null)
);
-- Détection des doublons.
create unique index contacts_email_unique on public.contacts (email) where archived_at is null and email is not null;
create unique index contacts_phone_unique on public.contacts (phone) where archived_at is null and phone is not null;
create index contacts_owner_idx on public.contacts (owner_id);
create index contacts_company_idx on public.contacts (company_id);

create table public.deals (
  id                  uuid primary key default gen_random_uuid(),
  title               text not null check (char_length(trim(title)) between 1 and 200),
  company_id          uuid references public.companies (id) on delete restrict,
  contact_id          uuid references public.contacts (id) on delete restrict,
  product_id          text not null references public.products (id) on update cascade on delete restrict,
  stage_id            text not null default 'prospect' references public.pipeline_stages (id) on update cascade on delete restrict,
  amount_gnf          bigint not null default 0 check (amount_gnf between 0 and 1000000000000),
  -- NULL = probabilité par défaut de l'étape.
  probability         smallint check (probability between 0 and 100),
  expected_close_date date,
  closed_at           timestamptz,
  lost_reason         text check (char_length(lost_reason) <= 500),
  notes               text not null default '' check (char_length(notes) <= 5000),
  owner_id            uuid not null default auth.uid() references public.members (id) on delete restrict,
  created_by          uuid not null default auth.uid() references public.members (id) on delete restrict,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  archived_at         timestamptz,
  constraint deals_rattachee check (company_id is not null or contact_id is not null)
);
create index deals_owner_idx on public.deals (owner_id);
create index deals_company_idx on public.deals (company_id);
create index deals_contact_idx on public.deals (contact_id);
create index deals_product_stage_idx on public.deals (product_id, stage_id);

create table public.activities (
  id          uuid primary key default gen_random_uuid(),
  type        public.activity_type not null,
  subject     text not null check (char_length(trim(subject)) between 1 and 200),
  body        text not null default '' check (char_length(body) <= 10000),
  occurred_at timestamptz not null default now(),
  company_id  uuid references public.companies (id) on delete restrict,
  contact_id  uuid references public.contacts (id) on delete restrict,
  deal_id     uuid references public.deals (id) on delete restrict,
  actor       public.activity_actor not null default 'membre',
  author_id   uuid not null default auth.uid() references public.members (id) on delete restrict,
  created_at  timestamptz not null default now(),
  constraint activities_rattachee check (num_nonnulls(company_id, contact_id, deal_id) >= 1),
  check (occurred_at <= now() + interval '1 year')
);
create index activities_contact_idx on public.activities (contact_id, occurred_at desc);
create index activities_deal_idx on public.activities (deal_id, occurred_at desc);
create index activities_company_idx on public.activities (company_id, occurred_at desc);
create index activities_author_idx on public.activities (author_id);

-- -------------------------------------------------------------------------------------
-- Fonctions d'aide CRM
-- -------------------------------------------------------------------------------------
create function private.crm_lecture_tout()
returns boolean language sql stable security definer set search_path = ''
as $$
  select private.space_access('ventes_crm') in ('lecture', 'total')
      or private.space_access('prospection') in ('lecture', 'total');
$$;

create function private.crm_ecriture_tout()
returns boolean language sql stable security definer set search_path = ''
as $$
  select private.space_access('ventes_crm') = 'total'
      or private.space_access('prospection') = 'total';
$$;

-- Peut créer et gérer ses propres éléments.
create function private.crm_propres()
returns boolean language sql stable security definer set search_path = ''
as $$
  select private.space_access('ventes_crm') in ('limite', 'total')
      or private.space_access('prospection') in ('limite', 'total');
$$;

create function private.possede_contact(p_contact_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.contacts c
                  where c.id = p_contact_id and c.owner_id = (select auth.uid()));
$$;

create function private.possede_deal(p_deal_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists (select 1 from public.deals d
                  where d.id = p_deal_id and d.owner_id = (select auth.uid()));
$$;

-- -------------------------------------------------------------------------------------
-- Déclencheurs
-- -------------------------------------------------------------------------------------
-- Dates de mise à jour ; l'auteur et la date de création ne changent jamais.
create function private.crm_avant_maj()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  new.created_by := old.created_by;
  new.created_at := old.created_at;
  new.updated_at := now();
  return new;
end;
$$;

create trigger companies_avant_maj before update on public.companies
  for each row execute function private.crm_avant_maj();
create trigger contacts_avant_maj before update on public.contacts
  for each row execute function private.crm_avant_maj();
create trigger deals_avant_maj before update on public.deals
  for each row execute function private.crm_avant_maj();

-- Date du consentement : posée par la base à chaque changement (on ne peut pas l'antidater).
create function private.contacts_consentement()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    new.consent_at := case when new.consent = 'inconnu' then null else now() end;
  elsif new.consent is distinct from old.consent then
    new.consent_at := now();
  else
    new.consent_at := old.consent_at;
  end if;
  return new;
end;
$$;

create trigger contacts_consentement before insert or update on public.contacts
  for each row execute function private.contacts_consentement();

-- Opportunité gagnée ou perdue : date de clôture posée automatiquement.
create function private.deals_cloture()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_fin boolean;
begin
  select (s.is_won or s.is_lost) into v_fin from public.pipeline_stages s where s.id = new.stage_id;
  if v_fin then
    new.closed_at := coalesce(case when tg_op = 'UPDATE' then old.closed_at end, now());
  else
    new.closed_at := null;
  end if;
  return new;
end;
$$;

create trigger deals_cloture before insert or update of stage_id on public.deals
  for each row execute function private.deals_cloture();

revoke all on all functions in schema private from public;
grant execute on function private.crm_lecture_tout(), private.crm_ecriture_tout(),
  private.crm_propres(), private.possede_contact(uuid), private.possede_deal(uuid)
  to authenticated;

-- -------------------------------------------------------------------------------------
-- RLS
-- -------------------------------------------------------------------------------------
alter table public.products        enable row level security;
alter table public.pipeline_stages enable row level security;
alter table public.companies       enable row level security;
alter table public.contacts        enable row level security;
alter table public.deals           enable row level security;
alter table public.activities      enable row level security;

-- Référentiels
create policy products_select on public.products for select to authenticated using (private.is_active_member());
create policy products_insert on public.products for insert to authenticated with check (private.is_admin());
create policy products_update on public.products for update to authenticated using (private.is_admin()) with check (private.is_admin());

create policy stages_select on public.pipeline_stages for select to authenticated using (private.is_active_member());
create policy stages_insert on public.pipeline_stages for insert to authenticated with check (private.is_admin());
create policy stages_update on public.pipeline_stages for update to authenticated using (private.is_admin()) with check (private.is_admin());

-- Entreprises : visibles par tout rôle ayant accès au CRM.
create policy companies_select on public.companies for select to authenticated
  using (private.crm_lecture_tout() or private.crm_propres());
create policy companies_insert on public.companies for insert to authenticated
  with check (created_by = (select auth.uid())
              and (private.crm_ecriture_tout()
                   or (private.crm_propres() and owner_id = (select auth.uid()))));
create policy companies_update on public.companies for update to authenticated
  using (private.crm_ecriture_tout() or (private.crm_propres() and owner_id = (select auth.uid())))
  with check (private.crm_ecriture_tout() or (private.crm_propres() and owner_id = (select auth.uid())));

-- Contacts : les siens seulement pour un rôle « limité ».
create policy contacts_select on public.contacts for select to authenticated
  using (private.crm_lecture_tout() or (private.crm_propres() and owner_id = (select auth.uid())));
create policy contacts_insert on public.contacts for insert to authenticated
  with check (created_by = (select auth.uid())
              and (private.crm_ecriture_tout()
                   or (private.crm_propres() and owner_id = (select auth.uid()))));
create policy contacts_update on public.contacts for update to authenticated
  using (private.crm_ecriture_tout() or (private.crm_propres() and owner_id = (select auth.uid())))
  with check (private.crm_ecriture_tout() or (private.crm_propres() and owner_id = (select auth.uid())));

-- Opportunités : idem ; un commercial ne rattache pas son opportunité au contact d'un autre.
create policy deals_select on public.deals for select to authenticated
  using (private.crm_lecture_tout() or (private.crm_propres() and owner_id = (select auth.uid())));
create policy deals_insert on public.deals for insert to authenticated
  with check (created_by = (select auth.uid())
              and (private.crm_ecriture_tout()
                   or (private.crm_propres() and owner_id = (select auth.uid())
                       and (contact_id is null or private.possede_contact(contact_id)))));
create policy deals_update on public.deals for update to authenticated
  using (private.crm_ecriture_tout() or (private.crm_propres() and owner_id = (select auth.uid())))
  with check (private.crm_ecriture_tout()
              or (private.crm_propres() and owner_id = (select auth.uid())
                  and (contact_id is null or private.possede_contact(contact_id))));

-- Activités : ajout seul ; un « limité » voit et ajoute sur ses propres contacts et opportunités.
create policy activities_select on public.activities for select to authenticated
  using (private.crm_lecture_tout()
         or (private.crm_propres()
             and (author_id = (select auth.uid())
                  or private.possede_contact(contact_id)
                  or private.possede_deal(deal_id))));
create policy activities_insert on public.activities for insert to authenticated
  with check (author_id = (select auth.uid()) and actor = 'membre'
              and (private.crm_ecriture_tout()
                   or (private.crm_propres()
                       and (contact_id is null or private.possede_contact(contact_id))
                       and (deal_id is null or private.possede_deal(deal_id)))));

-- -------------------------------------------------------------------------------------
-- Pipeline (vue qui respecte la RLS de la personne qui la lit)
-- -------------------------------------------------------------------------------------
create view public.pipeline with (security_invoker = true) as
select d.product_id,
       d.stage_id,
       count(*)::int                                                          as nombre,
       coalesce(sum(d.amount_gnf), 0)::bigint                                 as montant_gnf,
       coalesce(sum(round(d.amount_gnf * coalesce(d.probability, s.default_probability) / 100.0)), 0)::bigint
                                                                              as montant_pondere_gnf
from public.deals d
join public.pipeline_stages s on s.id = d.stage_id
where d.archived_at is null
group by d.product_id, d.stage_id;

-- -------------------------------------------------------------------------------------
-- Privilèges : jamais DELETE ; activités sans UPDATE.
-- -------------------------------------------------------------------------------------
revoke all on public.products, public.pipeline_stages, public.companies, public.contacts,
              public.deals, public.activities, public.pipeline
  from anon, authenticated, service_role;

grant select, insert, update on public.products, public.pipeline_stages,
                                public.companies, public.contacts, public.deals to authenticated;
grant select, insert on public.activities to authenticated;
grant select on public.pipeline to authenticated;

grant select, insert, update on public.products, public.pipeline_stages,
                                public.companies, public.contacts, public.deals to service_role;
grant select, insert on public.activities to service_role;
grant select on public.pipeline to service_role;

-- -------------------------------------------------------------------------------------
-- Données de référence (validées le 2026-11-30)
-- -------------------------------------------------------------------------------------
insert into public.products (id, name, position) values
  ('ordivex',        'Ordivex',          1),
  ('smartschool',    'SmartSchool',      2),
  ('boutikflow',     'BoutikFlow',       3),
  ('nma_restaurant', 'N''ma Restaurant', 4),
  ('nobilis_x',      'Nobilis X',        5);

insert into public.pipeline_stages (id, name, position, default_probability, is_won, is_lost) values
  ('prospect',    'Prospect',    1,  10, false, false),
  ('contacte',    'Contacté',    2,  20, false, false),
  ('demo',        'Démo',        3,  40, false, false),
  ('proposition', 'Proposition', 4,  60, false, false),
  ('gagne',       'Gagné',       5, 100, true,  false),
  ('perdu',       'Perdu',       6,   0, false, true);
