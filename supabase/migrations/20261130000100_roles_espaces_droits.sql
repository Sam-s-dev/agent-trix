-- =====================================================================================
-- Étape 1 · Rôles, espaces, sous-espaces, droits, membres, invitations
--
-- Principes de sécurité :
--   * RLS activée sur chaque table ; aucune table n'est accessible sans GRANT explicite.
--   * Le rôle « anon » (non connecté) n'a accès à RIEN.
--   * Un membre n'a des droits que s'il est « actif » ; les rôles sensibles exigent en plus
--     la double vérification (jeton aal2), contrôlée par la base elle-même.
--   * Aucune suppression définitive : pas de droit DELETE (statuts et archivage à la place).
--   * Les fonctions d'aide vivent dans le schéma « private », jamais exposé par l'API.
-- =====================================================================================

create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to authenticated;

-- -------------------------------------------------------------------------------------
-- Types
-- -------------------------------------------------------------------------------------
-- aucun = pas d'accès · lecture = voir sans modifier
-- limite = ses propres éléments (ou le domaine de son rôle) · total = voir, modifier, utiliser
create type public.access_level as enum ('aucun', 'lecture', 'limite', 'total');
create type public.member_status as enum ('invite', 'actif', 'suspendu', 'retire');

-- -------------------------------------------------------------------------------------
-- Tables de référence
-- -------------------------------------------------------------------------------------
create table public.roles (
  id           text primary key check (id ~ '^[a-z_]+$'),
  name         text not null unique check (char_length(name) between 1 and 80),
  description  text not null default '' check (char_length(description) <= 500),
  mfa_required boolean not null default false,
  agent_access public.access_level not null default 'aucun',
  position     smallint not null unique,
  constraint roles_admin_garde_tout check (id <> 'administrateur' or (mfa_required and agent_access = 'total'))
);

create table public.spaces (
  id          text primary key check (id ~ '^[a-z_]+$'),
  name        text not null unique check (char_length(name) between 1 and 80),
  position    smallint not null unique,
  archived_at timestamptz
);

create table public.sub_spaces (
  id          text primary key check (id ~ '^[a-z_]+$'),
  space_id    text not null references public.spaces (id) on update cascade on delete restrict,
  name        text not null check (char_length(name) between 1 and 80),
  position    smallint not null,
  archived_at timestamptz,
  unique (space_id, name),
  unique (space_id, position)
);

-- Droit d'un rôle sur un espace entier.
create table public.role_space_permissions (
  role_id  text not null references public.roles (id) on update cascade on delete restrict,
  space_id text not null references public.spaces (id) on update cascade on delete restrict,
  access   public.access_level not null,
  primary key (role_id, space_id),
  constraint rsp_admin_total check (role_id <> 'administrateur' or access = 'total')
);

-- Exception éventuelle pour un sous-espace (sinon, le droit de l'espace s'applique).
create table public.role_sub_space_permissions (
  role_id      text not null references public.roles (id) on update cascade on delete restrict,
  sub_space_id text not null references public.sub_spaces (id) on update cascade on delete restrict,
  access       public.access_level not null,
  primary key (role_id, sub_space_id),
  constraint rssp_admin_total check (role_id <> 'administrateur' or access = 'total')
);

