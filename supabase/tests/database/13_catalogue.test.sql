-- Tests : catalogue produits et tarifs (fiches, formules, droits, cohérence, journal).
begin;
create extension if not exists pgtap with schema extensions;
select plan(13);

insert into auth.users (id, email) values
  ('c1300000-0000-0000-0000-000000000001', 'resp@cat.test'),
  ('c1300000-0000-0000-0000-000000000002', 'com@cat.test');
insert into public.members (id, email, full_name, role_id) values
  ('c1300000-0000-0000-0000-000000000001', 'resp@cat.test', 'Resp', 'resp_commercial'),
  ('c1300000-0000-0000-0000-000000000002', 'com@cat.test',  'Com',  'commercial');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- 1. Le commercial lit mais ne modifie ni fiche ni prix (3)
select pg_temp.se_connecter('c1300000-0000-0000-0000-000000000002');
select ok((select count(*) from public.products) > 0, 'commercial : lit les produits');
select throws_ok($$insert into public.product_offers (product_id, name, prix_gnf, periodicite)
                   values ('ordivex', 'Pirate', 1, 'unique')$$,
                 '42501', null, 'commercial : ne crée pas de formule');
update public.products set resume = 'piraté' where id = 'ordivex';
reset role;
select isnt((select resume from public.products where id = 'ordivex'), 'piraté',
            'commercial : ne modifie pas une fiche');

-- 2. Le responsable gère fiches et formules (2)
select pg_temp.se_connecter('c1300000-0000-0000-0000-000000000001', 'aal2');
select lives_ok($$update public.products set code = 'TST', resume = 'Test',
                   avantages = '["Rapide"]', objections = '[{"objection":"Cher ?","reponse":"Échelonné."}]'
                   where id = 'ordivex'$$, 'responsable : modifie la fiche');
select lives_ok($$insert into public.product_offers
                   (id, product_id, name, prix_gnf, periodicite, acompte_type, acompte_valeur, solde_mois)
                   values ('c1300000-0000-0000-0000-0000000000f1', 'ordivex', 'Licence test', 7000000,
                           'unique', 'pourcentage', 45, 4)$$, 'responsable : crée une formule');

-- 3. Cohérence garantie par la base (6)
select throws_ok($$update public.products set avantages = '[1, 2]' where id = 'ordivex'$$,
                 '23514', null, 'avantages : textes uniquement');
select throws_ok($$update public.products set objections = '[{"objection":"x"}]' where id = 'ordivex'$$,
                 '23514', null, 'objection sans réponse refusée');
select throws_ok($$insert into public.product_offers (product_id, name, prix_gnf, periodicite, acompte_type, acompte_valeur)
                   values ('ordivex', 'Mauvaise', 100, 'unique', 'montant', 500)$$,
                 '23514', null, 'acompte supérieur au prix refusé');
select throws_ok($$insert into public.product_offers (product_id, name, prix_gnf, periodicite, solde_mois)
                   values ('ordivex', 'Sans acompte', 100, 'an', 3)$$,
                 '23514', null, 'mensualités sans acompte refusées');
select throws_ok($$update public.product_offers set product_id = 'boutikflow'
                   where id = 'c1300000-0000-0000-0000-0000000000f1'$$,
                 '23514', null, 'une formule ne change pas de produit');
select throws_ok($$delete from public.product_offers where id = 'c1300000-0000-0000-0000-0000000000f1'$$,
                 '42501', null, 'aucune suppression définitive');

-- 4. Un changement de prix est journalisé (1)
update public.product_offers set prix_gnf = 8000000 where id = 'c1300000-0000-0000-0000-0000000000f1';
reset role;
select ok(exists (select 1 from public.audit_log
                   where table_name = 'product_offers'
                     and record_id = 'c1300000-0000-0000-0000-0000000000f1'
                     and details -> 'prix_gnf' ->> 'apres' = '8000000'),
          'changement de prix journalisé');

-- 5. Pas d'accès anonyme (1)
set local role anon;
select throws_ok($$select * from public.product_offers$$, '42501', null, 'anonyme : aucun accès');
reset role;

select * from finish();
rollback;
