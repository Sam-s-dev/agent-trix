-- Tests : alertes calculées avec les droits du membre (chacun ne voit que ce que son rôle permet),
-- ordre par gravité, pause de TRIX.
begin;
create extension if not exists pgtap with schema extensions;
select plan(10);

insert into auth.users (id, email) values
  ('c2000000-0000-0000-0000-0000000000c1', 'com1@al.test'),
  ('c2000000-0000-0000-0000-0000000000c2', 'com2@al.test'),
  ('c2000000-0000-0000-0000-0000000000f1', 'fin1@al.test'),
  ('c2000000-0000-0000-0000-0000000000f2', 'fin2@al.test'),
  ('c2000000-0000-0000-0000-0000000000e1', 'tech@al.test');
insert into public.members (id, email, full_name, role_id) values
  ('c2000000-0000-0000-0000-0000000000c1', 'com1@al.test', 'Com1', 'commercial'),
  ('c2000000-0000-0000-0000-0000000000c2', 'com2@al.test', 'Com2', 'commercial'),
  ('c2000000-0000-0000-0000-0000000000f1', 'fin1@al.test', 'Fin1', 'finance'),
  ('c2000000-0000-0000-0000-0000000000f2', 'fin2@al.test', 'Fin2', 'finance'),
  ('c2000000-0000-0000-0000-0000000000e1', 'tech@al.test', 'Tech', 'technique');
insert into public.products (id, name, position, code) values ('produit_altest', 'Produit AL', 97, 'ALT');
insert into public.product_offers (id, product_id, name, prix_gnf, periodicite)
values ('c2000000-0000-0000-0000-0000000000a0', 'produit_altest', 'Licence', 2000000, 'unique');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;
create function pg_temp.cles() returns text[] language sql as $$
  select coalesce(array_agg(e ->> 'cle'), '{}') from jsonb_array_elements(public.mes_alertes()) e;
$$;

-- Une affaire de com1 dont la date de signature est passée.
insert into public.companies (id, name, owner_id, created_by) values
  ('c2010000-0000-0000-0000-000000000001', 'Alerte SA', 'c2000000-0000-0000-0000-0000000000c1', 'c2000000-0000-0000-0000-0000000000c1');
insert into public.deals (id, title, company_id, product_id, stage_id, owner_id, created_by, amount_gnf, expected_close_date) values
  ('c2020000-0000-0000-0000-000000000001', 'Affaire en souffrance', 'c2010000-0000-0000-0000-000000000001', 'produit_altest',
   'prospect', 'c2000000-0000-0000-0000-0000000000c1', 'c2000000-0000-0000-0000-0000000000c1', 3000000, current_date - 5);

-- Une facture émise il y a 45 jours, impayée.
select pg_temp.se_connecter('c2000000-0000-0000-0000-0000000000f1', 'aal2');
insert into public.factures (id, nature, product_id, offer_id, client_nom, date_facture) values
  ('c2030000-0000-0000-0000-000000000001', 'definitive', 'produit_altest', 'c2000000-0000-0000-0000-0000000000a0',
   'Client lent', current_date - 45);
select public.soumettre_facture('c2030000-0000-0000-0000-000000000001');
reset role;
select pg_temp.se_connecter('c2000000-0000-0000-0000-0000000000f2', 'aal2');
select public.approuver_facture('c2030000-0000-0000-0000-000000000001',
  (select content_hash from public.factures where id = 'c2030000-0000-0000-0000-000000000001'));

-- 1. Finance : la facture impayée, en tête car critique (3)
select ok('impayee_c2030000-0000-0000-0000-000000000001' = any(pg_temp.cles()), 'finance : facture impayée depuis 45 jours');
select is((public.mes_alertes() -> 0 ->> 'niveau'), 'critique', 'les alertes critiques passent en premier');
reset role;
select pg_temp.se_connecter('c2000000-0000-0000-0000-0000000000e1');
select ok(not ('signature_c2020000-0000-0000-0000-000000000001' = any(pg_temp.cles())),
          'technique : pas d''alerte de vente (pas d''accès aux ventes)');
reset role;

-- 2. Commerciaux : chacun ses affaires, jamais la facturation (4)
select pg_temp.se_connecter('c2000000-0000-0000-0000-0000000000c1');
select ok('signature_c2020000-0000-0000-0000-000000000001' = any(pg_temp.cles()), 'com1 : sa date de signature dépassée');
select ok(not exists(select 1 from unnest(pg_temp.cles()) c where c like 'impayee_%'), 'com1 : aucune alerte de facturation');
select is((select e ->> 'montant' from jsonb_array_elements(public.mes_alertes()) e
            where e ->> 'cle' = 'signature_c2020000-0000-0000-0000-000000000001'), '3000000', 'montant réel de l''affaire');
reset role;
select pg_temp.se_connecter('c2000000-0000-0000-0000-0000000000c2');
select ok(not ('signature_c2020000-0000-0000-0000-000000000001' = any(pg_temp.cles())), 'com2 : ne voit pas l''affaire de com1');
reset role;

-- 3. Pause de TRIX (1)
update public.agent_settings set paused = true where id = 1;
select pg_temp.se_connecter('c2000000-0000-0000-0000-0000000000c2');
select ok('pause' = any(pg_temp.cles()), 'TRIX en pause : alerte pour tous');
reset role;

-- 4. Accès (2)
select set_config('request.jwt.claims', '', true);
select throws_ok($$select public.mes_alertes()$$, '42501', null, 'non connecté : refusé');
set role anon;
select throws_ok($$select public.mes_alertes()$$, '42501', null, 'anonyme : pas d''exécution');
reset role;

select * from finish();
rollback;
