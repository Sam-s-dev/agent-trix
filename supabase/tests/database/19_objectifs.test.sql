-- Tests : objectifs et trajectoire (droits par rôle, réalisé selon les droits du membre,
-- statut, aucune suppression, journal).
begin;
create extension if not exists pgtap with schema extensions;
select plan(16);

insert into auth.users (id, email) values
  ('c1900000-0000-0000-0000-0000000000a1', 'resp@obj.test'),
  ('c1900000-0000-0000-0000-0000000000c1', 'com1@obj.test'),
  ('c1900000-0000-0000-0000-0000000000c2', 'com2@obj.test'),
  ('c1900000-0000-0000-0000-0000000000b1', 'obs@obj.test');
insert into public.members (id, email, full_name, role_id) values
  ('c1900000-0000-0000-0000-0000000000a1', 'resp@obj.test', 'Resp', 'resp_commercial'),
  ('c1900000-0000-0000-0000-0000000000c1', 'com1@obj.test', 'Com1', 'commercial'),
  ('c1900000-0000-0000-0000-0000000000c2', 'com2@obj.test', 'Com2', 'commercial'),
  ('c1900000-0000-0000-0000-0000000000b1', 'obs@obj.test',  'Obs',  'observateur');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- Deux affaires gagnées aujourd'hui : 4 M (com1) et 6 M (com2).
insert into public.companies (id, name, owner_id, created_by) values
  ('c1910000-0000-0000-0000-000000000001', 'Objectif SA', 'c1900000-0000-0000-0000-0000000000c1', 'c1900000-0000-0000-0000-0000000000c1');
insert into public.deals (title, company_id, product_id, stage_id, owner_id, created_by, amount_gnf) values
  ('Obj com1', 'c1910000-0000-0000-0000-000000000001', (select id from public.products where archived_at is null order by position limit 1),
   'prospect', 'c1900000-0000-0000-0000-0000000000c1', 'c1900000-0000-0000-0000-0000000000c1', 4000000),
  ('Obj com2', 'c1910000-0000-0000-0000-000000000001', (select id from public.products where archived_at is null order by position limit 1),
   'prospect', 'c1900000-0000-0000-0000-0000000000c2', 'c1900000-0000-0000-0000-0000000000c2', 6000000);
update public.deals set stage_id = (select id from public.pipeline_stages where is_won and archived_at is null limit 1)
 where title in ('Obj com1', 'Obj com2');

-- 1. Création réservée à l'accès « total » (4)
select pg_temp.se_connecter('c1900000-0000-0000-0000-0000000000a1', 'aal2');
select lives_ok($$insert into public.objectifs (titre, indicateur, cible, debut, fin)
                  values ('Ventes du mois', 'ventes_gagnees', 20000000,
                          date_trunc('month', current_date)::date,
                          (date_trunc('month', current_date) + interval '1 month - 1 day')::date)$$,
                'responsable : crée un objectif');
select lives_ok($$insert into public.objectifs (titre, indicateur, cible, debut, fin)
                  values ('Encaissements du mois', 'encaissements', 5000000,
                          date_trunc('month', current_date)::date,
                          (date_trunc('month', current_date) + interval '1 month - 1 day')::date)$$,
                'responsable : objectif d''encaissement');
select throws_ok($$insert into public.objectifs (titre, indicateur, cible, debut, fin)
                   values ('Période inversée', 'ventes_gagnees', 1, current_date, current_date - 1)$$,
                 '23514', null, 'période incohérente refusée');
reset role;
select pg_temp.se_connecter('c1900000-0000-0000-0000-0000000000c1');
select throws_ok($$insert into public.objectifs (titre, indicateur, cible, debut, fin)
                   values ('Pirate', 'ventes_gagnees', 1, current_date, current_date)$$,
                 '42501', null, 'commercial : ne crée pas d''objectif');

-- 2. Lecture et modification (3)
select is((select count(*)::int from public.objectifs where titre in ('Ventes du mois', 'Encaissements du mois')), 2,
          'commercial : lit les objectifs');
update public.objectifs set cible = 1 where titre = 'Ventes du mois';
select is((select cible from public.objectifs where titre = 'Ventes du mois'), 20000000::bigint,
          'commercial : ne modifie pas un objectif');
select throws_ok($$delete from public.objectifs$$, '42501', null, 'aucune suppression');

-- 3. Réalisé selon les droits du membre (5)
select is((select (x ->> 'realise')::bigint from jsonb_array_elements(public.trajectoire_objectifs()) x
            where x ->> 'titre' = 'Ventes du mois'), 4000000::bigint,
          'commercial : seulement SES ventes gagnées');
select is((select x ->> 'statut' from jsonb_array_elements(public.trajectoire_objectifs()) x
            where x ->> 'titre' = 'Encaissements du mois'), 'sans_acces',
          'commercial : aucun chiffre d''encaissement');
reset role;
select pg_temp.se_connecter('c1900000-0000-0000-0000-0000000000a1', 'aal2');
select is((select (x ->> 'realise')::bigint from jsonb_array_elements(public.trajectoire_objectifs()) x
            where x ->> 'titre' = 'Ventes du mois'), 10000000::bigint,
          'responsable : ventes de toute l''équipe');
select is((select (x ->> 'reste')::bigint from jsonb_array_elements(public.trajectoire_objectifs()) x
            where x ->> 'titre' = 'Ventes du mois'), 10000000::bigint, 'reste à faire = cible - réalisé');
select ok((select jsonb_array_length(x -> 'serie') from jsonb_array_elements(public.trajectoire_objectifs()) x
            where x ->> 'titre' = 'Ventes du mois') = 1, 'un point par mois de la période');

-- 4. Archivage et journal (3)
select lives_ok($$update public.objectifs set archived_at = now() where titre = 'Encaissements du mois'$$,
                'responsable : archive (corbeille)');
select is(jsonb_array_length(public.trajectoire_objectifs(true)), 1, 'l''objectif archivé reste consultable');
reset role;
select ok(exists(select 1 from public.audit_log where table_name = 'objectifs'), 'changements journalisés');

-- 5. Sans accès au sous-espace : refusé (1)
select set_config('request.jwt.claims', '', true);
select throws_ok($$select public.trajectoire_objectifs()$$, '42501', null, 'non connecté : refusé');

select * from finish();
rollback;
