-- Tests : devis = proforma préparée depuis une opportunité par un commercial, remise plafonnée,
-- approbation à quatre yeux par la Finance, suivi client, opportunité gagnée à l'acceptation.
begin;
create extension if not exists pgtap with schema extensions;
select plan(20);

insert into auth.users (id, email) values
  ('c5000000-0000-0000-0000-0000000000c1', 'com1@dv.test'),
  ('c5000000-0000-0000-0000-0000000000c2', 'com2@dv.test'),
  ('c5000000-0000-0000-0000-0000000000f1', 'fin@dv.test');
insert into public.members (id, email, full_name, role_id) values
  ('c5000000-0000-0000-0000-0000000000c1', 'com1@dv.test', 'Com1', 'commercial'),
  ('c5000000-0000-0000-0000-0000000000c2', 'com2@dv.test', 'Com2', 'commercial'),
  ('c5000000-0000-0000-0000-0000000000f1', 'fin@dv.test', 'Fin', 'finance');
insert into public.products (id, name, position, code) values ('produit_dvtest', 'Produit DV', 94, 'DVT');
insert into public.product_offers (id, product_id, name, prix_gnf, periodicite)
values ('c5000000-0000-0000-0000-0000000000a0', 'produit_dvtest', 'Licence', 2000000, 'unique');
insert into public.companies (id, name, owner_id, created_by) values
  ('c5010000-0000-0000-0000-000000000001', 'Devis SA', 'c5000000-0000-0000-0000-0000000000c1', 'c5000000-0000-0000-0000-0000000000c1');
insert into public.deals (id, title, company_id, product_id, owner_id, created_by, amount_gnf) values
  ('c5020000-0000-0000-0000-000000000001', 'Affaire com1', 'c5010000-0000-0000-0000-000000000001', 'produit_dvtest',
   'c5000000-0000-0000-0000-0000000000c1', 'c5000000-0000-0000-0000-0000000000c1', 1000000);
-- Une définitive existante (la Finance) : jamais visible d'un commercial.
insert into public.factures (id, nature, product_id, offer_id, client_nom, created_by) values
  ('c5030000-0000-0000-0000-0000000000ff', 'definitive', 'produit_dvtest', 'c5000000-0000-0000-0000-0000000000a0',
   'Autre client', 'c5000000-0000-0000-0000-0000000000f1');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- 1. Le commercial prépare un devis depuis son opportunité (6)
select pg_temp.se_connecter('c5000000-0000-0000-0000-0000000000c1');
select lives_ok($$insert into public.factures (id, nature, product_id, offer_id, quantite, client_nom, deal_id, remise_pct)
                  values ('c5030000-0000-0000-0000-000000000001', 'proforma', 'produit_dvtest',
                          'c5000000-0000-0000-0000-0000000000a0', 2, 'Devis SA',
                          'c5020000-0000-0000-0000-000000000001', 10)$$, 'com1 : crée un devis sur son opportunité');
select is((select net_a_payer from public.factures where id = 'c5030000-0000-0000-0000-000000000001'),
          3600000::bigint, '2 × 2 M − 10 % = 3,6 M (calculé par la base)');
select is((select valide_jusqu_au from public.factures where id = 'c5030000-0000-0000-0000-000000000001'),
          current_date + 30, 'validité par défaut : 30 jours');
select throws_ok($$update public.factures set remise_pct = 25 where id = 'c5030000-0000-0000-0000-000000000001'$$,
                 'P0001', null, 'remise au-delà du plafond (10 %) : refusée');
select throws_ok($$insert into public.factures (nature, product_id, offer_id, client_nom)
                  values ('definitive', 'produit_dvtest', 'c5000000-0000-0000-0000-0000000000a0', 'X')$$,
                 '42501', null, 'com1 : pas de facture définitive');
select is((select count(*)::int from public.factures where id = 'c5030000-0000-0000-0000-0000000000ff'), 0,
          'com1 : ne voit pas les factures définitives');
reset role;

-- 2. Un autre commercial ne voit pas ce devis (2)
select pg_temp.se_connecter('c5000000-0000-0000-0000-0000000000c2');
select is((select count(*)::int from public.factures where id = 'c5030000-0000-0000-0000-000000000001'), 0,
          'com2 : ne voit pas le devis de com1');
select throws_ok($$insert into public.factures (nature, product_id, offer_id, client_nom, deal_id)
                  values ('proforma', 'produit_dvtest', 'c5000000-0000-0000-0000-0000000000a0', 'X',
                          'c5020000-0000-0000-0000-000000000001')$$,
                 '42501', null, 'com2 : pas de devis sur l''opportunité d''un autre');
reset role;

-- 3. Soumission par le commercial, approbation par la Finance (5)
select pg_temp.se_connecter('c5000000-0000-0000-0000-0000000000c1');
select throws_ok($$select public.suivre_devis('c5030000-0000-0000-0000-000000000001', 'envoye')$$,
                 'P0001', null, 'un brouillon ne s''envoie pas au client');
select is((public.soumettre_facture('c5030000-0000-0000-0000-000000000001')).statut, 'a_approuver', 'com1 : soumet son devis');
select throws_ok($$select public.approuver_facture('c5030000-0000-0000-0000-000000000001',
                    (select content_hash from public.factures where id = 'c5030000-0000-0000-0000-000000000001'))$$,
                 '42501', null, 'com1 : ne peut pas approuver');
reset role;
select ok(exists(select 1 from public.notifications where member_id = 'c5000000-0000-0000-0000-0000000000f1'
                  and title = 'Devis à approuver'), 'la Finance est prévenue');
select pg_temp.se_connecter('c5000000-0000-0000-0000-0000000000f1', 'aal2');
select alike((public.approuver_facture('c5030000-0000-0000-0000-000000000001',
              (select content_hash from public.factures where id = 'c5030000-0000-0000-0000-000000000001'))).numero,
            'TX-%-DVT-PF-%', 'la Finance approuve : numéro proforma attribué');
reset role;

-- 4. Suivi client et opportunité gagnée (7)
select pg_temp.se_connecter('c5000000-0000-0000-0000-0000000000c1');
select is((public.suivre_devis('c5030000-0000-0000-0000-000000000001', 'envoye')).suivi, 'envoye', 'devis envoyé');
select throws_ok($$select public.suivre_devis('c5030000-0000-0000-0000-000000000001', 'refuse', '')$$,
                 'P0001', null, 'un refus demande un motif');
select throws_ok($$update public.factures set remise_pct = 5 where id = 'c5030000-0000-0000-0000-000000000001'$$,
                 'P0001', null, 'un devis émis ne se modifie plus');
select is((public.suivre_devis('c5030000-0000-0000-0000-000000000001', 'accepte')).suivi, 'accepte', 'devis accepté');
select ok((select s.is_won from public.deals d join public.pipeline_stages s on s.id = d.stage_id
            where d.id = 'c5020000-0000-0000-0000-000000000001'), 'l''opportunité passe en gagnée');
select is((select amount_gnf from public.deals where id = 'c5020000-0000-0000-0000-000000000001'),
          3600000::bigint, 'au montant du devis accepté');
select throws_ok($$select public.suivre_devis('c5030000-0000-0000-0000-000000000001', 'refuse', 'trop cher')$$,
                 'P0001', null, 'une réponse client ne se change plus');
reset role;

select * from finish();
rollback;