-- -------------------------------------------------------------------------------------
-- Membres et invitations
-- -------------------------------------------------------------------------------------
create table public.members (
  id         uuid primary key references auth.users (id) on delete restrict,
  email      text not null unique check (email = lower(email) and char_length(email) <= 254),
  full_name  text not null default '' check (char_length(full_name) <= 200),
  role_id    text not null references public.roles (id) on update cascade on delete restrict,
  status     public.member_status not null default 'actif',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index members_role_id_idx on public.members (role_id);

create table public.invitations (
  id          uuid primary key default gen_random_uuid(),
  email       text not null check (
                email = lower(email)
                and char_length(email) <= 254
                and email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  role_id     text not null references public.roles (id) on update cascade on delete restrict,
  invited_by  uuid not null references public.members (id) on delete restrict,
  -- Seule l'empreinte SHA-256 du jeton est stockée, jamais le jeton lui-même.
  token_hash  text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  expires_at  timestamptz not null,
  accepted_at timestamptz,
  revoked_at  timestamptz,
  created_at  timestamptz not null default now(),
  check (expires_at > created_at and expires_at <= created_at + interval '7 days'),
  check (accepted_at is null or revoked_at is null)
);
create index invitations_email_idx on public.invitations (email);
create index invitations_invited_by_idx on public.invitations (invited_by);

-- -------------------------------------------------------------------------------------
-- Fonctions d'aide (schéma privé, SECURITY DEFINER, search_path vide)
-- -------------------------------------------------------------------------------------

-- Rôle du membre connecté, ou NULL s'il n'est pas actif ou s'il lui manque la double vérification.
create function private.current_role_id()
returns text
language sql stable security definer set search_path = ''
as $$
  select m.role_id
  from public.members m
  join public.roles r on r.id = m.role_id
  where m.id = (select auth.uid())
    and m.status = 'actif'
    and (not r.mfa_required or coalesce((select auth.jwt() ->> 'aal'), '') = 'aal2');
$$;

create function private.is_active_member()
returns boolean
language sql stable security definer set search_path = ''
as $$ select private.current_role_id() is not null; $$;

create function private.space_access(p_space_id text)
returns public.access_level
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    (select p.access
       from public.role_space_permissions p
       join public.spaces s on s.id = p.space_id and s.archived_at is null
      where p.role_id = private.current_role_id() and p.space_id = p_space_id),
    'aucun'::public.access_level);
$$;

create function private.sub_space_access(p_sub_space_id text)
returns public.access_level
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    (select case
              when ss.archived_at is not null then 'aucun'::public.access_level
              else coalesce(
                (select p.access from public.role_sub_space_permissions p
                  where p.role_id = private.current_role_id() and p.sub_space_id = ss.id),
                private.space_access(ss.space_id))
            end
       from public.sub_spaces ss
      where ss.id = p_sub_space_id),
    'aucun'::public.access_level);
$$;

create function private.can_read(p_space_id text)
returns boolean
language sql stable security definer set search_path = ''
as $$ select private.space_access(p_space_id) in ('lecture', 'limite', 'total'); $$;

create function private.can_write(p_space_id text)
returns boolean
language sql stable security definer set search_path = ''
as $$ select private.space_access(p_space_id) in ('limite', 'total'); $$;

-- Administrateur = accès total à l'espace Administration (piloté par les données).
create function private.is_admin()
returns boolean
language sql stable security definer set search_path = ''
as $$ select private.space_access('administration') = 'total'; $$;

revoke all on all functions in schema private from public;
grant execute on all functions in schema private to authenticated;

-- -------------------------------------------------------------------------------------
-- Gardes sur les membres
-- -------------------------------------------------------------------------------------
create function private.members_guard()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.id <> old.id then
    raise exception 'L''identifiant d''un membre ne peut pas changer.' using errcode = '42501';
  end if;

  -- Personne ne modifie son propre rôle ou son propre statut (anti auto-promotion).
  if new.id = (select auth.uid())
     and (new.role_id is distinct from old.role_id or new.status is distinct from old.status) then
    raise exception 'Vous ne pouvez pas modifier votre propre rôle ou statut.' using errcode = '42501';
  end if;

  -- Il reste toujours au moins un administrateur actif.
  if old.role_id = 'administrateur' and old.status = 'actif'
     and (new.role_id <> 'administrateur' or new.status <> 'actif')
     and not exists (
       select 1 from public.members m
        where m.role_id = 'administrateur' and m.status = 'actif' and m.id <> old.id) then
    raise exception 'Impossible : il doit rester au moins un administrateur actif.' using errcode = '23514';
  end if;

  new.updated_at := now();
  return new;
end;
$$;

create trigger members_guard
before update on public.members
for each row execute function private.members_guard();

-- -------------------------------------------------------------------------------------
-- RLS
-- -------------------------------------------------------------------------------------
alter table public.roles                      enable row level security;
alter table public.spaces                     enable row level security;
alter table public.sub_spaces                 enable row level security;
alter table public.role_space_permissions     enable row level security;
alter table public.role_sub_space_permissions enable row level security;
alter table public.members                    enable row level security;
alter table public.invitations                enable row level security;

