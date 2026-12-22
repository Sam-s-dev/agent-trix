-- Tests : prévision pondérée calculée avec les droits du membre, tranches, catégories, calibration.
begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

insert into auth.users (id, email) values
  ('c7000000-0000-0000-0000-0000000000c1', 'com1@pv.test'),
  ('c7000000-0000-0000-0000-0000000000c2', 'com2@pv.test'),
  ('c7000000-0000-0000-0000-0000000000a1', 'adm@pv.test'),
  ('c7000000-0000-0000-0000-0000000000e1', 'tech@pv.test');
insert into public.members (id, email, full_name, role_id) values
  ('c7000000-0000-0000-0000-0000000000c1', 'com1@pv.test', 'Kadiatou Bah', 'commercial'),
  ('c7000000-0000-0000-0000-0000000000c2', 'com2@pv.test', 'Sékou Condé', 'commercial'),
  ('c7000000-0000-0000-0000-0000000000a1', 'adm@pv.test', 'Adm', 'administrateur'),
  ('c7000000-0000-0000-0000-0000000000e1', 'tech@pv.test', 'Tech', 'technique');
insert into public.products (id, name, position, code) values ('produit_pvtest', 'Produit PV', 94, 'PVT');
insert into public.companies (id, name, owner_id, created_by) values
  ('c7010000-0000-0000-0000-000000000001', 'Prévision SA', 'c7000000-0000-0000-0000-0000000000c1', 'c7000000-0000-0000-0000-0000000000c1');

-- com1 : 4 ouvertes (ce mois 80 %, mois prochain étape démo 40 %, en retard, sans date), 3 gagnées, 2 perdues.
insert into public.deals (id, title, company_id, product_id, stage_id, amount_gnf, probability, expected_close_date, owner_id, created_by) values
  ('c7020000-0000-0000-0000-000000000001', 'Ce mois', 'c7010000-0000-0000-0000-000000000001', 'produit_pvtest', 'proposition', 1000000, 80,
   (date_trunc('month', current_date) + interval '1 month' - interval '1 day')::date, 'c7000000-0000-0000-0000-0000000000c1', 'c7000000-0000-0000-0000-0000000000c1'),
  ('c7020000-0000-0000-0000-000000000002', 'Mois prochain', 'c7010000-0000-0000-0000-000000000001', 'produit_pvtest', 'demo', 2000000, null,
   (date_trunc('month', current_date) + interval '1 month' + interval '5 days')::date, 'c7000000-0000-0000-0000-0000000000c1', 'c7000000-0000-0000-0000-0000000000c1'),
  ('c7020000-0000-0000-0000-000000000003', 'En retard', 'c7010000-0000-0000-0000-000000000001', 'produit_pvtest', 'contacte', 500000, null,
   current_date - 10, 'c7000000-0000-0000-0000-0000000000c1', 'c7000000-0000-0000-0000-0000000000c1'),
  ('c7020000-0000-0000-0000-000000000004', 'Sans date', 'c7010000-0000-0000-0000-000000000001', 'produit_pvtest', 'prospect', 0, null,
   null, 'c7000000-0000-0000-0000-0000000000c1', 'c7000000-0000-0000-0000-0000000000c1');
insert into public.deals (title, company_id, product_id, stage_id, amount_gnf, owner_id, created_by)
select 'Fermée ' || g, 'c7010000-0000-0000-0000-000000000001', 'produit_pvtest', case when g <= 3 then 'gagne' else 'perdu' end,
       100000, 'c7000000-0000-0000-0000-0000000000c1', 'c7000000-0000-0000-0000-0000000000c1'
  from generate_series(1, 5) g;
-- com2 : une ouverte, invisible pour com1.
insert into public.deals (title, company_id, product_id, stage_id, amount_gnf, owner_id, created_by) values
  ('De com2', 'c7010000-0000-0000-0000-000000000001', 'produit_pvtest', 'proposition', 9000000,
   'c7000000-0000-0000-0000-0000000000c2', 'c7000000-0000-0000-0000-0000000000c2');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- 1. Commercial : ses opportunités, pondération, tranches, catégories (9)
