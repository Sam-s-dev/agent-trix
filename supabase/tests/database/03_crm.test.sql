-- Tests de l'étape 3 : CRM et ses règles RLS.
begin;
create extension if not exists pgtap with schema extensions;
select plan(39);

-- -------------------------------------------------------------------------------------
-- Données de test : deux commerciaux, un responsable, support, technique, observateur
-- -------------------------------------------------------------------------------------
insert into auth.users (id, email) values
  ('a1000000-0000-0000-0000-000000000001', 'com1@crm.test'),
  ('a2000000-0000-0000-0000-000000000002', 'com2@crm.test'),
  ('a3000000-0000-0000-0000-000000000003', 'resp@crm.test'),
  ('a4000000-0000-0000-0000-000000000004', 'support@crm.test'),
  ('a5000000-0000-0000-0000-000000000005', 'tech@crm.test'),
  ('a6000000-0000-0000-0000-000000000006', 'obs@crm.test');
insert into public.members (id, email, full_name, role_id) values
  ('a1000000-0000-0000-0000-000000000001', 'com1@crm.test',    'Com 1',   'commercial'),
  ('a2000000-0000-0000-0000-000000000002', 'com2@crm.test',    'Com 2',   'commercial'),
  ('a3000000-0000-0000-0000-000000000003', 'resp@crm.test',    'Resp',    'resp_commercial'),
  ('a4000000-0000-0000-0000-000000000004', 'support@crm.test', 'Support', 'support'),
  ('a5000000-0000-0000-0000-000000000005', 'tech@crm.test',    'Tech',    'technique'),
  ('a6000000-0000-0000-0000-000000000006', 'obs@crm.test',     'Obs',     'observateur');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- Le commercial 2 crée son entreprise, son contact et son opportunité.
select pg_temp.se_connecter('a2000000-0000-0000-0000-000000000002');
insert into public.companies (id, name, city) values ('c2000000-0000-0000-0000-000000000002', 'Pharmacie Test 2', 'Conakry');
insert into public.contacts (id, company_id, full_name, email) values
  ('d2000000-0000-0000-0000-000000000002', 'c2000000-0000-0000-0000-000000000002', 'Contact 2', 'contact2@crm.test');
insert into public.deals (id, title, contact_id, product_id, amount_gnf) values
  ('e2000000-0000-0000-0000-000000000002', 'Affaire 2', 'd2000000-0000-0000-0000-000000000002', 'ordivex', 5000000);
reset role;

-- -------------------------------------------------------------------------------------
-- 1. Référentiels (3)
-- -------------------------------------------------------------------------------------
select is((select count(*)::int from public.products
            where id in ('ordivex', 'smartschool', 'boutikflow', 'nma_restaurant', 'nobilis_x')),
          5, 'les 5 produits de départ existent');
select is((select count(*)::int from public.pipeline_stages
            where id in ('prospect', 'contacte', 'demo', 'proposition', 'gagne', 'perdu')),
          6, 'les 6 étapes de départ existent');
select is((select default_probability::int from public.pipeline_stages where id = 'demo'), 40, 'Démo : 40 %');

-- -------------------------------------------------------------------------------------
-- 2. Commercial 1 : isolé de son collègue (12)
-- -------------------------------------------------------------------------------------
select pg_temp.se_connecter('a1000000-0000-0000-0000-000000000001');
select lives_ok($$insert into public.companies (id, name, city) values ('c1000000-0000-0000-0000-000000000001', 'École Test 1', 'Kindia')$$,
                'commercial : crée une entreprise');
select lives_ok($$insert into public.contacts (id, company_id, full_name, phone) values
                  ('d1000000-0000-0000-0000-000000000001', 'c1000000-0000-0000-0000-000000000001', 'Contact 1', '+224620000001')$$,
                'commercial : crée un contact (il en devient responsable)');
