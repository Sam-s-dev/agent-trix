-- Tests : projection des ventes calculée avec les droits du membre.
begin;
create extension if not exists pgtap with schema extensions;
select plan(9);

insert into auth.users (id, email) values
  ('c4000000-0000-0000-0000-0000000000c1', 'com1@pj.test'),
  ('c4000000-0000-0000-0000-0000000000c2', 'com2@pj.test'),
  ('c4000000-0000-0000-0000-0000000000a1', 'adm@pj.test');
insert into public.members (id, email, full_name, role_id) values
  ('c4000000-0000-0000-0000-0000000000c1', 'com1@pj.test', 'Com1', 'commercial'),
  ('c4000000-0000-0000-0000-0000000000c2', 'com2@pj.test', 'Com2', 'commercial'),
  ('c4000000-0000-0000-0000-0000000000a1', 'adm@pj.test', 'Adm', 'administrateur');
insert into public.products (id, name, position, code) values ('produit_pjtest', 'Produit PJ', 95, 'PJT');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;
create function pg_temp.mois(cle text) returns text language sql as $$
  select h ->> cle from jsonb_array_elements(public.projection_ventes() -> 'horizons') h where h ->> 'id' = 'mois';
$$;

insert into public.companies (id, name, owner_id, created_by) values
  ('c4010000-0000-0000-0000-000000000001', 'Projection SA', 'c4000000-0000-0000-0000-0000000000c1', 'c4000000-0000-0000-0000-0000000000c1');
-- com1 : une affaire gagnée aujourd'hui (4 M), une ouverte prévue aujourd'hui (10 M à 30 %) ;
-- com2 : une affaire gagnée (6 M).
insert into public.deals (id, title, company_id, product_id, stage_id, owner_id, created_by, amount_gnf, probability, expected_close_date) values
  ('c4020000-0000-0000-0000-000000000001', 'Gagnée', 'c4010000-0000-0000-0000-000000000001', 'produit_pjtest', 'prospect',
   'c4000000-0000-0000-0000-0000000000c1', 'c4000000-0000-0000-0000-0000000000c1', 4000000, null, null),
  ('c4020000-0000-0000-0000-000000000002', 'Ouverte', 'c4010000-0000-0000-0000-000000000001', 'produit_pjtest', 'prospect',
   'c4000000-0000-0000-0000-0000000000c1', 'c4000000-0000-0000-0000-0000000000c1', 10000000, 30, current_date),
  ('c4020000-0000-0000-0000-000000000003', 'Gagnée com2', 'c4010000-0000-0000-0000-000000000001', 'produit_pjtest', 'prospect',
   'c4000000-0000-0000-0000-0000000000c2', 'c4000000-0000-0000-0000-0000000000c2', 6000000, null, null);
update public.deals set stage_id = (select id from public.pipeline_stages where is_won limit 1)
 where id in ('c4020000-0000-0000-0000-000000000001', 'c4020000-0000-0000-0000-000000000003');

-- 1. Commercial : ses affaires seulement (5)
select pg_temp.se_connecter('c4000000-0000-0000-0000-0000000000c1');
select is(pg_temp.mois('realise')::bigint, 4000000::bigint, 'com1 : réalisé du mois (le sien)');
select is(pg_temp.mois('pipeline_pondere')::bigint, 3000000::bigint, 'com1 : pipeline pondéré 10 M × 30 %');
select is((public.projection_ventes() #>> '{historique,taux_transformation}')::int, 100, 'com1 : taux sur 180 jours');
select is(public.projection_ventes() -> 'reste_a_encaisser', 'null'::jsonb, 'com1 : pas de facturation');
select is(jsonb_array_length(public.projection_ventes() -> 'horizons'), 3, 'mois, trimestre, année');
reset role;

-- 2. Administration : toute l'entreprise (2)
select pg_temp.se_connecter('c4000000-0000-0000-0000-0000000000a1', 'aal2');
select is(pg_temp.mois('realise')::bigint, 10000000::bigint, 'admin : tout le réalisé du mois');
select ok(public.projection_ventes() -> 'reste_a_encaisser' <> 'null'::jsonb, 'admin : voit la trésorerie');
reset role;

-- 3. Accès (2)
select set_config('request.jwt.claims', '', true);
select throws_ok($$select public.projection_ventes()$$, '42501', null, 'non connecté : refusé');
set role anon;
select throws_ok($$select public.projection_ventes()$$, '42501', null, 'anonyme : pas d''exécution');
reset role;

select * from finish();
rollback;
