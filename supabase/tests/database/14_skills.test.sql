-- Tests : skills de TRIX (droits, quatre yeux, empreinte, chargement, pas de suppression).
begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

insert into auth.users (id, email) values
  ('c1400000-0000-0000-0000-000000000001', 'adm1@skill.test'),
  ('c1400000-0000-0000-0000-000000000002', 'adm2@skill.test'),
  ('c1400000-0000-0000-0000-000000000003', 'com@skill.test');
insert into public.members (id, email, full_name, role_id) values
  ('c1400000-0000-0000-0000-000000000001', 'adm1@skill.test', 'Adm1', 'administrateur'),
  ('c1400000-0000-0000-0000-000000000002', 'adm2@skill.test', 'Adm2', 'administrateur'),
  ('c1400000-0000-0000-0000-000000000003', 'com@skill.test',  'Com',  'commercial');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal2')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- 1. Le commercial ne crée pas de skill (1)
select pg_temp.se_connecter('c1400000-0000-0000-0000-000000000003', 'aal1');
select throws_ok($$insert into public.trix_skills (slug, name, description, procedure)
                   values ('pirate', 'Pirate', 'x', 'y')$$, '42501', null, 'commercial : ne crée pas de skill');
reset role;

-- 2. Un administrateur écrit un skill et un fichier (2)
select pg_temp.se_connecter('c1400000-0000-0000-0000-000000000001');
select lives_ok($$insert into public.trix_skills (slug, name, description, procedure)
                  values ('skill_test', 'Test', 'Pour tester', 'Étape 1')$$,
                'administrateur : écrit un skill');
select lives_ok($$insert into public.trix_skill_fichiers (skill_id, nom, genre, contenu)
                  values ((select id from public.trix_skills where slug = 'skill_test'), 'gabarit', 'gabarit', 'Contenu')$$,
                'administrateur : joint un fichier');

-- 3. Quatre yeux (3)
select throws_ok($$select public.approuver_skill((select id from public.trix_skills where slug = 'skill_test'))$$,
                 'P0001', null, 'l''auteur ne s''approuve pas');
reset role;
select pg_temp.se_connecter('c1400000-0000-0000-0000-000000000003', 'aal1');
select throws_ok($$select public.approuver_skill((select id from public.trix_skills where slug = 'skill_test'))$$,
                 '42501', null, 'commercial : n''approuve pas');
select is(public.charger_skill('skill_test'), null, 'brouillon : TRIX ne le charge pas');
reset role;
select pg_temp.se_connecter('c1400000-0000-0000-0000-000000000002');
select lives_ok($$select public.approuver_skill((select id from public.trix_skills where slug = 'skill_test'))$$,
                'un autre administrateur approuve');
reset role;

-- 4. Chargement : approuvé et intact (2)
select pg_temp.se_connecter('c1400000-0000-0000-0000-000000000003', 'aal1');
select is(public.charger_skill('skill_test') ->> 'procedure', 'Étape 1', 'approuvé : chargé');
select is(public.lire_fichier_skill('skill_test', 'gabarit'), 'Contenu', 'fichier lisible');
reset role;

-- 5. Modifier un fichier remet en brouillon (2)
select pg_temp.se_connecter('c1400000-0000-0000-0000-000000000001');
update public.trix_skill_fichiers set contenu = 'Autre' where nom = 'gabarit'
   and skill_id = (select id from public.trix_skills where slug = 'skill_test');
reset role;
select is((select status::text from public.trix_skills where slug = 'skill_test'), 'brouillon',
          'fichier modifié : brouillon');
select is(public.charger_skill('skill_test'), null, 'fichier modifié : plus chargeable');

-- 6. Empreinte falsifiée : refusé même si « approuvé » (1)
update public.trix_skills set status = 'approuve', approved_by = 'c1400000-0000-0000-0000-000000000002',
       approved_at = now(), content_hash = repeat('0', 64)
 where slug = 'skill_test';
select is(public.charger_skill('skill_test'), null, 'empreinte différente : refusé');

-- 7. Jamais de suppression ; anonyme sans accès (2)
select pg_temp.se_connecter('c1400000-0000-0000-0000-000000000001');
select throws_ok($$delete from public.trix_skills where slug = 'skill_test'$$, '42501', null,
                 'aucune suppression définitive');
reset role;
set local role anon;
select throws_ok($$select * from public.trix_skills$$, '42501', null, 'anonyme : aucun accès');
reset role;

select * from finish();
rollback;
