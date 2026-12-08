-- Tests : factures (prix calculés par la base, quatre yeux + empreinte, numérotation, verrou,
-- paiements plafonnés, aucune suppression, droits par rôle).
begin;
create extension if not exists pgtap with schema extensions;
select plan(18);

insert into auth.users (id, email) values
  ('c1600000-0000-0000-0000-000000000001', 'fin1@fac.test'),
  ('c1600000-0000-0000-0000-000000000002', 'fin2@fac.test'),
  ('c1600000-0000-0000-0000-000000000003', 'resp@fac.test'),
  ('c1600000-0000-0000-0000-000000000004', 'com@fac.test');
insert into public.members (id, email, full_name, role_id) values
  ('c1600000-0000-0000-0000-000000000001', 'fin1@fac.test', 'Fin1', 'finance'),
  ('c1600000-0000-0000-0000-000000000002', 'fin2@fac.test', 'Fin2', 'finance'),
  ('c1600000-0000-0000-0000-000000000003', 'resp@fac.test', 'Resp', 'resp_commercial'),
  ('c1600000-0000-0000-0000-000000000004', 'com@fac.test',  'Com',  'commercial');
insert into public.products (id, name, position, code, facture_prestations)
values ('produit_factest', 'Produit FacTest', 99, 'FTS', 'Installation et formation');
insert into public.product_offers (id, product_id, name, prix_gnf, periodicite)
values ('c1600000-0000-0000-0000-0000000000f1', 'produit_factest', 'Licence', 7000000, 'unique');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal2')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- 1. Création : lignes et prix calculés par la base, jamais fournis (4)
select pg_temp.se_connecter('c1600000-0000-0000-0000-000000000001');
select lives_ok($$insert into public.factures (id, nature, product_id, offer_id, client_nom)
                  values ('c1600000-0000-0000-0000-0000000000a1', 'definitive', 'produit_factest',
                          'c1600000-0000-0000-0000-0000000000f1', 'Pharmacie Test')$$,
                'finance : prépare un brouillon');
select is((select net_a_payer from public.factures where id = 'c1600000-0000-0000-0000-0000000000a1'), 7000000::bigint,
          'montant tiré du catalogue');
select is((select jsonb_array_length(lignes) from public.factures where id = 'c1600000-0000-0000-0000-0000000000a1'), 2,
          'licence + prestation incluse');
select throws_ok($$insert into public.factures (nature, product_id, offer_id, client_nom, net_a_payer)
                   values ('definitive', 'produit_factest', 'c1600000-0000-0000-0000-0000000000f1', 'X', 1)$$,
                 '42501', null, 'un montant fourni est refusé');
reset role;

-- 2. Droits par rôle (3)
select pg_temp.se_connecter('c1600000-0000-0000-0000-000000000003');
select throws_ok($$insert into public.factures (nature, product_id, offer_id, client_nom)
                   values ('proforma', 'produit_factest', 'c1600000-0000-0000-0000-0000000000f1', 'X')$$,
                 '42501', null, 'lecture seule : ne crée pas');
select is((select count(*)::int from public.factures where id = 'c1600000-0000-0000-0000-0000000000a1'), 1,
          'lecture seule : voit les factures');
reset role;
select pg_temp.se_connecter('c1600000-0000-0000-0000-000000000004', 'aal1');
select is((select count(*)::int from public.factures), 0, 'commercial : aucun accès à la facturation');
reset role;

-- 3. Statut et numéro jamais écrits directement (1)
select pg_temp.se_connecter('c1600000-0000-0000-0000-000000000001');
select throws_ok($$update public.factures set statut = 'emise', numero = 'TX-2026-FTS-0001'
                   where id = 'c1600000-0000-0000-0000-0000000000a1'$$,
                 '42501', null, 'statut et numéro : réservés au cycle d''approbation');

-- 4. Quatre yeux et empreinte (5)
select lives_ok($$select public.soumettre_facture('c1600000-0000-0000-0000-0000000000a1')$$, 'soumission');
select throws_ok($$select public.approuver_facture('c1600000-0000-0000-0000-0000000000a1',
                     (select content_hash from public.factures where id = 'c1600000-0000-0000-0000-0000000000a1'))$$,
                 'P0001', null, 'l''auteur n''approuve pas sa facture');
reset role;
select pg_temp.se_connecter('c1600000-0000-0000-0000-000000000002');
select throws_ok($$select public.approuver_facture('c1600000-0000-0000-0000-0000000000a1', repeat('0', 64))$$,
                 'P0001', null, 'empreinte différente : refus');
select lives_ok($$select public.approuver_facture('c1600000-0000-0000-0000-0000000000a1',
                    (select content_hash from public.factures where id = 'c1600000-0000-0000-0000-0000000000a1'))$$,
                'une autre personne approuve l''empreinte relue');
select matches((select numero from public.factures where id = 'c1600000-0000-0000-0000-0000000000a1'),
               '^TX-[0-9]{4}-FTS-0001$', 'numéro attribué à l''approbation');

-- 5. Facture émise figée (1)
select throws_ok($$update public.factures set client_nom = 'Autre' where id = 'c1600000-0000-0000-0000-0000000000a1'$$,
                 'P0001', null, 'émise : ne se modifie plus');

-- 6. Paiements plafonnés, jamais supprimés ; rien n'est supprimé (4)
select lives_ok($$insert into public.facture_paiements (facture_id, montant_gnf, mode)
                  values ('c1600000-0000-0000-0000-0000000000a1', 3150000, 'especes')$$, 'acompte enregistré');
select throws_ok($$insert into public.facture_paiements (facture_id, montant_gnf, mode)
                   values ('c1600000-0000-0000-0000-0000000000a1', 4000000, 'cheque')$$,
                 'P0001', null, 'jamais au-delà du reste à payer');
select throws_ok($$delete from public.facture_paiements$$, '42501', null, 'paiement : aucune suppression');
select throws_ok($$delete from public.factures$$, '42501', null, 'facture : aucune suppression');
reset role;

select * from finish();
rollback;
