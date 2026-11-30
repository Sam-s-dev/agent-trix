-- Tests de l'étape 5 : connexions aux outils.
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

insert into auth.users (id, email) values
  ('d0000000-0000-0000-0000-0000000000ad', 'admin@int.test'),
  ('d0000000-0000-0000-0000-0000000000c1', 'com1@int.test'),
  ('d0000000-0000-0000-0000-0000000000c2', 'com2@int.test');
insert into public.members (id, email, full_name, role_id) values
  ('d0000000-0000-0000-0000-0000000000ad', 'admin@int.test', 'Admin', 'administrateur'),
  ('d0000000-0000-0000-0000-0000000000c1', 'com1@int.test',  'Com1',  'commercial'),
  ('d0000000-0000-0000-0000-0000000000c2', 'com2@int.test',  'Com2',  'commercial');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- Le serveur enregistre une connexion d'entreprise et une connexion personnelle.
insert into public.integrations (toolkit, kind, composio_user_id, status) values
  ('gmail_test', 'entreprise', 'trillionx-entreprise', 'actif');
insert into public.integrations (toolkit, kind, member_id, composio_user_id) values
  ('gmail_test', 'personnelle', 'd0000000-0000-0000-0000-0000000000c2', 'membre-c2');

select throws_ok($$insert into public.integrations (toolkit, kind, composio_user_id) values ('gmail_test', 'entreprise', 'autre')$$,
                 '23505', null, 'une seule connexion d''entreprise par outil');
select throws_ok($$insert into public.integrations (toolkit, kind, member_id, composio_user_id) values ('x', 'entreprise', 'd0000000-0000-0000-0000-0000000000c1', 'x')$$,
                 '23514', null, 'une connexion d''entreprise n''appartient à aucun membre');
select ok(exists (select 1 from public.audit_log where table_name = 'integrations'), 'les connexions sont journalisées');

select pg_temp.se_connecter('d0000000-0000-0000-0000-0000000000c1');
select is((select count(*)::int from public.integrations where toolkit = 'gmail_test'), 1,
          'commercial : voit l''état de la connexion d''entreprise, pas celle d''un collègue');
select throws_ok($$insert into public.integrations (toolkit, kind, composio_user_id) values ('pirate', 'entreprise', 'x')$$,
                 '42501', null, 'un membre ne crée pas de connexion directement');
select throws_ok($$update public.integrations set status = 'actif'$$, '42501', null,
                 'un membre ne modifie pas une connexion directement');
select is(public.mon_acces_sous_espace('adm_connexions')::text, 'aucun', 'commercial : pas de droit sur les connexions');
reset role;

select pg_temp.se_connecter('d0000000-0000-0000-0000-0000000000ad', 'aal2');
select is((select count(*)::int from public.integrations where toolkit = 'gmail_test'), 2, 'administrateur : voit tout');
select is(public.mon_acces_sous_espace('adm_connexions')::text, 'total', 'administrateur : gère les connexions');
reset role;

select throws_ok($$update public.integrations set kind = 'personnelle' where toolkit = 'gmail_test' and kind = 'entreprise'$$,
                 '42501', null, 'le type d''une connexion ne change pas');

select * from finish();
rollback;