select lives_ok($$insert into public.deals (id, title, contact_id, product_id, stage_id, amount_gnf) values
                  ('e1000000-0000-0000-0000-000000000001', 'Affaire 1', 'd1000000-0000-0000-0000-000000000001', 'smartschool', 'demo', 10000000)$$,
                'commercial : crée une opportunité');
select ok((select count(*) = 1 from public.companies where id = 'c2000000-0000-0000-0000-000000000002'),
          'commercial : voit les entreprises de ses collègues (anti-doublons)');
select is((select count(*)::int from public.contacts where id = 'd2000000-0000-0000-0000-000000000002'), 0,
          'commercial : ne voit PAS les contacts d''un collègue');
select is((select count(*)::int from public.deals where id = 'e2000000-0000-0000-0000-000000000002'), 0,
          'commercial : ne voit PAS les opportunités d''un collègue');
select throws_ok($$insert into public.contacts (full_name, owner_id) values ('Pour un autre', 'a2000000-0000-0000-0000-000000000002')$$,
                 '42501', null, 'commercial : ne crée pas un contact au nom d''un autre');
select throws_ok($$update public.contacts set owner_id = 'a2000000-0000-0000-0000-000000000002' where id = 'd1000000-0000-0000-0000-000000000001'$$,
                 '42501', null, 'commercial : la réattribution est refusée');
select is((select owner_id::text from public.contacts where id = 'd1000000-0000-0000-0000-000000000001'),
          'a1000000-0000-0000-0000-000000000001', 'commercial : ne peut pas réattribuer son contact');
update public.contacts set full_name = 'Piraté' where id = 'd2000000-0000-0000-0000-000000000002';
select throws_ok($$insert into public.deals (title, contact_id, product_id) values ('Vol', 'd2000000-0000-0000-0000-000000000002', 'ordivex')$$,
                 '42501', null, 'commercial : ne rattache pas une opportunité au contact d''un autre');
select throws_ok($$insert into public.activities (type, subject, deal_id) values ('note', 'Intrusion', 'e2000000-0000-0000-0000-000000000002')$$,
                 '42501', null, 'commercial : n''ajoute pas d''activité sur l''opportunité d''un autre');
select lives_ok($$insert into public.activities (type, subject, deal_id) values ('appel', 'Premier appel', 'e1000000-0000-0000-0000-000000000001')$$,
                'commercial : note une activité sur sa propre opportunité');
select is((select sum(nombre)::int from public.pipeline), 1, 'pipeline du commercial : seulement ses opportunités');
reset role;
select is((select full_name from public.contacts where id = 'd2000000-0000-0000-0000-000000000002'), 'Contact 2',
          'le contact du collègue n''a pas été modifié');

-- -------------------------------------------------------------------------------------
-- 3. Historique et suppression (3)
-- -------------------------------------------------------------------------------------
select pg_temp.se_connecter('a1000000-0000-0000-0000-000000000001');
select throws_ok($$update public.activities set subject = 'Réécrit'$$, '42501', null, 'l''historique des activités ne se modifie pas');
select throws_ok($$delete from public.contacts where id = 'd1000000-0000-0000-0000-000000000001'$$, '42501', null, 'pas de suppression définitive d''un contact');
select throws_ok($$insert into public.activities (type, subject, contact_id, actor) values ('email', 'Faux TRIX', 'd1000000-0000-0000-0000-000000000001', 'trix')$$,
                 '42501', null, 'un membre ne peut pas se faire passer pour TRIX');
reset role;

-- -------------------------------------------------------------------------------------
-- 4. Règles de données (6)
-- -------------------------------------------------------------------------------------
select pg_temp.se_connecter('a1000000-0000-0000-0000-000000000001');
select throws_ok($$insert into public.contacts (full_name, consent) values ('Sans preuve', 'oui')$$,
                 '23514', null, 'consentement « oui » sans source refusé');
select lives_ok($$insert into public.contacts (id, full_name, consent, consent_source) values
                  ('d1100000-0000-0000-0000-000000000011', 'Avec preuve', 'oui', 'Formulaire salon 2026')$$,
                'consentement « oui » avec source accepté');
