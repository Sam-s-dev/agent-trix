-- Tests : journal des activités calculé avec les droits du membre, filtres, statistiques.
begin;
create extension if not exists pgtap with schema extensions;
select plan(12);

insert into auth.users (id, email) values
  ('c6000000-0000-0000-0000-0000000000c1', 'com1@ha.test'),
  ('c6000000-0000-0000-0000-0000000000c2', 'com2@ha.test'),
  ('c6000000-0000-0000-0000-0000000000a1', 'adm@ha.test'),
  ('c6000000-0000-0000-0000-0000000000e1', 'tech@ha.test');
insert into public.members (id, email, full_name, role_id) values
  ('c6000000-0000-0000-0000-0000000000c1', 'com1@ha.test', 'Aïssatou Barry', 'commercial'),
  ('c6000000-0000-0000-0000-0000000000c2', 'com2@ha.test', 'Mamadou Sow', 'commercial'),
  ('c6000000-0000-0000-0000-0000000000a1', 'adm@ha.test', 'Adm', 'administrateur'),
  ('c6000000-0000-0000-0000-0000000000e1', 'tech@ha.test', 'Tech', 'technique');
insert into public.products (id, name, position, code) values ('produit_hatest', 'Produit HA', 93, 'HAT');
insert into public.companies (id, name, owner_id, created_by) values
  ('c6010000-0000-0000-0000-000000000001', 'Historique SA', 'c6000000-0000-0000-0000-0000000000c1', 'c6000000-0000-0000-0000-0000000000c1'),
  ('c6010000-0000-0000-0000-000000000002', 'Autre SARL', 'c6000000-0000-0000-0000-0000000000c2', 'c6000000-0000-0000-0000-0000000000c2');
insert into public.deals (id, title, company_id, product_id, owner_id, created_by) values
  ('c6020000-0000-0000-0000-000000000001', 'Projet 100% réseau', 'c6010000-0000-0000-0000-000000000001', 'produit_hatest',
   'c6000000-0000-0000-0000-0000000000c1', 'c6000000-0000-0000-0000-0000000000c1'),
  ('c6020000-0000-0000-0000-000000000002', 'Projet de com2', 'c6010000-0000-0000-0000-000000000002', 'produit_hatest',
   'c6000000-0000-0000-0000-0000000000c2', 'c6000000-0000-0000-0000-0000000000c2');
insert into public.activities (type, subject, body, deal_id, company_id, actor, author_id, occurred_at) values
  ('appel', 'Appel de découverte', 'Besoin : 12 postes', 'c6020000-0000-0000-0000-000000000001',
   'c6010000-0000-0000-0000-000000000001', 'membre', 'c6000000-0000-0000-0000-0000000000c1', now() - interval '2 days'),
  ('email', 'Envoi de la plaquette', '', 'c6020000-0000-0000-0000-000000000001',
   'c6010000-0000-0000-0000-000000000001', 'trix', 'c6000000-0000-0000-0000-0000000000c1', now() - interval '1 day'),
  ('reunion', 'Démo prévue', '', 'c6020000-0000-0000-0000-000000000001',
   'c6010000-0000-0000-0000-000000000001', 'membre', 'c6000000-0000-0000-0000-0000000000c1', now() + interval '3 days'),
  ('appel', 'Vieil appel', '', 'c6020000-0000-0000-0000-000000000001',
   'c6010000-0000-0000-0000-000000000001', 'membre', 'c6000000-0000-0000-0000-0000000000c1', now() - interval '60 days'),
  ('note', 'Note de com2', '', 'c6020000-0000-0000-0000-000000000002',
   'c6010000-0000-0000-0000-000000000002', 'membre', 'c6000000-0000-0000-0000-0000000000c2', now() - interval '1 day');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- 1. Commercial : ses activités seulement, filtres (7)
select pg_temp.se_connecter('c6000000-0000-0000-0000-0000000000c1');
select is((public.historique_activites(30) ->> 'total')::int, 3, 'com1 : 3 activités sur 30 jours (pas celle de com2)');
select is((public.historique_activites(null) ->> 'total')::int, 4, 'com1 : toute la période');
select is((public.historique_activites(30, 'appel') ->> 'total')::int, 1, 'filtre par type');
select is((public.historique_activites(30, null, 'trix') ->> 'total')::int, 1, 'filtre : faites par TRIX');
select is((public.historique_activites(30, p_recherche => '12 postes') -> 'elements' -> 0 ->> 'sujet'),
          'Appel de découverte', 'recherche dans le détail');
select is((public.historique_activites(30, p_recherche => '100%') ->> 'total')::int, 3,
          'recherche : le % est un caractère, pas un joker');
select is((public.historique_activites(30) #>> '{stats,a_venir}')::int, 1, 'une activité à venir');
reset role;

-- 2. Administration : tout, avec noms (2)
select pg_temp.se_connecter('c6000000-0000-0000-0000-0000000000a1', 'aal2');
select ok((select count(*) = 2 from jsonb_array_elements(public.historique_activites(30, p_limite => 200) -> 'elements') x
            where x ->> 'sujet' in ('Note de com2', 'Appel de découverte')), 'admin : les activités de tous les commerciaux');
select ok(exists(select 1 from jsonb_array_elements(public.historique_activites(30) #> '{stats,par_auteur}') x
                  where x ->> 'auteur' = 'Mamadou Sow'), 'statistiques par membre avec le nom');
reset role;

-- 3. Accès (3)
select pg_temp.se_connecter('c6000000-0000-0000-0000-0000000000e1');
select throws_ok($$select public.historique_activites(30)$$, '42501', null, 'technique : pas d''accès aux ventes');
reset role;
select pg_temp.se_connecter('c6000000-0000-0000-0000-0000000000c1');
select throws_ok($$select public.historique_activites(30, 'inconnu')$$, '22023', null, 'type inconnu : refusé');
reset role;
set role anon;
select throws_ok($$select public.historique_activites(30)$$, '42501', null, 'anonyme : pas d''exécution');
reset role;

select * from finish();
rollback;