-- Tables de référence : lisibles par tout membre actif, modifiables par l'administrateur.
create policy roles_select on public.roles for select to authenticated using (private.is_active_member());
create policy roles_update on public.roles for update to authenticated using (private.is_admin()) with check (private.is_admin());

create policy spaces_select on public.spaces for select to authenticated using (private.is_active_member());
create policy spaces_insert on public.spaces for insert to authenticated with check (private.is_admin());
create policy spaces_update on public.spaces for update to authenticated using (private.is_admin()) with check (private.is_admin());

create policy sub_spaces_select on public.sub_spaces for select to authenticated using (private.is_active_member());
create policy sub_spaces_insert on public.sub_spaces for insert to authenticated with check (private.is_admin());
create policy sub_spaces_update on public.sub_spaces for update to authenticated using (private.is_admin()) with check (private.is_admin());

create policy rsp_select on public.role_space_permissions for select to authenticated using (private.is_active_member());
create policy rsp_insert on public.role_space_permissions for insert to authenticated with check (private.is_admin());
create policy rsp_update on public.role_space_permissions for update to authenticated using (private.is_admin()) with check (private.is_admin());

create policy rssp_select on public.role_sub_space_permissions for select to authenticated using (private.is_active_member());
create policy rssp_insert on public.role_sub_space_permissions for insert to authenticated with check (private.is_admin());
create policy rssp_update on public.role_sub_space_permissions for update to authenticated using (private.is_admin()) with check (private.is_admin());

-- Membres : chacun voit sa propre fiche (même suspendu, pour comprendre son statut) ;
-- l'administrateur voit et gère tout le monde.
create policy members_select on public.members for select to authenticated
  using (id = (select auth.uid()) or private.is_admin());
create policy members_insert on public.members for insert to authenticated
  with check (private.is_admin());
create policy members_update on public.members for update to authenticated
  using (private.is_admin()) with check (private.is_admin());

-- Invitations : administrateur uniquement ; l'auteur enregistré est toujours la personne connectée.
create policy invitations_select on public.invitations for select to authenticated
  using (private.is_admin());
create policy invitations_insert on public.invitations for insert to authenticated
  with check (private.is_admin() and invited_by = (select auth.uid()));
create policy invitations_update on public.invitations for update to authenticated
  using (private.is_admin()) with check (private.is_admin());

-- -------------------------------------------------------------------------------------
-- Privilèges : rien pour anon, le strict nécessaire pour authenticated, jamais DELETE.
-- -------------------------------------------------------------------------------------
revoke all on public.roles, public.spaces, public.sub_spaces, public.role_space_permissions,
              public.role_sub_space_permissions, public.members, public.invitations
  from anon, authenticated, service_role;

grant select, update on public.roles to authenticated;
grant select, insert, update on public.spaces, public.sub_spaces,
                                public.role_space_permissions, public.role_sub_space_permissions,
                                public.members, public.invitations
  to authenticated;

-- service_role (serveur uniquement, tâches système listées) : pas de DELETE non plus.
grant select, insert, update on public.roles, public.spaces, public.sub_spaces,
                                public.role_space_permissions, public.role_sub_space_permissions,
                                public.members, public.invitations
  to service_role;

-- =====================================================================================
-- Données de référence (validées le 2026-11-30, voir docs/espaces.md)
-- =====================================================================================
insert into public.roles (id, name, description, mfa_required, agent_access, position) values
  ('administrateur',  'Administrateur',          'Responsable du système : tout, y compris membres et intégrations', true,  'total',   1),
  ('resp_commercial', 'Responsable commercial',  'Pilote prospection, ventes, rendez-vous ; approuve les actions commerciales', true, 'total', 2),
  ('commercial',      'Commercial',              'Voit et travaille ses propres prospects et rendez-vous', false, 'limite', 3),
  ('support',         'Support',                 'Gère les clients et les demandes', false, 'limite', 4),
  ('finance',         'Finance',                 'Facturation, impayés, rapports financiers', true, 'limite', 5),
  ('technique',       'Technique',               'Suit les erreurs, le code et les tâches techniques', false, 'limite', 6),
  ('observateur',     'Observateur',             'Consulte sans rien modifier (partenaire, stagiaire, conseiller)', false, 'lecture', 7);