select isnt((select consent_at from public.contacts where id = 'd1100000-0000-0000-0000-000000000011'), null,
            'la date du consentement est posée par la base');
select throws_ok($$insert into public.contacts (full_name, email) values ('Doublon', 'contact2@crm.test')$$,
                 '23505', null, 'doublon d''e-mail refusé (même chez un collègue)');
select throws_ok($$insert into public.deals (title, contact_id, product_id, amount_gnf) values ('Négatif', 'd1000000-0000-0000-0000-000000000001', 'ordivex', -1)$$,
                 '23514', null, 'montant négatif refusé');
update public.deals set stage_id = 'gagne' where id = 'e1000000-0000-0000-0000-000000000001';
select isnt((select closed_at from public.deals where id = 'e1000000-0000-0000-0000-000000000001'), null,
            'opportunité gagnée : date de clôture posée automatiquement');
reset role;

-- -------------------------------------------------------------------------------------
-- 5. Responsable commercial (3)
-- -------------------------------------------------------------------------------------
select pg_temp.se_connecter('a3000000-0000-0000-0000-000000000003', 'aal2');
select ok((select count(*) = 2 from public.deals where id in ('e1000000-0000-0000-0000-000000000001', 'e2000000-0000-0000-0000-000000000002')),
          'responsable : voit les opportunités de toute l''équipe');
select lives_ok($$update public.contacts set owner_id = 'a1000000-0000-0000-0000-000000000001' where id = 'd2000000-0000-0000-0000-000000000002'$$,
                'responsable : réattribue un contact');
select is((select owner_id::text from public.contacts where id = 'd2000000-0000-0000-0000-000000000002'),
          'a1000000-0000-0000-0000-000000000001', 'réattribution effective');
reset role;

-- -------------------------------------------------------------------------------------
-- 6. Support (lecture), Technique (rien), Observateur (lecture) (7)
-- -------------------------------------------------------------------------------------
select pg_temp.se_connecter('a4000000-0000-0000-0000-000000000004');
select ok((select count(*) >= 2 from public.contacts where id in ('d1000000-0000-0000-0000-000000000001', 'd2000000-0000-0000-0000-000000000002')),
          'support : lit les contacts');
select throws_ok($$insert into public.contacts (full_name) values ('Support écrit')$$, '42501', null, 'support : ne crée pas de contact');
reset role;

select pg_temp.se_connecter('a5000000-0000-0000-0000-000000000005');
select is((select count(*)::int from public.companies), 0, 'technique : ne voit aucune entreprise');
select is((select count(*)::int from public.deals), 0, 'technique : ne voit aucune opportunité');
reset role;

select pg_temp.se_connecter('a6000000-0000-0000-0000-000000000006');
select ok((select count(*) >= 1 from public.deals where id = 'e2000000-0000-0000-0000-000000000002'), 'observateur : lit les opportunités');
select throws_ok($$insert into public.companies (name) values ('Obs écrit')$$, '42501', null, 'observateur : ne crée rien');
update public.deals set amount_gnf = 1 where id = 'e2000000-0000-0000-0000-000000000002';
reset role;
select is((select amount_gnf from public.deals where id = 'e2000000-0000-0000-0000-000000000002'), 5000000::bigint,
          'observateur : ne modifie rien');

-- -------------------------------------------------------------------------------------
-- 7. Prévision pondérée (3)
-- -------------------------------------------------------------------------------------
select is((select montant_pondere_gnf from public.pipeline where product_id = 'ordivex' and stage_id = 'prospect'),
          500000::bigint, 'prévision pondérée : 5 000 000 × 10 % = 500 000 GNF');
update public.deals set probability = 25 where id = 'e2000000-0000-0000-0000-000000000002';
select is((select montant_pondere_gnf from public.pipeline where product_id = 'ordivex' and stage_id = 'prospect'),
          1250000::bigint, 'probabilité propre à l''opportunité prise en compte');
select has_view('public', 'pipeline', 'la vue pipeline existe');

select * from finish();
rollback;
