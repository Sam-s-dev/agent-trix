-- Tests : comparaison de deux périodes calculée avec les droits du membre.
begin;
create extension if not exists pgtap with schema extensions;
select plan(12);

insert into auth.users (id, email) values
  ('c3000000-0000-0000-0000-0000000000c1', 'com1@cp.test'),
  ('c3000000-0000-0000-0000-0000000000c2', 'com2@cp.test'),
  ('c3000000-0000-0000-0000-0000000000a1', 'adm@cp.test'),
  ('c3000000-0000-0000-0000-0000000000f1', 'fin@cp.test');
insert into public.members (id, email, full_name, role_id) values
  ('c3000000-0000-0000-0000-0000000000c1', 'com1@cp.test', 'Com1', 'commercial'),
  ('c3000000-0000-0000-0000-0000000000c2', 'com2@cp.test', 'Com2', 'commercial'),
  ('c3000000-0000-0000-0000-0000000000a1', 'adm@cp.test', 'Adm', 'administrateur'),
  ('c3000000-0000-0000-0000-0000000000f1', 'fin@cp.test', 'Fin', 'finance');
insert into public.products (id, name, position, code) values ('produit_cptest', 'Produit CP', 96, 'CPT');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;
-- Période A : du 1er au 31 mars 2026 ; période B : février 2026.
create function pg_temp.cmp() returns jsonb language sql as $$
  select public.comparer_periodes('2026-03-01', '2026-03-31', '2026-02-01', '2026-02-28');
$$;

insert into public.companies (id, name, owner_id, created_by) values
  ('c3010000-0000-0000-0000-000000000001', 'Compar SA', 'c3000000-0000-0000-0000-0000000000c1', 'c3000000-0000-0000-0000-0000000000c1');
-- com1 : 5 M gagnés en mars, 2 M gagnés en février, 1 perdue en mars ; com2 : 9 M gagnés en mars.
insert into public.deals (id, title, company_id, product_id, stage_id, owner_id, created_by, amount_gnf) values
  ('c3020000-0000-0000-0000-000000000001', 'Mars gagnée', 'c3010000-0000-0000-0000-000000000001', 'produit_cptest', 'prospect',
   'c3000000-0000-0000-0000-0000000000c1', 'c3000000-0000-0000-0000-0000000000c1', 5000000),
  ('c3020000-0000-0000-0000-000000000002', 'Février gagnée', 'c3010000-0000-0000-0000-000000000001', 'produit_cptest', 'prospect',
   'c3000000-0000-0000-0000-0000000000c1', 'c3000000-0000-0000-0000-0000000000c1', 2000000),
  ('c3020000-0000-0000-0000-000000000003', 'Mars perdue', 'c3010000-0000-0000-0000-000000000001', 'produit_cptest', 'prospect',
   'c3000000-0000-0000-0000-0000000000c1', 'c3000000-0000-0000-0000-0000000000c1', 4000000),
  ('c3020000-0000-0000-0000-000000000004', 'Mars com2', 'c3010000-0000-0000-0000-000000000001', 'produit_cptest', 'prospect',
   'c3000000-0000-0000-0000-0000000000c2', 'c3000000-0000-0000-0000-0000000000c2', 9000000);
update public.deals set stage_id = (select id from public.pipeline_stages where is_won limit 1)
 where id in ('c3020000-0000-0000-0000-000000000001', 'c3020000-0000-0000-0000-000000000002', 'c3020000-0000-0000-0000-000000000004');
update public.deals set stage_id = (select id from public.pipeline_stages where is_lost limit 1)
 where id = 'c3020000-0000-0000-0000-000000000003';
-- Dates de conclusion fixées (le déclencheur garde la première date).
alter table public.deals disable trigger user;
update public.deals set closed_at = '2026-03-10' where id in ('c3020000-0000-0000-0000-000000000001', 'c3020000-0000-0000-0000-000000000003', 'c3020000-0000-0000-0000-000000000004');
update public.deals set closed_at = '2026-02-15' where id = 'c3020000-0000-0000-0000-000000000002';
alter table public.deals enable trigger user;

-- 1. Commercial : ses affaires seulement (6)
select pg_temp.se_connecter('c3000000-0000-0000-0000-0000000000c1');
select is((pg_temp.cmp() #>> '{ventes,a,gagne_montant}')::bigint, 5000000::bigint, 'com1 : ventes gagnées en mars (les siennes)');
select is((pg_temp.cmp() #>> '{ventes,b,gagne_montant}')::bigint, 2000000::bigint, 'com1 : ventes gagnées en février');
select is((pg_temp.cmp() #>> '{ventes,a,taux_transformation}')::int, 50, 'com1 : 1 gagnée sur 2 conclues = 50 %');
select is((pg_temp.cmp() #>> '{ventes,a,perdu_nombre}')::int, 1, 'com1 : une affaire perdue en mars');
select is(pg_temp.cmp() -> 'facturation', 'null'::jsonb, 'com1 : pas de facturation');
select is((select (p ->> 'a')::bigint from jsonb_array_elements(pg_temp.cmp() -> 'par_produit') p
            where p ->> 'produit' = 'produit_cptest'), 5000000::bigint, 'com1 : détail par produit');
reset role;

-- 2. Administration : toute l'entreprise, courbe cumulée (3)
select pg_temp.se_connecter('c3000000-0000-0000-0000-0000000000a1', 'aal2');
select is((pg_temp.cmp() #>> '{ventes,a,gagne_montant}')::bigint, 14000000::bigint, 'admin : toutes les ventes de mars');
select is((select (pt ->> 'a')::bigint from jsonb_array_elements(pg_temp.cmp() #> '{courbe,points}') pt
            order by (pt ->> 'jour')::int desc limit 1), 14000000::bigint, 'courbe : le dernier point = total de la période');
select ok(pg_temp.cmp() -> 'facturation' <> 'null'::jsonb, 'admin : voit la facturation');
reset role;

-- 3. Validation et accès (3)
select pg_temp.se_connecter('c3000000-0000-0000-0000-0000000000a1', 'aal2');
select throws_ok($$select public.comparer_periodes('2026-03-31', '2026-03-01', '2026-02-01', '2026-02-28')$$,
                 '22023', null, 'fin avant le début : refusé');
reset role;
select set_config('request.jwt.claims', '', true);
select throws_ok($$select public.comparer_periodes('2026-03-01', '2026-03-31', '2026-02-01', '2026-02-28')$$,
                 '42501', null, 'non connecté : refusé');
set role anon;
select throws_ok($$select public.comparer_periodes('2026-03-01', '2026-03-31', '2026-02-01', '2026-02-28')$$,
                 '42501', null, 'anonyme : pas d''exécution');
reset role;

select * from finish();
rollback;
