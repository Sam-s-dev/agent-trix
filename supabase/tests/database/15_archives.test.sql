-- Tests : archive numérique (droits par rôle, corbeille, verrou, historique, favoris, stockage).
begin;
create extension if not exists pgtap with schema extensions;
select plan(15);

insert into auth.users (id, email) values
  ('c1500000-0000-0000-0000-000000000001', 'resp@arch.test'),
  ('c1500000-0000-0000-0000-000000000002', 'com@arch.test'),
  ('c1500000-0000-0000-0000-000000000003', 'com2@arch.test'),
  ('c1500000-0000-0000-0000-000000000004', 'tech@arch.test');
insert into public.members (id, email, full_name, role_id) values
  ('c1500000-0000-0000-0000-000000000001', 'resp@arch.test', 'Resp', 'resp_commercial'),
  ('c1500000-0000-0000-0000-000000000002', 'com@arch.test',  'Com',  'commercial'),
  ('c1500000-0000-0000-0000-000000000003', 'com2@arch.test', 'Com2', 'commercial'),
  ('c1500000-0000-0000-0000-000000000004', 'tech@arch.test', 'Tech', 'technique');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- 1. Dépôt (limité) ; rôle sans accès refusé (2)
select pg_temp.se_connecter('c1500000-0000-0000-0000-000000000002');
select lives_ok($$insert into public.documents (id, space_id, type, titre, tags)
                  values ('c1500000-0000-0000-0000-0000000000d1', 'ventes_crm', 'contrat', 'Contrat Kaloum', '{vip}')$$,
                'commercial : dépose dans Ventes et CRM');
reset role;
select pg_temp.se_connecter('c1500000-0000-0000-0000-000000000004');
select throws_ok($$insert into public.documents (space_id, type, titre) values ('ventes_crm', 'autre', 'X')$$,
                 '42501', null, 'technique : ne dépose pas dans Ventes et CRM');
select is((select count(*)::int from public.documents where id = 'c1500000-0000-0000-0000-0000000000d1'), 0,
          'technique : ne voit pas le document');
reset role;

-- 2. Recherche plein texte en français (1)
select pg_temp.se_connecter('c1500000-0000-0000-0000-000000000003');
select is((select count(*)::int from public.documents where recherche @@ websearch_to_tsquery('french', 'contrats kaloum')), 1,
          'recherche : pluriel et mot trouvés');

-- 3. Limité : pas le document d'un autre ; ni épingle ni corbeille (3)
update public.documents set titre = 'Piraté' where id = 'c1500000-0000-0000-0000-0000000000d1';
reset role;
select is((select titre from public.documents where id = 'c1500000-0000-0000-0000-0000000000d1'), 'Contrat Kaloum',
          'limité : ne modifie pas le document d''un autre');
select pg_temp.se_connecter('c1500000-0000-0000-0000-000000000002');
select throws_ok($$update public.documents set epingle_le = now() where id = 'c1500000-0000-0000-0000-0000000000d1'$$,
                 '42501', null, 'limité : n''épingle pas');
select throws_ok($$update public.documents set supprime_le = now() where id = 'c1500000-0000-0000-0000-0000000000d1'$$,
                 '42501', null, 'limité : pas de corbeille');

-- 4. Historique (1)
update public.documents set description = 'Signé' where id = 'c1500000-0000-0000-0000-0000000000d1';
reset role;
select is((select count(*)::int from public.document_versions where document_id = 'c1500000-0000-0000-0000-0000000000d1'), 1,
          'modification : version précédente conservée');

-- 5. Corbeille (total) : invisible pour les autres, jamais supprimé (3)
select pg_temp.se_connecter('c1500000-0000-0000-0000-000000000001', 'aal2');
update public.documents set supprime_le = now() where id = 'c1500000-0000-0000-0000-0000000000d1';
select throws_ok($$delete from public.documents where id = 'c1500000-0000-0000-0000-0000000000d1'$$,
                 '42501', null, 'aucune suppression définitive');
reset role;
select pg_temp.se_connecter('c1500000-0000-0000-0000-000000000002');
select is((select count(*)::int from public.documents where id = 'c1500000-0000-0000-0000-0000000000d1'), 0,
          'corbeille : invisible pour un accès limité');
reset role;
select is((select supprime_par from public.documents where id = 'c1500000-0000-0000-0000-0000000000d1'),
          'c1500000-0000-0000-0000-000000000001'::uuid, 'corbeille : auteur noté');

-- 6. Verrou (2) — posé par une tâche système (aucun membre connecté)
select set_config('request.jwt.claims', '', true);
update public.documents set supprime_le = null, verrouille = true where id = 'c1500000-0000-0000-0000-0000000000d1';
select pg_temp.se_connecter('c1500000-0000-0000-0000-000000000001', 'aal2');
select throws_ok($$update public.documents set montant_gnf = 1 where id = 'c1500000-0000-0000-0000-0000000000d1'$$,
                 'P0001', null, 'verrouillé : contenu figé');
select throws_ok($$update public.documents set verrouille = false where id = 'c1500000-0000-0000-0000-0000000000d1'$$,
                 '42501', null, 'verrou : ne se retire pas');
reset role;

-- 7. Favoris personnels (1)
select pg_temp.se_connecter('c1500000-0000-0000-0000-000000000003');
select is(public.basculer_favori('c1500000-0000-0000-0000-0000000000d1'), true, 'favori ajouté');
reset role;

-- 8. Stockage privé (1)
select is((select public from storage.buckets where id = 'archives'), false, 'stockage des archives privé');

select * from finish();
rollback;
