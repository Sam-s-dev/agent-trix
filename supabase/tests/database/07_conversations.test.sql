-- Tests de l'étape 6 : conversations avec TRIX.
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

insert into auth.users (id, email) values
  ('e0000000-0000-0000-0000-0000000000ad', 'admin@conv.test'),
  ('e0000000-0000-0000-0000-0000000000c1', 'com1@conv.test'),
  ('e0000000-0000-0000-0000-0000000000c2', 'com2@conv.test');
insert into public.members (id, email, full_name, role_id) values
  ('e0000000-0000-0000-0000-0000000000ad', 'admin@conv.test', 'Admin', 'administrateur'),
  ('e0000000-0000-0000-0000-0000000000c1', 'com1@conv.test',  'Com1',  'commercial'),
  ('e0000000-0000-0000-0000-0000000000c2', 'com2@conv.test',  'Com2',  'commercial');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- Le serveur crée une conversation pour com1 et y ajoute des messages.
insert into public.conversations (id, member_id, space_id, title) values
  ('e1000000-0000-0000-0000-000000000001', 'e0000000-0000-0000-0000-0000000000c1', 'prospection', 'Relances');
insert into public.conversation_messages (conversation_id, role, content) values
  ('e1000000-0000-0000-0000-000000000001', 'membre', 'Lis mes mails');
insert into public.conversation_messages (conversation_id, role, content, tool_call_id, tool_name, external) values
  ('e1000000-0000-0000-0000-000000000001', 'outil', 'contenu', 'appel1', 'GMAIL_FETCH_EMAILS', true);

select throws_ok($$insert into public.conversation_messages (conversation_id, role, content) values ('e1000000-0000-0000-0000-000000000001', 'outil', 'x')$$,
                 '23514', null, 'un résultat d''outil est toujours lié à un appel');
select throws_ok($$update public.conversation_messages set content = 'falsifié'$$,
                 '42501', null, 'les messages ne sont jamais modifiés');
select throws_ok($$delete from public.conversation_messages$$,
                 '42501', null, 'les messages ne sont jamais supprimés');

update public.conversations set external_content_read = true where id = 'e1000000-0000-0000-0000-000000000001';
select throws_ok($$update public.conversations set external_content_read = false where id = 'e1000000-0000-0000-0000-000000000001'$$,
                 '42501', null, 'un contenu externe lu ne s''oublie pas');
select throws_ok($$update public.conversations set member_id = 'e0000000-0000-0000-0000-0000000000c2' where id = 'e1000000-0000-0000-0000-000000000001'$$,
                 '42501', null, 'une conversation ne change pas de propriétaire');
select ok(exists (select 1 from public.audit_log where table_name = 'conversations'), 'les conversations sont journalisées');

-- com1 voit sa conversation et ses messages.
select pg_temp.se_connecter('e0000000-0000-0000-0000-0000000000c1');
select is((select count(*)::int from public.conversations where id = 'e1000000-0000-0000-0000-000000000001'), 1, 'com1 voit sa conversation');
select is((select count(*)::int from public.conversation_messages where conversation_id = 'e1000000-0000-0000-0000-000000000001'), 2, 'com1 voit ses messages');
select throws_ok($$insert into public.conversation_messages (conversation_id, role, content) values ('e1000000-0000-0000-0000-000000000001', 'trix', 'faux message de TRIX')$$,
                 '42501', null, 'un membre ne peut pas fabriquer un message (seul le serveur écrit)');
select throws_ok($$insert into public.conversations (member_id, space_id, title) values ('e0000000-0000-0000-0000-0000000000c1', 'prospection', 'x')$$,
                 '42501', null, 'un membre ne crée pas de conversation directement');
reset role;

-- com2 et même l'administrateur ne lisent pas la conversation de com1.
select pg_temp.se_connecter('e0000000-0000-0000-0000-0000000000c2');
select is((select count(*)::int from public.conversations where id = 'e1000000-0000-0000-0000-000000000001'), 0, 'un collègue ne voit pas la conversation');
select is((select count(*)::int from public.conversation_messages where conversation_id = 'e1000000-0000-0000-0000-000000000001'), 0, 'un collègue ne voit pas les messages');
reset role;
select pg_temp.se_connecter('e0000000-0000-0000-0000-0000000000ad', 'aal2');
select is((select count(*)::int from public.conversation_messages where conversation_id = 'e1000000-0000-0000-0000-000000000001'), 0, 'l''administrateur non plus');
select lives_ok($$update public.agent_settings set ia_messages_membre_heure = 40 where id = 1$$, 'l''administrateur règle le plafond de messages');
reset role;

-- Un membre suspendu ne voit plus rien.
update public.members set status = 'suspendu' where id = 'e0000000-0000-0000-0000-0000000000c1';
select pg_temp.se_connecter('e0000000-0000-0000-0000-0000000000c1');
select is((select count(*)::int from public.conversations), 0, 'membre suspendu : plus aucune conversation visible');
reset role;

select * from finish();
rollback;
