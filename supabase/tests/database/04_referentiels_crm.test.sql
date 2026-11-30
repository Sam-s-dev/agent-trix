-- Tests : gestion des produits et des étapes (administrateur ou personne qui a le droit).
begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

insert into auth.users (id, email) values
  ('b1000000-0000-0000-0000-000000000001', 'resp@ref.test'),
  ('b2000000-0000-0000-0000-000000000002', 'com@ref.test'),
  ('b3000000-0000-0000-0000-000000000003', 'support@ref.test');
insert into public.members (id, email, full_name, role_id) values
  ('b1000000-0000-0000-0000-000000000001', 'resp@ref.test',    'Resp',    'resp_commercial'),
  ('b2000000-0000-0000-0000-000000000002', 'com@ref.test',     'Com',     'commercial'),
  ('b3000000-0000-0000-0000-000000000003', 'support@ref.test', 'Support', 'support');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- Une opportunité en cours à l'étape « démo ».
select pg_temp.se_connecter('b2000000-0000-0000-0000-000000000002');
insert into public.companies (id, name, city) values
  ('f1000000-0000-0000-0000-000000000001', 'Ref Test SARL', 'Labé');
insert into public.deals (id, title, company_id, product_id, stage_id) values
  ('f2000000-0000-0000-0000-000000000002', 'Affaire', 'f1000000-0000-0000-0000-000000000001', 'ordivex', 'demo');
reset role;

-- 1. Commercial : ne gère pas les référentiels (2)
select pg_temp.se_connecter('b2000000-0000-0000-0000-000000000002');
select throws_ok($$insert into public.products (id, name, position) values ('essai', 'Essai', 9)$$,
                 '42501', null, 'commercial : ne crée pas de produit');
update public.pipeline_stages set default_probability = 99 where id = 'demo';
reset role;
select is((select default_probability::int from public.pipeline_stages where id = 'demo'), 40,
          'commercial : ne modifie pas les étapes');

-- 2. Responsable commercial : ajoute, modifie, supprime (archive), restaure (6)
select pg_temp.se_connecter('b1000000-0000-0000-0000-000000000001', 'aal2');
select lives_ok($$insert into public.products (id, name, position) values ('pharmapro', 'PharmaPro', 6)$$,
                'responsable : ajoute un produit');
select lives_ok($$update public.products set name = 'PharmaPro+', position = 1 where id = 'pharmapro'$$,
                'responsable : renomme et réordonne un produit');
select lives_ok($$update public.products set archived_at = now() where id = 'pharmapro'$$,
                'responsable : supprime (archive) un produit');
select lives_ok($$insert into public.pipeline_stages (id, name, position, default_probability) values ('negociation', 'Négociation', 5, 75)$$,
                'responsable : ajoute une étape');
select throws_ok($$update public.pipeline_stages set archived_at = now() where id = 'demo'$$,
                 '23514', null, 'étape avec opportunités en cours : suppression refusée');
select throws_ok($$update public.pipeline_stages set archived_at = now() where id = 'gagne'$$,
                 '23514', null, 'la seule étape « gagnée » ne peut pas être supprimée');
reset role;

-- 3. Cohérence des opportunités (2)
select pg_temp.se_connecter('b2000000-0000-0000-0000-000000000002');
select throws_ok($$update public.deals set product_id = 'pharmapro' where id = 'f2000000-0000-0000-0000-000000000002'$$,
                 '23514', null, 'pas d''opportunité sur un produit supprimé');
select lives_ok($$update public.deals set stage_id = 'negociation' where id = 'f2000000-0000-0000-0000-000000000002'$$,
                'une opportunité peut aller vers une nouvelle étape');
reset role;

-- 4. Restauration et « personne qui a le droit » (4)
select pg_temp.se_connecter('b1000000-0000-0000-0000-000000000001', 'aal2');
select lives_ok($$update public.products set archived_at = null where id = 'pharmapro'$$,
                'responsable : restaure un produit supprimé');
reset role;

select pg_temp.se_connecter('b3000000-0000-0000-0000-000000000003');
select throws_ok($$insert into public.products (id, name, position) values ('support_x', 'Support X', 9)$$,
                 '42501', null, 'support : pas de droit sur le catalogue par défaut');
reset role;
-- L'administrateur accorde le droit « total » sur le Catalogue au rôle Support.
insert into public.role_sub_space_permissions (role_id, sub_space_id, access) values ('support', 'crm_catalogue', 'total');
select pg_temp.se_connecter('b3000000-0000-0000-0000-000000000003');
select lives_ok($$insert into public.products (id, name, position) values ('support_x', 'Support X', 9)$$,
                'droit accordé : le support gère maintenant le catalogue');
select throws_ok($$update public.products set id = 'autre' where id = 'support_x'$$,
                 '23514', null, 'l''identifiant d''un produit ne change pas');
reset role;

select * from finish();
rollback;
