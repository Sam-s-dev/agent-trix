-- Tests de l'étape 8 : modèles de messages approuvés.
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

insert into auth.users (id, email) values
  ('a8000000-0000-0000-0000-0000000000ad', 'admin@mod.test'),
  ('a8000000-0000-0000-0000-0000000000c1', 'com1@mod.test'),
  ('a8000000-0000-0000-0000-0000000000c2', 'com2@mod.test');
insert into public.members (id, email, full_name, role_id) values
  ('a8000000-0000-0000-0000-0000000000ad', 'admin@mod.test', 'Admin', 'administrateur'),
  ('a8000000-0000-0000-0000-0000000000c1', 'com1@mod.test',  'Com1',  'commercial'),
  ('a8000000-0000-0000-0000-0000000000c2', 'com2@mod.test',  'Com2',  'commercial');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- Un commercial écrit un modèle (brouillon).
select pg_temp.se_connecter('a8000000-0000-0000-0000-0000000000c1');
select lives_ok($$insert into public.message_templates (space_id, name, kind, subject, body)
                  values ('prospection', 'Relance démo test 09', 'nouveau',
                          'Suite à notre échange', 'Bonjour {{prenom}}, merci pour votre temps. {{mon_prenom}}')$$,
                'un commercial écrit un modèle');
select throws_ok($$insert into public.message_templates (id, space_id, name, kind, subject, body)
                   values (gen_random_uuid(), 'prospection', 'x', 'nouveau', 'x', 'y')$$,
                 '42501', null, 'un membre ne choisit pas l''identifiant');
reset role;
-- Identifiant connu pour la suite du test.
update public.message_templates set id = 'a8100000-0000-0000-0000-000000000001' where name = 'Relance démo test 09';
select pg_temp.se_connecter('a8000000-0000-0000-0000-0000000000c1');
select throws_ok($$insert into public.message_templates (space_id, name, kind, subject, body)
                   values ('prospection', 'Piège', 'nouveau', 'x', 'Payez ici : {{lien_paiement}}')$$,
                 '23514', null, 'variable non permise refusée');
select throws_ok($$insert into public.message_templates (space_id, name, kind, subject, body, status)
                   values ('prospection', 'Auto', 'nouveau', 'x', 'y', 'approuve')$$,
                 '42501', null, 'un membre ne crée pas un modèle déjà approuvé');
select throws_ok($$select public.approuver_modele('a8100000-0000-0000-0000-000000000001')$$,
                 'P0001', 'Vous ne pouvez pas approuver votre propre modèle.', 'quatre yeux : pas d''auto-approbation');
select throws_ok($$update public.message_templates set status = 'approuve' where id = 'a8100000-0000-0000-0000-000000000001'$$,
                 '42501', null, 'le statut ne se change pas directement');
reset role;

-- Un autre commercial ne peut pas approuver (pas le droit d'approuver).
select pg_temp.se_connecter('a8000000-0000-0000-0000-0000000000c2');
select throws_ok($$select public.approuver_modele('a8100000-0000-0000-0000-000000000001')$$,
                 '42501', null, 'un commercial n''approuve pas');
reset role;

-- L'administrateur (double vérification) approuve : empreinte du texte exact.
select pg_temp.se_connecter('a8000000-0000-0000-0000-0000000000ad', 'aal2');
select is((public.approuver_modele('a8100000-0000-0000-0000-000000000001')).status::text, 'approuve',
          'l''administrateur approuve');
reset role;
select is((select content_hash from public.message_templates where id = 'a8100000-0000-0000-0000-000000000001'),
          encode(sha256(convert_to('nouveau' || E'\n' || 'Suite à notre échange' || E'\n'
                 || 'Bonjour {{prenom}}, merci pour votre temps. {{mon_prenom}}', 'UTF8')), 'hex'),
          'l''approbation est liée à l''empreinte du texte');

-- Modifier le texte annule l'approbation.
select pg_temp.se_connecter('a8000000-0000-0000-0000-0000000000c1');
update public.message_templates set body = body || ' Offre spéciale !' where id = 'a8100000-0000-0000-0000-000000000001';
select is((select status::text from public.message_templates where id = 'a8100000-0000-0000-0000-000000000001'),
          'brouillon', 'texte modifié : retour en brouillon');
select is((select approved_by from public.message_templates where id = 'a8100000-0000-0000-0000-000000000001'),
          null, 'texte modifié : approbateur effacé');
select throws_ok($$delete from public.message_templates$$, '42501', null, 'jamais de suppression');
select lives_ok($$update public.message_templates set archived_at = now() where id = 'a8100000-0000-0000-0000-000000000001'$$,
                'archivage possible');
reset role;

select pg_temp.se_connecter('a8000000-0000-0000-0000-0000000000ad', 'aal2');
select throws_ok($$select public.approuver_modele('a8100000-0000-0000-0000-000000000001')$$,
                 'P0001', 'Ce modèle est archivé.', 'un modèle archivé ne s''approuve pas');
reset role;

select ok(exists (select 1 from public.audit_log where table_name = 'message_templates'), 'les modèles sont journalisés');

select * from finish();
rollback;
