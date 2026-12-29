-- Tests : bibliothèque (dossiers, résumé, droits, corbeille).
begin;
create extension if not exists pgtap with schema extensions;
select plan(10);

insert into auth.users (id, email) values
  ('cb000000-0000-0000-0000-0000000000c1', 'com@bi.test'),
  ('cb000000-0000-0000-0000-0000000000a1', 'adm@bi.test'),
  ('cb000000-0000-0000-0000-0000000000b1', 'obs@bi.test'),
  ('cb000000-0000-0000-0000-0000000000f1', 'inconnu@bi.test');
insert into public.members (id, email, full_name, role_id) values
  ('cb000000-0000-0000-0000-0000000000c1', 'com@bi.test', 'Com', 'commercial'),
  ('cb000000-0000-0000-0000-0000000000a1', 'adm@bi.test', 'Adm', 'administrateur'),
  ('cb000000-0000-0000-0000-0000000000b1', 'obs@bi.test', 'Obs', 'observateur');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- Le commercial dépose trois documents dans deux dossiers et un sans dossier.
select pg_temp.se_connecter('cb000000-0000-0000-0000-0000000000c1');
insert into public.documents (space_id, type, titre, dossier) values
  ('documents', 'contrat', 'Contrat cadre BI', 'Contrats'),
  ('documents', 'contrat', 'Avenant BI', 'Contrats'),
  ('documents', 'rapport', 'Procédure BI', 'Procédures internes'),
  ('documents', 'autre', 'Note BI', '');
select throws_ok($$insert into public.documents (space_id, type, titre, dossier)
                   values ('documents', 'autre', 'X', 'a/b')$$,
                 '23514', null, 'dossier avec « / » refusé');
select throws_ok($$insert into public.documents (space_id, type, titre, dossier)
                   values ('documents', 'autre', 'X', ' espace')$$,
                 '23514', null, 'dossier avec espaces autour refusé');

create temp table r as select public.bibliotheque_resume('documents') as j;
grant select on r to authenticated;
select ok((select (j ->> 'total')::int >= 4 from r), 'résumé : les documents comptés');
select is((select (e ->> 'nombre')::int from r, jsonb_array_elements(j -> 'dossiers') e where e ->> 'nom' = 'Contrats'), 2,
          'résumé : 2 documents dans « Contrats »');
select is((select j ->> 'peut_deposer' from r), 'true', 'commercial : peut déposer');
select is((select j ->> 'peut_tout_gerer' from r), 'false', 'commercial : ne gère pas tout');
update public.documents set dossier = 'Contrats signés' where titre = 'Avenant BI';
select is((select dossier from public.documents where titre = 'Avenant BI'), 'Contrats signés', 'changer de dossier');
select is((select version from public.documents where titre = 'Avenant BI'), 1, 'changer de dossier ne crée pas de version');

select pg_temp.se_connecter('cb000000-0000-0000-0000-0000000000b1');
select is((public.bibliotheque_resume() ->> 'peut_deposer'), 'false', 'observateur : lecture seule');
select pg_temp.se_connecter('cb000000-0000-0000-0000-0000000000f1');
select throws_ok($$select public.bibliotheque_resume()$$, '42501', null, 'non-membre : refusé');
reset role;

select * from finish();
rollback;
