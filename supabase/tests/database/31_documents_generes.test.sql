-- Tests : documents générés par TRIX (brouillon, relecture, enregistrement verrouillé, droits).
begin;
create extension if not exists pgtap with schema extensions;
select plan(18);

insert into auth.users (id, email) values
  ('dd000000-0000-0000-0000-0000000000c1', 'com1@dg.test'),
  ('dd000000-0000-0000-0000-0000000000c2', 'com2@dg.test'),
  ('dd000000-0000-0000-0000-0000000000b1', 'obs@dg.test');
insert into public.members (id, email, full_name, role_id) values
  ('dd000000-0000-0000-0000-0000000000c1', 'com1@dg.test', 'Com Un', 'commercial'),
  ('dd000000-0000-0000-0000-0000000000c2', 'com2@dg.test', 'Com Deux', 'commercial'),
  ('dd000000-0000-0000-0000-0000000000b1', 'obs@dg.test', 'Obs', 'observateur');
insert into public.companies (id, name, city, owner_id, created_by) values
  ('dd000000-0000-0000-0000-00000000e001', 'Clinique DG', 'Conakry',
   'dd000000-0000-0000-0000-0000000000c1', 'dd000000-0000-0000-0000-0000000000c1');
insert into public.deals (id, title, company_id, product_id, amount_gnf, owner_id, created_by)
select 'dd000000-0000-0000-0000-00000000f002', 'Affaire de Com Deux',
       'dd000000-0000-0000-0000-00000000e001', id, 1000,
       'dd000000-0000-0000-0000-0000000000c2', 'dd000000-0000-0000-0000-0000000000c2'
  from public.products order by position limit 1;
-- Les deux fichiers « déposés » par le serveur dans le stockage privé.
insert into storage.objects (bucket_id, name, metadata) values
  ('archives', 'documents/dd000000-0000-0000-0000-00000000a001/proposition.pdf', '{"size": 1200}'),
  ('archives', 'documents/dd000000-0000-0000-0000-00000000a002/proposition.docx', '{"size": 900}');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;
create function pg_temp.fichier(id text, nom text, taille int) returns jsonb language sql as $$
  select jsonb_build_object('id', id, 'chemin', 'documents/' || id || '/' || nom, 'nom', nom,
                            'taille', taille, 'hash', repeat('c', 64), 'texte', 'Proposition DG');
$$;

-- 1. Brouillon rédigé par TRIX (4)
select pg_temp.se_connecter('dd000000-0000-0000-0000-0000000000c1');
insert into public.documents_generes (type, titre, consigne, company_id, corps, modele)
values ('proposition', 'Proposition Clinique DG',
        'Proposition pour la clinique', 'dd000000-0000-0000-0000-00000000e001',
        '# Proposition\n\nMontant : 1 000 GNF.', 'modele-test');
select is((select statut || '/' || origine from public.documents_generes), 'brouillon/trix', 'brouillon rédigé par TRIX');
select throws_ok($$insert into public.documents_generes (type, titre, consigne, corps, statut)
                   values ('note', 'X', 'Y', 'Z', 'enregistre')$$,
                 '42501', null, 'impossible de créer un document déjà enregistré');
select throws_ok($$insert into public.documents_generes (type, titre, consigne, corps, deal_id)
                   values ('note', 'X', 'Y', 'Z', 'dd000000-0000-0000-0000-00000000f002')$$,
                 '42501', null, 'pas de document sur une opportunité qu''on ne voit pas');
select throws_ok($$insert into public.documents_generes (type, titre, consigne, corps)
                   values ('facture', 'X', 'Y', 'Z')$$,
                 '23514', null, 'types de documents limités');

-- 2. Relecture (4)
update public.documents_generes set corps = '# Proposition corrigée';
select is((select origine from public.documents_generes), 'membre', 'corrigé : origine membre');
select throws_ok($$update public.documents_generes set consigne = 'autre'$$,
                 '42501', null, 'la demande d''origine ne change pas');
select throws_ok($$update public.documents_generes set statut = 'enregistre'$$,
                 '42501', null, 'le statut ne se change que par l''enregistrement');
select is((public.documents_generes_liste() -> 'compteurs' ->> 'brouillons')::int, 1, 'listé en brouillon');

-- 3. Droits des autres membres (3)
select pg_temp.se_connecter('dd000000-0000-0000-0000-0000000000c2');
select is((public.documents_generes_liste() -> 'compteurs' ->> 'tous')::int, 0, 'brouillon invisible pour un autre commercial');
select throws_ok($$select public.enregistrer_document_genere((select id from public.documents_generes where titre = 'Proposition Clinique DG'), '',
                     pg_temp.fichier('dd000000-0000-0000-0000-00000000a001', 'proposition.pdf', 1200),
                     pg_temp.fichier('dd000000-0000-0000-0000-00000000a002', 'proposition.docx', 900))$$,
                 'P0002', null, 'un autre commercial ne peut pas l''enregistrer');
select pg_temp.se_connecter('dd000000-0000-0000-0000-0000000000b1');
select throws_ok($$insert into public.documents_generes (type, titre, consigne, corps) values ('note', 'X', 'Y', 'Z')$$,
                 '42501', null, 'l''observateur ne rédige pas');

-- 4. Enregistrement dans la bibliothèque (7)
select pg_temp.se_connecter('dd000000-0000-0000-0000-0000000000c1');
select throws_ok($$select public.enregistrer_document_genere((select id from public.documents_generes where titre = 'Proposition Clinique DG'), '',
                     pg_temp.fichier('dd000000-0000-0000-0000-00000000a001', 'proposition.pdf', 9999),
                     pg_temp.fichier('dd000000-0000-0000-0000-00000000a002', 'proposition.docx', 900))$$,
                 'P0001', null, 'taille différente du fichier réellement déposé : refusé');
select throws_ok($$select public.enregistrer_document_genere((select id from public.documents_generes where titre = 'Proposition Clinique DG'), '',
                     pg_temp.fichier('dd000000-0000-0000-0000-00000000a001', '../x.pdf', 1200),
                     pg_temp.fichier('dd000000-0000-0000-0000-00000000a002', 'proposition.docx', 900))$$,
                 '22023', null, 'nom de fichier invalide');
select lives_ok($$select public.enregistrer_document_genere((select id from public.documents_generes where titre = 'Proposition Clinique DG'), 'Propositions',
                    pg_temp.fichier('dd000000-0000-0000-0000-00000000a001', 'proposition.pdf', 1200),
                    pg_temp.fichier('dd000000-0000-0000-0000-00000000a002', 'proposition.docx', 900))$$,
                'enregistré par son auteur');
select is((select count(*)::int from public.documents
            where id in ('dd000000-0000-0000-0000-00000000a001', 'dd000000-0000-0000-0000-00000000a002')
              and verrouille and origine = 'trix' and dossier = 'Propositions' and space_id = 'documents'
              and company_id = 'dd000000-0000-0000-0000-00000000e001'),
          2, 'Word et PDF rangés, verrouillés, origine TRIX');
select throws_ok($$update public.documents_generes set corps = 'changé'$$,
                 'P0001', null, 'un document enregistré ne se modifie plus');
select throws_ok($$update public.documents set titre = 'changé' where id = 'dd000000-0000-0000-0000-00000000a001'$$,
                 'P0001', null, 'le fichier enregistré est verrouillé');
select pg_temp.se_connecter('dd000000-0000-0000-0000-0000000000c2');
select is((public.documents_generes_liste('enregistres') ->> 'total')::int, 1, 'un document enregistré est visible de l''équipe');

select * from finish();
rollback;