insert into public.spaces (id, name, position) values
  ('tableau_de_bord',       'Tableau de bord',          1),
  ('prospection',           'Prospection',              2),
  ('ventes_crm',            'Ventes et CRM',            3),
  ('clients_support',       'Clients et support',       4),
  ('reunions_agenda',       'Réunions et agenda',       5),
  ('facturation',           'Facturation',              6),
  ('equipe_taches',         'Équipe et tâches',         7),
  ('documents',             'Documents',                8),
  ('marketing',             'Marketing',                9),
  ('technique',             'Technique',               10),
  ('approbations',          'Approbations',            11),
  ('notifications_journal', 'Notifications et journal',12),
  ('administration',        'Administration',          13);

insert into public.sub_spaces (id, space_id, name, position) values
  ('tdb_vue_generale',       'tableau_de_bord', 'Vue générale', 1),
  ('tdb_objectifs',          'tableau_de_bord', 'Objectifs et trajectoire', 2),
  ('tdb_alertes',            'tableau_de_bord', 'Alertes', 3),
  ('tdb_activite_trix',      'tableau_de_bord', 'Activité de TRIX en direct', 4),
  ('tdb_comparaison',        'tableau_de_bord', 'Comparaison de périodes', 5),
  ('tdb_projection',         'tableau_de_bord', 'Mode projection', 6),
  ('pro_prospects',          'prospection', 'Prospects', 1),
  ('pro_import',             'prospection', 'Import et qualification', 2),
  ('pro_score',              'prospection', 'Score des prospects', 3),
  ('pro_sequences',          'prospection', 'Séquences de relance', 4),
  ('pro_segments',           'prospection', 'Segments et listes', 5),
  ('pro_carte_chaleur',      'prospection', 'Carte de chaleur', 6),
  ('crm_contacts',           'ventes_crm', 'Contacts', 1),
  ('crm_entreprises',        'ventes_crm', 'Entreprises', 2),
  ('crm_opportunites',       'ventes_crm', 'Opportunités', 3),
  ('crm_devis',              'ventes_crm', 'Devis et propositions', 4),
  ('crm_catalogue',          'ventes_crm', 'Catalogue produits et tarifs', 5),
  ('crm_activites',          'ventes_crm', 'Activités et historique', 6),
  ('crm_previsions',         'ventes_crm', 'Prévisions', 7),
  ('sup_fiches_clients',     'clients_support', 'Fiches clients', 1),
  ('sup_tickets',            'clients_support', 'Tickets', 2),
  ('sup_base_connaissances', 'clients_support', 'Base de connaissances', 3),
  ('sup_reponses',           'clients_support', 'Réponses préparées', 4),
  ('sup_sante_client',       'clients_support', 'Santé client', 5),
  ('sup_satisfaction',       'clients_support', 'Satisfaction', 6),
  ('reu_calendrier',         'reunions_agenda', 'Calendrier', 1),
  ('reu_prise_rdv',          'reunions_agenda', 'Prise de rendez-vous', 2),
  ('reu_comptes_rendus',     'reunions_agenda', 'Comptes rendus', 3),
  ('reu_rappels',            'reunions_agenda', 'Rappels', 4),
  ('fac_factures',           'facturation', 'Factures', 1),
  ('fac_paiements',          'facturation', 'Paiements reçus', 2),
  ('fac_impayes',            'facturation', 'Impayés et relances', 3),
  ('fac_mobile_money',       'facturation', 'Mobile Money (FedaPay)', 4),
  ('fac_rapports',           'facturation', 'Rapports financiers', 5),
  ('equ_mes_taches',         'equipe_taches', 'Mes tâches', 1),
  ('equ_taches_equipe',      'equipe_taches', 'Tâches de l''équipe', 2),
  ('equ_kanban',             'equipe_taches', 'Tableaux kanban', 3),
  ('equ_performance',        'equipe_taches', 'Performance par membre', 4),
  ('doc_bibliotheque',       'documents', 'Bibliothèque', 1),
  ('doc_modeles',            'documents', 'Modèles', 2),
  ('doc_generes',            'documents', 'Documents générés par TRIX', 3),
  ('doc_resumes',            'documents', 'Résumés', 4),
  ('mkt_calendrier',         'marketing', 'Calendrier éditorial', 1),
  ('mkt_reseaux',            'marketing', 'Réseaux sociaux', 2),
  ('mkt_campagnes',          'marketing', 'Campagnes e-mail', 3),
  ('mkt_statistiques',       'marketing', 'Statistiques', 4),
  ('tec_erreurs',            'technique', 'Erreurs', 1),
  ('tec_code',               'technique', 'Code et dépôts', 2),
  ('tec_taches_dev',         'technique', 'Tâches de développement', 3),
  ('tec_etat_services',      'technique', 'État des services', 4),
  ('app_en_attente',         'approbations', 'En attente', 1),
  ('app_mes_decisions',      'approbations', 'Mes décisions', 2),
  ('app_historique',         'approbations', 'Historique', 3),
  ('app_expirees',           'approbations', 'Expirées', 4),
  ('app_regles',             'approbations', 'Règles d''approbation', 5),
  ('noj_notifications',      'notifications_journal', 'Centre des notifications', 1),
  ('noj_journal_audit',      'notifications_journal', 'Journal d''audit', 2),
  ('noj_activite_trix',      'notifications_journal', 'Activité de TRIX', 3),
  ('noj_preferences',        'notifications_journal', 'Mes préférences', 4),
  ('adm_membres',            'administration', 'Membres et invitations', 1),
  ('adm_roles',              'administration', 'Rôles et droits', 2),
  ('adm_connexions',         'administration', 'Connexions aux outils', 3),
  ('adm_reglages_trix',      'administration', 'Réglages de TRIX', 4),
  ('adm_securite',           'administration', 'Sécurité', 5),
  ('adm_entreprise',         'administration', 'Paramètres de l''entreprise', 6);

