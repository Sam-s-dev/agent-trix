-- Tests : le stockage privé du cachet et de la signature n'est accessible à AUCUN membre.
begin;
create extension if not exists pgtap with schema extensions;
select plan(4);

insert into auth.users (id, email) values ('c1700000-0000-0000-0000-000000000001', 'admin@ident.test');
insert into public.members (id, email, full_name, role_id)
values ('c1700000-0000-0000-0000-000000000001', 'admin@ident.test', 'Admin', 'administrateur');
insert into storage.objects (bucket_id, name) values ('facture-identite', 'cachet_test.png');

select is((select public from storage.buckets where id = 'facture-identite'), false, 'stockage privé');

select set_config('request.jwt.claims',
  json_build_object('sub', 'c1700000-0000-0000-0000-000000000001', 'role', 'authenticated', 'aal', 'aal2')::text, true);
set local role authenticated;
select is((select count(*)::int from storage.objects where bucket_id = 'facture-identite'), 0,
          'administrateur : ne voit pas le cachet');
select throws_ok($$insert into storage.objects (bucket_id, name) values ('facture-identite', 'faux.png')$$,
                 '42501', null, 'administrateur : ne dépose pas de cachet');
reset role;

set local role anon;
select is((select count(*)::int from storage.objects where bucket_id = 'facture-identite'), 0,
          'anonyme : ne voit rien');
reset role;

select * from finish();
rollback;
