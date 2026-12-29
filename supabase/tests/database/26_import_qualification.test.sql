-- Tests : import de prospects (vérifications, doublons, simulation, annulation) et qualification BANT.
begin;
create extension if not exists pgtap with schema extensions;
select plan(24);

insert into auth.users (id, email) values
  ('c8000000-0000-0000-0000-0000000000c1', 'com1@iq.test'),
  ('c8000000-0000-0000-0000-0000000000c2', 'com2@iq.test'),
  ('c8000000-0000-0000-0000-0000000000a1', 'adm@iq.test'),
  ('c8000000-0000-0000-0000-0000000000e1', 'tech@iq.test');
insert into public.members (id, email, full_name, role_id) values
  ('c8000000-0000-0000-0000-0000000000c1', 'com1@iq.test', 'Fatoumata Kaba', 'commercial'),
  ('c8000000-0000-0000-0000-0000000000c2', 'com2@iq.test', 'Ousmane Touré', 'commercial'),
  ('c8000000-0000-0000-0000-0000000000a1', 'adm@iq.test', 'Adm', 'administrateur'),
  ('c8000000-0000-0000-0000-0000000000e1', 'tech@iq.test', 'Tech', 'technique');
insert into public.products (id, name, position, code) values ('produit_iqtest', 'Produit IQ', 95, 'IQT');
-- Un contact de com2 déjà dans le CRM (com1 ne le voit pas).
insert into public.contacts (full_name, email, owner_id, created_by) values
  ('Déjà là', 'deja@iq.test', 'c8000000-0000-0000-0000-0000000000c2', 'c8000000-0000-0000-0000-0000000000c2');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

create temp table lignes_iq as select $j$[
  {"full_name": "Mariama Diallo", "email": "MARIAMA@iq.test", "phone": "622 11 22 33", "company": "Clinique IQ", "city": "Conakry"},
  {"full_name": "Alpha Bah", "phone": "00224 655 44 33 22", "company": "Clinique IQ", "city": "Conakry"},
  {"full_name": "", "email": "sansnom@iq.test"},
  {"full_name": "Mauvais mail", "email": "pas-un-mail"},
  {"full_name": "Sans contact"},
  {"full_name": "Doublon fichier", "email": "mariama@iq.test"},
  {"full_name": "Doublon CRM", "email": "deja@iq.test"}
]$j$::jsonb as j;
grant select on lignes_iq to authenticated;

-- 1. Normalisation (3)
select is(private.normaliser_telephone('622 11 22 33'), '+224622112233', 'numéro guinéen à 9 chiffres → +224');
select is(private.normaliser_telephone('00224 655-44.33.22'), '+224655443322', '00 → + et séparateurs retirés');
select is(private.normaliser_telephone('  '), null, 'vide → NULL');

-- 2. Simulation puis import par com1 (9)
select pg_temp.se_connecter('c8000000-0000-0000-0000-0000000000c1');
select is((public.importer_prospects('liste.csv', 'fichier', (select j from lignes_iq)) ->> 'importes')::int, 2,
          'simulation : 2 lignes valides');
select is((select count(*)::int from public.contacts where full_name = 'Mariama Diallo'), 0, 'simulation : rien n''est écrit');
select is((public.importer_prospects('liste.csv', 'fichier', (select j from lignes_iq)) ->> 'doublons')::int, 2,
          'doublons : dans le fichier et déjà dans le CRM (même invisible)');
select is((public.importer_prospects('liste.csv', 'fichier', (select j from lignes_iq)) ->> 'erreurs')::int, 3,
          'erreurs : nom manquant, e-mail invalide, aucun moyen de contact');
select is((public.importer_prospects('liste.csv', 'fichier', (select j from lignes_iq), p_simulation => false) ->> 'importes')::int, 2,
          'import réel : 2 prospects créés');
select is((select email from public.contacts where full_name = 'Mariama Diallo'), 'mariama@iq.test', 'e-mail en minuscules');
select is((select count(distinct company_id)::int from public.contacts where full_name in ('Mariama Diallo', 'Alpha Bah')), 1,
          'une seule entreprise créée pour les deux lignes');
select is((select importes from public.imports_prospects where fichier = 'liste.csv'), 2, 'import tracé');
select throws_ok($$select public.importer_prospects('x', 'fichier', '[{"full_name":"A","email":"a@iq.test"}]', 'oui')$$,
                 '22023', null, 'consentement « oui » sans justification : refusé');

-- 3. Qualification (6)
select is((public.qualification_prospects('a_qualifier', p_recherche => 'Clinique IQ') ->> 'total')::int, 2, 'file : 2 à qualifier');
select throws_ok(format($$select public.qualifier_prospect(%L, 'non_qualifie', 'non', 'non', 'non', 'non')$$,
                        (select id from public.contacts where full_name = 'Alpha Bah')),
                 'P0001', null, 'non qualifié sans motif : refusé');
select throws_ok(format($$select public.qualifier_prospect(%L, 'a_recontacter', 'oui', 'inconnu', 'oui', 'non', p_recontacter_le => current_date - 1)$$,
                        (select id from public.contacts where full_name = 'Alpha Bah')),
                 'P0001', null, 'rappel dans le passé : refusé');
select ok((public.qualifier_prospect((select id from public.contacts where full_name = 'Mariama Diallo'),
           'qualifie', 'oui', 'oui', 'oui', 'inconnu', 'produit_iqtest', p_creer_opportunite => true, p_montant => 5000000)
           ->> 'opportunite_id') is not null, 'qualifié avec opportunité');
select is((select amount_gnf from public.deals where contact_id = (select id from public.contacts where full_name = 'Mariama Diallo')),
          5000000::bigint, 'opportunité créée au montant indiqué');
select is((select subject from public.activities where contact_id = (select id from public.contacts where full_name = 'Mariama Diallo')),
          'Qualification : Qualifié', 'activité de qualification écrite');
reset role;

-- 4. Cloisonnement et annulation (4)
select pg_temp.se_connecter('c8000000-0000-0000-0000-0000000000c2');
select is((public.qualification_prospects('tous', p_recherche => 'Clinique IQ') ->> 'total')::int, 0, 'com2 ne voit pas les prospects de com1');
select throws_ok(format($$select public.annuler_import(%L)$$, (select id from public.imports_prospects where fichier = 'liste.csv')),
                 'P0001', null, 'com2 ne peut pas annuler l''import de com1');
reset role;
select pg_temp.se_connecter('c8000000-0000-0000-0000-0000000000c1');
select is((public.annuler_import((select id from public.imports_prospects where fichier = 'liste.csv')) ->> 'archives')::int, 1,
          'annulation : seul le prospect non qualifié est archivé');
select ok((select archived_at is null from public.contacts where full_name = 'Mariama Diallo'), 'le prospect qualifié reste');
reset role;

-- 5. Accès (2)
select pg_temp.se_connecter('c8000000-0000-0000-0000-0000000000e1');
select throws_ok($$select public.qualification_prospects()$$, '42501', null, 'technique : pas d''accès');
reset role;
set role anon;
select throws_ok($$select public.importer_prospects('x', 'fichier', '[]')$$, '42501', null, 'anonyme : pas d''exécution');
reset role;

select * from finish();
rollback;
