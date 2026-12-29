-- Tests : résumés de documents (droits hérités du document, relecture, périmé, garde).
begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

insert into auth.users (id, email) values
  ('cc000000-0000-0000-0000-0000000000c1', 'com1@rs.test'),
  ('cc000000-0000-0000-0000-0000000000c2', 'com2@rs.test'),
  ('cc000000-0000-0000-0000-0000000000a1', 'adm@rs.test'),
  ('cc000000-0000-0000-0000-0000000000b1', 'obs@rs.test');
insert into public.members (id, email, full_name, role_id) values
  ('cc000000-0000-0000-0000-0000000000c1', 'com1@rs.test', 'Com Un', 'commercial'),
  ('cc000000-0000-0000-0000-0000000000c2', 'com2@rs.test', 'Com Deux', 'commercial'),
  ('cc000000-0000-0000-0000-0000000000a1', 'adm@rs.test', 'Adm', 'administrateur'),
  ('cc000000-0000-0000-0000-0000000000b1', 'obs@rs.test', 'Obs', 'observateur');
-- Un document de la bibliothèque et un document de la facturation (invisible au commercial).
insert into public.documents (id, space_id, type, titre, dossier, fichier_chemin, fichier_nom, fichier_hash, created_by) values
  ('cc000000-0000-0000-0000-00000000d001', 'documents', 'contrat', 'Contrat RS', 'Contrats',
   'documents/cc000000-0000-0000-0000-00000000d001/a-contrat.pdf', 'contrat.pdf', repeat('a', 64),
   'cc000000-0000-0000-0000-0000000000c1'),
  ('cc000000-0000-0000-0000-00000000d002', 'facturation', 'facture', 'Facture RS', '',
   'facturation/cc000000-0000-0000-0000-00000000d002/a-facture.pdf', 'facture.pdf', repeat('b', 64),
   'cc000000-0000-0000-0000-0000000000a1');
insert into public.document_resumes (document_id, fichier_hash, resume, created_by) values
  ('cc000000-0000-0000-0000-00000000d002', repeat('b', 64), 'Résumé de facture', 'cc000000-0000-0000-0000-0000000000a1');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- 1. Création par le commercial (4)
select pg_temp.se_connecter('cc000000-0000-0000-0000-0000000000c1');
insert into public.document_resumes (document_id, fichier_hash, resume, montants, modele)
values ('cc000000-0000-0000-0000-00000000d001', repeat('a', 64), 'Contrat de 12 mois.',
        '[{"montant": "45 000 000 GNF", "objet": "total"}]', 'modele-test');
select is((select statut from public.document_resumes where resume = 'Contrat de 12 mois.'), 'brouillon', 'créé à relire');
select throws_ok($$insert into public.document_resumes (document_id, resume, statut)
                   values ('cc000000-0000-0000-0000-00000000d001', 'X', 'valide')$$,
                 '42501', null, 'impossible de créer un résumé déjà validé');
select is((public.resumes_documents() -> 'compteurs' ->> 'tous')::int, 1, 'ne voit pas le résumé d''un document invisible');
select throws_ok($$insert into public.document_resumes (document_id, resume)
                   values ('cc000000-0000-0000-0000-00000000d002', 'X')$$,
                 '42501', null, 'pas de résumé d''un document qu''on ne voit pas');

-- 2. Relecture et correction (5)
update public.document_resumes set statut = 'valide' where resume = 'Contrat de 12 mois.';
select is((select valide_par from public.document_resumes where document_id = 'cc000000-0000-0000-0000-00000000d001'),
          'cc000000-0000-0000-0000-0000000000c1'::uuid, 'validé, signé par la base');
update public.document_resumes set resume = 'Contrat de 12 mois renouvelable.' where document_id = 'cc000000-0000-0000-0000-00000000d001';
select is((select statut || '/' || origine from public.document_resumes where document_id = 'cc000000-0000-0000-0000-00000000d001'),
          'brouillon/membre', 'corrigé après validation : à relire, origine membre');
select throws_ok($$update public.document_resumes set modele = 'autre' where document_id = 'cc000000-0000-0000-0000-00000000d001'$$,
                 '42501', null, 'le modèle d''origine ne change pas');
select throws_ok($$update public.document_resumes set document_id = 'cc000000-0000-0000-0000-00000000d002'$$,
                 '42501', null, 'le document résumé ne change pas');
select is((public.resumes_documents('a_relire') ->> 'total')::int, 1, 'filtre « à relire »');

-- 3. Un autre commercial ne modifie pas ; l'observateur lit sans créer (2)
select pg_temp.se_connecter('cc000000-0000-0000-0000-0000000000c2');
update public.document_resumes set statut = 'valide' where document_id = 'cc000000-0000-0000-0000-00000000d001';
select pg_temp.se_connecter('cc000000-0000-0000-0000-0000000000c1');
select is((select statut from public.document_resumes where document_id = 'cc000000-0000-0000-0000-00000000d001'), 'brouillon',
          'un autre commercial ne valide pas le résumé d''autrui');
select pg_temp.se_connecter('cc000000-0000-0000-0000-0000000000b1');
select is((public.resumes_documents() ->> 'peut_creer')::boolean, false, 'observateur : lecture seule');

-- 4. Document modifié : résumé périmé ; administrateur voit tout ; paramètre invalide (3)
reset role;
update public.documents set fichier_hash = repeat('c', 64) where id = 'cc000000-0000-0000-0000-00000000d001';
select pg_temp.se_connecter('cc000000-0000-0000-0000-0000000000c1');
select is((public.resumes_documents('perimes') ->> 'total')::int, 1, 'fichier remplacé : résumé périmé');
select pg_temp.se_connecter('cc000000-0000-0000-0000-0000000000a1', 'aal2');
select is((public.resumes_documents() -> 'compteurs' ->> 'tous')::int, 2, 'administrateur : tous les résumés');
select throws_ok($$select public.resumes_documents('n_importe')$$, '22023', null, 'filtre inconnu refusé');
reset role;

select * from finish();
rollback;
