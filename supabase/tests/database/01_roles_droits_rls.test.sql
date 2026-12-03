-- Tests de l'étape 1 : rôles, espaces, droits et règles RLS.
-- Lancer : npm run db:test
begin;
create extension if not exists pgtap with schema extensions;
select plan(47);

-- -------------------------------------------------------------------------------------
-- Données de test
-- -------------------------------------------------------------------------------------
insert into auth.users (id, email) values
  ('11111111-1111-1111-1111-111111111111', 'admin@trillionx.test'),
  ('22222222-2222-2222-2222-222222222222', 'commercial1@trillionx.test'),
  ('33333333-3333-3333-3333-333333333333', 'commercial2@trillionx.test'),
  ('44444444-4444-4444-4444-444444444444', 'observateur@trillionx.test'),
  ('55555555-5555-5555-5555-555555555555', 'suspendu@trillionx.test'),
  ('66666666-6666-6666-6666-666666666666', 'finance@trillionx.test');

insert into public.members (id, email, full_name, role_id, status) values
  ('11111111-1111-1111-1111-111111111111', 'admin@trillionx.test',       'Admin',       'administrateur', 'actif'),
  ('22222222-2222-2222-2222-222222222222', 'commercial1@trillionx.test', 'Commercial 1','commercial',     'actif'),
  ('33333333-3333-3333-3333-333333333333', 'commercial2@trillionx.test', 'Commercial 2','commercial',     'actif'),
  ('44444444-4444-4444-4444-444444444444', 'observateur@trillionx.test', 'Observateur', 'observateur',    'actif'),
  ('55555555-5555-5555-5555-555555555555', 'suspendu@trillionx.test',    'Suspendu',    'support',        'suspendu'),
  ('66666666-6666-6666-6666-666666666666', 'finance@trillionx.test',     'Finance',     'finance',        'actif');

-- Simule la connexion d'un membre (jeton Supabase), avec ou sans double vérification.
create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- -------------------------------------------------------------------------------------
-- 1. Données de référence (9)
-- -------------------------------------------------------------------------------------
select is((select count(*)::int from public.roles), 7, '7 rôles');
select is((select count(*)::int from public.spaces), 13, '13 espaces');
select ok((select count(*)::int from public.sub_spaces) >= 65, 'au moins les 65 sous-espaces du dossier');
select is((select count(*)::int from public.spaces s
            where not exists (select 1 from public.sub_spaces ss where ss.space_id = s.id)),
          0, 'chaque espace a des sous-espaces');
select is((select count(*)::int from public.role_space_permissions), 91, 'matrice complète (7 rôles x 13 espaces)');
select is((select count(*)::int from public.role_space_permissions
            where role_id = 'administrateur' and access <> 'total'), 0, 'administrateur : total partout');
select is((select count(*)::int from public.role_space_permissions
            where role_id = 'observateur' and access in ('limite', 'total')), 0,
          'observateur : jamais de droit d''écriture (espaces)');
select is((select count(*)::int from public.role_sub_space_permissions
            where role_id = 'observateur' and access in ('limite', 'total')), 0,
          'observateur : jamais de droit d''écriture (sous-espaces)');
select is((select access::text from public.role_space_permissions
            where role_id = 'commercial' and space_id = 'facturation'), 'aucun',
          'matrice : commercial sans accès à la facturation');

-- -------------------------------------------------------------------------------------
-- 2. Garde-fous globaux, valables aussi pour les futures tables (3)
-- -------------------------------------------------------------------------------------
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity),
          0, 'RLS activée sur toutes les tables publiques');
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
            cross join (values ('anon'), ('authenticated'), ('service_role')) as r (role_name)
            where n.nspname = 'public' and c.relkind = 'r'
              and has_table_privilege(r.role_name, c.oid, 'DELETE')),
          0, 'aucun rôle n''a le droit DELETE (pas de suppression définitive)');
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relkind = 'r'
              and has_table_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, DELETE')),
          0, 'un visiteur non connecté (anon) n''a accès à aucune table');