-- Matrice des droits (section 7 du dossier). Ordre des colonnes :
-- administrateur, resp_commercial, commercial, support, finance, technique, observateur
insert into public.role_space_permissions (role_id, space_id, access)
select r.role_id, m.space_id, (m.levels[r.ord])::public.access_level
from (values
  ('tableau_de_bord',       array['total','total','limite','limite','limite','limite','lecture']),
  ('prospection',           array['total','total','limite','aucun','aucun','aucun','lecture']),
  ('ventes_crm',            array['total','total','limite','lecture','lecture','aucun','lecture']),
  ('clients_support',       array['total','total','lecture','total','lecture','aucun','lecture']),
  ('reunions_agenda',       array['total','total','limite','limite','limite','limite','lecture']),
  ('facturation',           array['total','lecture','aucun','aucun','total','aucun','aucun']),
  ('equipe_taches',         array['total','total','limite','limite','limite','limite','lecture']),
  ('documents',             array['total','total','limite','limite','limite','limite','lecture']),
  ('marketing',             array['total','total','aucun','aucun','aucun','aucun','lecture']),
  ('technique',             array['total','aucun','aucun','aucun','aucun','total','lecture']),
  ('approbations',          array['total','limite','aucun','aucun','limite','limite','aucun']),
  ('notifications_journal', array['total','limite','limite','limite','limite','limite','lecture']),
  ('administration',        array['total','aucun','aucun','aucun','aucun','aucun','aucun'])
) as m (space_id, levels)
cross join (values
  ('administrateur', 1), ('resp_commercial', 2), ('commercial', 3), ('support', 4),
  ('finance', 5), ('technique', 6), ('observateur', 7)
) as r (role_id, ord);

-- Exception : le Journal d'audit (Administrateur total, Resp. commercial lecture, les autres rien).
insert into public.role_sub_space_permissions (role_id, sub_space_id, access) values
  ('administrateur',  'noj_journal_audit', 'total'),
  ('resp_commercial', 'noj_journal_audit', 'lecture'),
  ('commercial',      'noj_journal_audit', 'aucun'),
  ('support',         'noj_journal_audit', 'aucun'),
  ('finance',         'noj_journal_audit', 'aucun'),
  ('technique',       'noj_journal_audit', 'aucun'),
  ('observateur',     'noj_journal_audit', 'aucun');
