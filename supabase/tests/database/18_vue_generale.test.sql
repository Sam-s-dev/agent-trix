-- Tests : synthèse de trésorerie de la vue générale (droits du membre, montants exacts,
-- paiements annulés et factures non émises ignorés).
begin;
create extension if not exists pgtap with schema extensions;
select plan(8);

insert into auth.users (id, email) values
  ('c1800000-0000-0000-0000-000000000001', 'fin1@vg.test'),
  ('c1800000-0000-0000-0000-000000000002', 'fin2@vg.test'),
  ('c1800000-0000-0000-0000-000000000004', 'com@vg.test');
insert into public.members (id, email, full_name, role_id) values
  ('c1800000-0000-0000-0000-000000000001', 'fin1@vg.test', 'Fin1', 'finance'),
  ('c1800000-0000-0000-0000-000000000002', 'fin2@vg.test', 'Fin2', 'finance'),
  ('c1800000-0000-0000-0000-000000000004', 'com@vg.test',  'Com',  'commercial');
insert into public.products (id, name, position, code)
values ('produit_vgtest', 'Produit VG', 98, 'VGT');
insert into public.product_offers (id, product_id, name, prix_gnf, periodicite)
values ('c1800000-0000-0000-0000-0000000000f1', 'produit_vgtest', 'Licence', 5000000, 'unique');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal2')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- Une facture émise (5 000 000), une payée en partie, un paiement annulé ; un brouillon ignoré.
select pg_temp.se_connecter('c1800000-0000-0000-0000-000000000001');
insert into public.factures (id, nature, product_id, offer_id, client_nom) values
  ('c1800000-0000-0000-0000-0000000000a1', 'definitive', 'produit_vgtest', 'c1800000-0000-0000-0000-0000000000f1', 'Client A'),
  ('c1800000-0000-0000-0000-0000000000a2', 'definitive', 'produit_vgtest', 'c1800000-0000-0000-0000-0000000000f1', 'Brouillon');
select public.soumettre_facture('c1800000-0000-0000-0000-0000000000a1');
reset role;
select pg_temp.se_connecter('c1800000-0000-0000-0000-000000000002');
select public.approuver_facture('c1800000-0000-0000-0000-0000000000a1',
  (select content_hash from public.factures where id = 'c1800000-0000-0000-0000-0000000000a1'));
insert into public.facture_paiements (facture_id, montant_gnf, mode) values
  ('c1800000-0000-0000-0000-0000000000a1', 2000000, 'especes'),
  ('c1800000-0000-0000-0000-0000000000a1', 1000000, 'cheque');
update public.facture_paiements set annule_le = now(), annule_motif = 'Erreur de saisie' where facture_id = 'c1800000-0000-0000-0000-0000000000a1' and mode = 'cheque';

-- 1. Montants exacts (5)
select is((public.synthese_facturation() ->> 'facture_mois')::bigint, 5000000::bigint,
          'facturé ce mois : la facture émise seulement (pas le brouillon)');
select is((public.synthese_facturation() ->> 'encaisse_mois')::bigint, 2000000::bigint,
          'encaissé : le paiement annulé ne compte pas');
select is((public.synthese_facturation() ->> 'reste_a_encaisser')::bigint, 3000000::bigint,
          'reste à encaisser = net - paiements valides');
select is((public.synthese_facturation() ->> 'nb_impayees')::int, 1, 'une facture impayée');
select is(jsonb_array_length(public.synthese_facturation() -> 'encaisse_par_mois'), 6, 'six mois d''encaissements');
reset role;

-- 2. Droits (3)
select pg_temp.se_connecter('c1800000-0000-0000-0000-000000000004', 'aal1');
select is(public.synthese_facturation(), null, 'commercial : aucune donnée de facturation');
reset role;
select set_config('request.jwt.claims', '', true);
select throws_ok($$select public.synthese_facturation()$$, '42501', null, 'non connecté : refusé');
set role anon;
select throws_ok($$select public.synthese_facturation()$$, '42501', null, 'anonyme : pas d''exécution');
reset role;

select * from finish();