-- -------------------------------------------------------------------------------------
-- 3. Visiteur non connecté (2)
-- -------------------------------------------------------------------------------------
set local role anon;
select throws_ok('select * from public.roles', '42501', null, 'anon ne lit pas les rôles');
select throws_ok('select * from public.members', '42501', null, 'anon ne lit pas les membres');
reset role;

-- -------------------------------------------------------------------------------------
-- 4. Commercial (11)
-- -------------------------------------------------------------------------------------
select pg_temp.se_connecter('22222222-2222-2222-2222-222222222222');
select is(private.space_access('facturation')::text, 'aucun', 'commercial : aucun accès à la facturation');
select is(private.can_read('facturation'), false, 'commercial : ne peut pas lire la facturation');
select is(private.space_access('prospection')::text, 'limite', 'commercial : prospection limitée à ses éléments');
select is((select count(*)::int from public.members), 1, 'commercial : ne voit que sa propre fiche');
select is((select count(*)::int from public.invitations), 0, 'commercial : ne voit aucune invitation');
select is((select count(*)::int from public.spaces), 13, 'commercial actif : lit la liste des espaces');
select throws_ok(
  $$insert into public.invitations (email, role_id, invited_by, token_hash, expires_at)
    values ('x@trillionx.test', 'administrateur', '22222222-2222-2222-2222-222222222222',
            repeat('a', 64), now() + interval '1 day')$$,
  '42501', null, 'commercial : ne peut pas inviter');
update public.members set role_id = 'administrateur' where id = '22222222-2222-2222-2222-222222222222';
select is((select role_id from public.members where id = '22222222-2222-2222-2222-222222222222'),
          'commercial', 'commercial : ne peut pas se promouvoir administrateur');
update public.role_space_permissions set access = 'total' where role_id = 'commercial' and space_id = 'facturation';
select is(private.space_access('facturation')::text, 'aucun', 'commercial : ne peut pas modifier la matrice des droits');
select is(private.sub_space_access('noj_journal_audit')::text, 'aucun', 'commercial : journal d''audit interdit');
select is(private.sub_space_access('noj_notifications')::text, 'limite', 'commercial : accède à ses notifications');
reset role;

-- -------------------------------------------------------------------------------------
-- 5. Observateur (3)
-- -------------------------------------------------------------------------------------
select pg_temp.se_connecter('44444444-4444-4444-4444-444444444444');
select is((select count(*)::int from public.spaces s where private.can_write(s.id)), 0,
          'observateur : ne peut écrire dans aucun espace');
select is(private.can_read('ventes_crm'), true, 'observateur : consulte le CRM');
select throws_ok($$insert into public.spaces (id, name, position) values ('essai', 'Essai', 99)$$,
                 '42501', null, 'observateur : ne peut pas créer d''espace');
reset role;

-- -------------------------------------------------------------------------------------
-- 6. Membre suspendu (3)
-- -------------------------------------------------------------------------------------
select pg_temp.se_connecter('55555555-5555-5555-5555-555555555555');
select is(private.is_active_member(), false, 'suspendu : n''est plus un membre actif');
select is((select count(*)::int from public.spaces), 0, 'suspendu : ne lit plus rien');
select is((select count(*)::int from public.members), 1, 'suspendu : voit seulement sa fiche (pour comprendre)');
reset role;

-- -------------------------------------------------------------------------------------
-- 7. Double vérification obligatoire pour les rôles sensibles (4)
-- -------------------------------------------------------------------------------------
select pg_temp.se_connecter('11111111-1111-1111-1111-111111111111', 'aal1');
select is(private.is_admin(), false, 'administrateur sans double vérification : aucun pouvoir');
select is((select count(*)::int from public.members), 1, 'administrateur sans double vérification : ne voit que sa fiche');
reset role;
select pg_temp.se_connecter('66666666-6666-6666-6666-666666666666', 'aal1');
select is(private.space_access('facturation')::text, 'aucun', 'finance sans double vérification : rien');
reset role;
select pg_temp.se_connecter('66666666-6666-6666-6666-666666666666', 'aal2');
select is(private.space_access('facturation')::text, 'total', 'finance avec double vérification : facturation');
reset role;