select pg_temp.se_connecter('c7000000-0000-0000-0000-0000000000c1');
select is((public.previsions_ventes(6, 'produit_pvtest') #>> '{total,nombre}')::int, 4, 'com1 : 4 ouvertes (pas celle de com2)');
-- 1 000 000 × 80 % + 2 000 000 × 40 % + 500 000 × 20 % + 0 = 1 700 000
select is((public.previsions_ventes(6, 'produit_pvtest') #>> '{total,pondere}')::bigint, 1700000::bigint,
          'pondéré : probabilité de l''opportunité ou de l''étape');
select is((select (x ->> 'pondere')::bigint from jsonb_array_elements(public.previsions_ventes(6, 'produit_pvtest') -> 'tranches') x
            where x ->> 'cle' = to_char(current_date, 'YYYY-MM')), 800000::bigint, 'tranche du mois en cours');
select is((select (x ->> 'pondere')::bigint from jsonb_array_elements(public.previsions_ventes(6, 'produit_pvtest') -> 'tranches') x
            where x ->> 'cle' = 'en_retard'), 100000::bigint, 'tranche en retard');
select is((select (x ->> 'nombre')::int from jsonb_array_elements(public.previsions_ventes(6, 'produit_pvtest') -> 'tranches') x
            where x ->> 'cle' = 'sans_date'), 1, 'tranche sans date');
select is((select (x ->> 'nombre')::int from jsonb_array_elements(public.previsions_ventes(1, 'produit_pvtest') -> 'tranches') x
            where x ->> 'cle' = 'plus_tard'), 1, 'horizon d''un mois : le mois prochain passe en « plus tard »');
select is((public.previsions_ventes(6, 'produit_pvtest') #>> '{categories,engage,pondere}')::bigint, 800000::bigint, 'engagé : ≥ 70 %');
select is((select count(*)::int from jsonb_array_elements(public.previsions_ventes(6, 'produit_pvtest') -> 'affaires') x
            where (x ->> 'a_fiabiliser')::boolean), 2, 'à fiabiliser : en retard et sans date/montant');
-- Calibration : 3 gagnées sur 5 = 60 % ; ajusté = brut ouvert 3 500 000 × 60 % = 2 100 000
select is((select (x ->> 'ajuste')::bigint from jsonb_array_elements(public.previsions_ventes(6, 'produit_pvtest') -> 'par_produit') x
            where x ->> 'produit_id' = 'produit_pvtest'), 2100000::bigint, 'ajusté au taux réel (60 %)');
reset role;

-- 2. Administration : toute l'équipe, noms, filtre par responsable (2)
select pg_temp.se_connecter('c7000000-0000-0000-0000-0000000000a1', 'aal2');
select ok(exists(select 1 from jsonb_array_elements(public.previsions_ventes(6, 'produit_pvtest') -> 'par_responsable') x
                  where x ->> 'responsable' = 'Sékou Condé'), 'admin : prévision par commercial avec le nom');
select is((public.previsions_ventes(6, 'produit_pvtest', 'c7000000-0000-0000-0000-0000000000c2') #>> '{total,nombre}')::int, 1,
          'filtre par responsable');
reset role;

-- 3. Accès et paramètres (3)
select pg_temp.se_connecter('c7000000-0000-0000-0000-0000000000e1');
select throws_ok($$select public.previsions_ventes()$$, '42501', null, 'technique : pas d''accès aux ventes');
reset role;
select pg_temp.se_connecter('c7000000-0000-0000-0000-0000000000c1');
select throws_ok($$select public.previsions_ventes(24)$$, '22023', null, 'horizon trop long : refusé');
reset role;
set role anon;
select throws_ok($$select public.previsions_ventes()$$, '42501', null, 'anonyme : pas d''exécution');
reset role;

select * from finish();
rollback;
