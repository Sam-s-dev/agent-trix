-- Tests de l'étape 2 : invitations 24 h, acceptation, suspension et retrait.
begin;
create extension if not exists pgtap with schema extensions;
select plan(14);

insert into auth.users (id, email) values
  ('11111111-1111-1111-1111-111111111111', 'admin@trillionx.test'),
  ('77777777-7777-7777-7777-777777777777', 'invite@trillionx.test'),
  ('88888888-8888-8888-8888-888888888888', 'intrus@trillionx.test'),
  ('99999999-9999-9999-9999-999999999999', 'expire@trillionx.test');

insert into public.members (id, email, full_name, role_id, status) values
  ('11111111-1111-1111-1111-111111111111', 'admin@trillionx.test', 'Admin', 'administrateur', 'actif');

insert into public.invitations (email, role_id, invited_by, token_hash, expires_at) values
  ('invite@trillionx.test', 'commercial', '11111111-1111-1111-1111-111111111111', repeat('1', 64), now() + interval '24 hours'),
  ('expire@trillionx.test', 'support',    '11111111-1111-1111-1111-111111111111', repeat('2', 64), now() + interval '1 second');
-- Simule une invitation expirée.
update public.invitations set expires_at = now() - interval '1 minute', created_at = now() - interval '2 hours'
 where email = 'expire@trillionx.test';

-- 1. Durée et unicité (3)
select throws_ok(
  $$insert into public.invitations (email, role_id, invited_by, token_hash, expires_at)
    values ('x@trillionx.test', 'commercial', '11111111-1111-1111-1111-111111111111', repeat('3', 64), now() + interval '25 hours')$$,
  '23514', null, 'invitation de plus de 24 h refusée');
select throws_ok(
  $$insert into public.invitations (email, role_id, invited_by, token_hash, expires_at)
    values ('invite@trillionx.test', 'support', '11111111-1111-1111-1111-111111111111', repeat('4', 64), now() + interval '1 hour')$$,
  '23505', null, 'une seule invitation en cours par adresse');
select is((select count(*)::int from public.invitations where email = 'invite@trillionx.test'), 1, 'pas de doublon créé');

-- 2. Seul le serveur peut accepter (2)
select ok(not has_function_privilege('authenticated', 'public.accept_invitation(text, uuid, text)', 'execute'),
          'un membre connecté ne peut pas appeler accept_invitation');
select ok(not has_function_privilege('anon', 'public.accept_invitation(text, uuid, text)', 'execute'),
          'un visiteur ne peut pas appeler accept_invitation');

-- 3. Cas refusés (3)
select throws_ok($$select public.accept_invitation(repeat('9', 64), '77777777-7777-7777-7777-777777777777', 'X')$$,
                 '22023', null, 'jeton inconnu refusé');
select throws_ok($$select public.accept_invitation(repeat('2', 64), '99999999-9999-9999-9999-999999999999', 'X')$$,
                 '22023', null, 'invitation expirée refusée');
select throws_ok($$select public.accept_invitation(repeat('1', 64), '88888888-8888-8888-8888-888888888888', 'X')$$,
                 '22023', null, 'jeton utilisé par une autre adresse refusé');

-- 4. Acceptation réussie, une seule fois (4)
select is(public.accept_invitation(repeat('1', 64), '77777777-7777-7777-7777-777777777777', '  Awa Camara  '),
          'commercial', 'acceptation : renvoie le rôle prévu');
select results_eq(
  $$select role_id, status::text, full_name from public.members where id = '77777777-7777-7777-7777-777777777777'$$,
  $$values ('commercial', 'actif', 'Awa Camara')$$,
  'le nouveau membre est actif avec le bon rôle');
select isnt((select accepted_at from public.invitations where email = 'invite@trillionx.test'), null,
            'l''invitation est marquée acceptée');
select throws_ok($$select public.accept_invitation(repeat('1', 64), '77777777-7777-7777-7777-777777777777', 'X')$$,
                 '22023', null, 'une invitation ne sert qu''une fois');

-- 5. Retrait définitif (2)
update public.members set status = 'retire' where id = '77777777-7777-7777-7777-777777777777';
select throws_ok($$update public.members set status = 'actif' where id = '77777777-7777-7777-7777-777777777777'$$,
                 '23514', null, 'un membre retiré ne peut pas être réactivé');
select lives_ok($$update public.members set full_name = 'Ancien' where id = '77777777-7777-7777-7777-777777777777'$$,
                'un membre retiré reste dans l''historique (modifiable par le système)');

select * from finish();
rollback;