-- -------------------------------------------------------------------------------------
-- 8. Administrateur avec double vérification (11)
-- -------------------------------------------------------------------------------------
select pg_temp.se_connecter('11111111-1111-1111-1111-111111111111', 'aal2');
select is(private.is_admin(), true, 'administrateur vérifié : est administrateur');
select is((select count(*)::int from public.members
            where id::text ~ '^(1{8}|2{8}|3{8}|4{8}|5{8}|6{8})-'), 6,
          'administrateur : voit tous les membres (y compris ceux des autres)');
select lives_ok(
  $$insert into public.invitations (email, role_id, invited_by, token_hash, expires_at)
    values ('nouveau@trillionx.test', 'commercial', '11111111-1111-1111-1111-111111111111',
            repeat('b', 64), now() + interval '20 hours')$$,
  'administrateur : invite un membre');
select throws_ok(
  $$insert into public.invitations (email, role_id, invited_by, token_hash, expires_at)
    values ('autre@trillionx.test', 'commercial', '22222222-2222-2222-2222-222222222222',
            repeat('c', 64), now() + interval '20 hours')$$,
  '42501', null, 'invitation au nom d''un autre membre refusée');
select throws_ok(
  $$insert into public.invitations (email, role_id, invited_by, token_hash, expires_at)
    values ('long@trillionx.test', 'commercial', '11111111-1111-1111-1111-111111111111',
            repeat('d', 64), now() + interval '30 days')$$,
  '23514', null, 'invitation valable plus de 24 heures refusée');
select throws_ok(
  $$insert into public.invitations (email, role_id, invited_by, token_hash, expires_at)
    values ('clair@trillionx.test', 'commercial', '11111111-1111-1111-1111-111111111111',
            'jeton-en-clair', now() + interval '1 day')$$,
  '23514', null, 'jeton en clair refusé (seule une empreinte SHA-256 est acceptée)');
select lives_ok($$update public.members set role_id = 'support' where id = '33333333-3333-3333-3333-333333333333'$$,
                'administrateur : change le rôle d''un membre');
select throws_ok($$update public.members set role_id = 'commercial' where id = '11111111-1111-1111-1111-111111111111'$$,
                 '42501', null, 'administrateur : ne change pas son propre rôle');
select throws_ok(
  $$update public.role_space_permissions set access = 'lecture'
     where role_id = 'administrateur' and space_id = 'administration'$$,
  '23514', null, 'le rôle administrateur garde toujours un accès total');
select throws_ok($$delete from public.members where id = '33333333-3333-3333-3333-333333333333'$$,
                 '42501', null, 'suppression définitive d''un membre interdite');
select is(private.sub_space_access('noj_journal_audit')::text, 'total', 'administrateur : journal d''audit');
reset role;

-- -------------------------------------------------------------------------------------
-- 9. Il reste toujours un administrateur actif (1)
--    Exécuté sans identité (contexte système) : même là, la règle tient.
-- -------------------------------------------------------------------------------------
select set_config('request.jwt.claims', '', true);
-- Les autres administrateurs déjà présents dans la base locale sont suspendus le temps du test
-- (tout est annulé par le rollback final).
update public.members set status = 'suspendu'
 where role_id = 'administrateur' and status = 'actif'
   and id <> '11111111-1111-1111-1111-111111111111';
select throws_ok($$update public.members set status = 'suspendu' where id = '11111111-1111-1111-1111-111111111111'$$,
                 '23514', null, 'le dernier administrateur actif ne peut pas être suspendu');

select * from finish();
rollback;
