-- Tests : mémoire de TRIX, recherche dans les conversations, vitrine des outils.
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

insert into auth.users (id, email) values
  ('c2000000-0000-0000-0000-0000000000ad', 'admin@mem.test'),
  ('c2000000-0000-0000-0000-0000000000c1', 'com1@mem.test'),
  ('c2000000-0000-0000-0000-0000000000c2', 'com2@mem.test');
insert into public.members (id, email, full_name, role_id) values
  ('c2000000-0000-0000-0000-0000000000ad', 'admin@mem.test', 'Admin', 'administrateur'),
  ('c2000000-0000-0000-0000-0000000000c1', 'com1@mem.test',  'Com1',  'commercial'),
  ('c2000000-0000-0000-0000-0000000000c2', 'com2@mem.test',  'Com2',  'commercial');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- TRIX (serveur) retient un souvenir pour com1.
insert into public.trix_memoires (member_id, contenu, origine) values
  ('c2000000-0000-0000-0000-0000000000c1', 'Préfère les réunions le matin', 'trix');
insert into public.conversations (id, member_id, space_id, title) values
  ('c2100000-0000-0000-0000-000000000001', 'c2000000-0000-0000-0000-0000000000c1', 'prospection', 'Banque');
insert into public.conversation_messages (conversation_id, role, content) values
  ('c2100000-0000-0000-0000-000000000001', 'membre', 'Prépare une relance pour la banque Atlantique');
insert into public.conversation_messages (conversation_id, role, content, tool_call_id, tool_name, external) values
  ('c2100000-0000-0000-0000-000000000001', 'outil', 'mail externe : banque piégée', 'a1', 'GMAIL_FETCH_EMAILS', true);

select pg_temp.se_connecter('c2000000-0000-0000-0000-0000000000c1');
select is((select count(*)::int from public.trix_memoires), 1, 'com1 voit sa mémoire');
select lives_ok($$insert into public.trix_memoires (contenu) values ('Client prioritaire : Orange')$$, 'com1 ajoute un souvenir');
select throws_ok($$insert into public.trix_memoires (contenu, origine) values ('faux', 'trix')$$, '42501', null,
                 'un membre ne fabrique pas un souvenir « de TRIX »');
select throws_ok($$insert into public.trix_memoires (member_id, contenu) values ('c2000000-0000-0000-0000-0000000000c2', 'xx')$$, '42501', null,
                 'un membre n''écrit pas dans la mémoire d''un autre');
select lives_ok($$update public.trix_memoires set archived_at = now() where contenu like 'Client%'$$, 'com1 fait oublier un souvenir');
select throws_ok($$delete from public.trix_memoires$$, '42501', null, 'jamais de suppression');
select is((select count(*)::int from public.rechercher_mes_conversations('banque')), 1,
          'recherche : ses messages, jamais les résultats d''outils');
reset role;

select pg_temp.se_connecter('c2000000-0000-0000-0000-0000000000c2');
select is((select count(*)::int from public.trix_memoires), 0, 'com2 ne voit pas la mémoire de com1');
select is((select count(*)::int from public.rechercher_mes_conversations('banque')), 0, 'com2 ne trouve pas les conversations de com1');
select is((select count(*)::int from public.trix_memoires where member_id = 'c2000000-0000-0000-0000-0000000000c1'), 0, 'aucune lecture croisée');
reset role;

select pg_temp.se_connecter('c2000000-0000-0000-0000-0000000000ad', 'aal2');
select is((select count(*)::int from public.trix_memoires), 0, 'même l''administrateur ne lit pas la mémoire des autres');
reset role;

select ok(exists (select 1 from public.audit_log where table_name = 'trix_memoires'), 'la mémoire est journalisée');

-- Vitrine des outils : lisible sans connexion, seulement les visibles, seulement nom et identifiant.
set local role anon;
select is((select count(*)::int from public.outils), 5, 'sans connexion : les 5 outils de la phase 1');
select throws_ok($$select phase from public.outils$$, '42501', null, 'sans connexion : seulement nom et identifiant');
reset role;

select * from finish();
rollback;
