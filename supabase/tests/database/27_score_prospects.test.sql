-- Tests : score des prospects (calcul expliqué, températures, baisse, droits, réglages).
begin;
create extension if not exists pgtap with schema extensions;
select plan(22);

insert into auth.users (id, email) values
  ('c9000000-0000-0000-0000-0000000000c1', 'com1@sc.test'),
  ('c9000000-0000-0000-0000-0000000000c2', 'com2@sc.test'),
  ('c9000000-0000-0000-0000-0000000000a1', 'adm@sc.test'),
  ('c9000000-0000-0000-0000-0000000000e1', 'tech@sc.test');
insert into public.members (id, email, full_name, role_id) values
  ('c9000000-0000-0000-0000-0000000000c1', 'com1@sc.test', 'Aïssatou Camara', 'commercial'),
  ('c9000000-0000-0000-0000-0000000000c2', 'com2@sc.test', 'Mamadou Sow', 'commercial'),
  ('c9000000-0000-0000-0000-0000000000a1', 'adm@sc.test', 'Adm', 'administrateur'),
  ('c9000000-0000-0000-0000-0000000000e1', 'tech@sc.test', 'Tech', 'technique');
insert into public.products (id, name, position, code) values ('produit_sctest', 'Produit SC', 96, 'SCT');
insert into public.companies (id, name, city, owner_id, created_by) values
  ('c9000000-0000-0000-0000-00000000e001', 'Pharmacie Score', 'Kindia',
   'c9000000-0000-0000-0000-0000000000c1', 'c9000000-0000-0000-0000-0000000000c1');

-- A : profil complet, BANT tout oui, une réunion et un appel récents → chaud.
insert into public.contacts (id, full_name, job_title, company_id, email, phone, consent, consent_source,
                             qualification, bant_budget, bant_decideur, bant_besoin, bant_delai,
                             owner_id, created_by) values
  ('c9000000-0000-0000-0000-00000000000a', 'Kadiatou Score', 'Directrice générale',
   'c9000000-0000-0000-0000-00000000e001', 'kadiatou@sc.test', '+224620000001', 'oui', 'Salon 2026',
   'qualifie', 'oui', 'oui', 'oui', 'oui',
   'c9000000-0000-0000-0000-0000000000c1', 'c9000000-0000-0000-0000-0000000000c1');
-- B : seulement un e-mail, créé il y a 30 jours, aucun échange → froid.
insert into public.contacts (id, full_name, email, owner_id, created_by, created_at) values
  ('c9000000-0000-0000-0000-00000000000b', 'Ibrahima Froid', 'ibrahima@sc.test',
   'c9000000-0000-0000-0000-0000000000c1', 'c9000000-0000-0000-0000-0000000000c1', now() - interval '30 days');
-- C : échanges il y a 95 jours (comptés il y a 14 jours, plus aujourd'hui) → en baisse.
insert into public.contacts (id, full_name, phone, owner_id, created_by, created_at) values
  ('c9000000-0000-0000-0000-00000000000c', 'Saran Baisse', '+224620000003',
   'c9000000-0000-0000-0000-0000000000c1', 'c9000000-0000-0000-0000-0000000000c1', now() - interval '120 days');
-- E : non qualifié (BANT ignoré).
insert into public.contacts (id, full_name, email, qualification, motif_qualification,
                             bant_budget, bant_decideur, bant_besoin, bant_delai, owner_id, created_by) values
  ('c9000000-0000-0000-0000-00000000000e', 'Non Retenu', 'nr@sc.test', 'non_qualifie', 'Hors cible',
   'oui', 'oui', 'oui', 'oui', 'c9000000-0000-0000-0000-0000000000c1', 'c9000000-0000-0000-0000-0000000000c1');
-- D : prospect de com2 (invisible pour com1) ; F : client (jamais dans le score).
insert into public.contacts (id, full_name, email, owner_id, created_by) values
  ('c9000000-0000-0000-0000-00000000000d', 'Autre Commercial', 'd@sc.test',
   'c9000000-0000-0000-0000-0000000000c2', 'c9000000-0000-0000-0000-0000000000c2');
insert into public.contacts (id, full_name, email, lifecycle_stage, owner_id, created_by) values
  ('c9000000-0000-0000-0000-00000000000f', 'Déjà Client', 'f@sc.test', 'client',
   'c9000000-0000-0000-0000-0000000000c1', 'c9000000-0000-0000-0000-0000000000c1');

insert into public.activities (type, subject, occurred_at, contact_id, author_id) values
  ('reunion', 'Démo', now() - interval '1 hour', 'c9000000-0000-0000-0000-00000000000a', 'c9000000-0000-0000-0000-0000000000c1'),
  ('appel', 'Appel', now() - interval '2 days', 'c9000000-0000-0000-0000-00000000000a', 'c9000000-0000-0000-0000-0000000000c1'),
  ('reunion', 'Ancienne réunion', now() - interval '95 days', 'c9000000-0000-0000-0000-00000000000c', 'c9000000-0000-0000-0000-0000000000c1'),
  ('appel', 'Ancien appel', now() - interval '95 days', 'c9000000-0000-0000-0000-00000000000c', 'c9000000-0000-0000-0000-0000000000c1'),
  ('appel', 'Ancien appel 2', now() - interval '96 days', 'c9000000-0000-0000-0000-00000000000c', 'c9000000-0000-0000-0000-0000000000c1');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;
create function pg_temp.el(j jsonb, nom text) returns jsonb language sql as $$
  select e from jsonb_array_elements(j -> 'elements') e where e ->> 'nom' = nom;
$$;

-- 1. Calcul pour com1 (14)
select pg_temp.se_connecter('c9000000-0000-0000-0000-0000000000c1');
create temp table r1 as select public.scores_prospects() as j;
select is((select (j -> 'compteurs' ->> 'total')::int from r1), 4, 'com1 : ses 4 prospects, ni ceux de com2 ni les clients');
select is((select (pg_temp.el(j, 'Kadiatou Score') ->> 'score')::int from r1), 96,
          'A : 25 (profil) + 35 (BANT) + 20,8 (engagement) + 15 (fraîcheur) = 96');
select is((select pg_temp.el(j, 'Kadiatou Score') ->> 'temperature' from r1), 'chaud', 'A : chaud');
select is((select pg_temp.el(j, 'Kadiatou Score') ->> 'action' from r1), 'creer_opportunite',
          'A : chaud sans opportunité → créer l''opportunité');
select is((select pg_temp.el(j, 'Kadiatou Score') ->> 'score_avant' from r1), null,
          'A : créé aujourd''hui, pas de score d''il y a 14 jours');
select is((select jsonb_array_length(pg_temp.el(j, 'Kadiatou Score') -> 'faits') from r1), 9, 'A : 9 faits expliqués');
select is((select (pg_temp.el(j, 'Ibrahima Froid') ->> 'score')::int from r1), 23,
          'B : 3,75 (e-mail) + 10,5 (BANT inconnu) + 0 + 8,5 (30 jours) = 23');
select is((select pg_temp.el(j, 'Ibrahima Froid') ->> 'action' from r1), 'qualifier', 'B : à qualifier');
select ok((select (pg_temp.el(j, 'Saran Baisse') ->> 'variation')::int <= -10 from r1),
          'C : échanges sortis de la fenêtre de 90 jours → en baisse');
select is((select (pg_temp.el(j, 'Non Retenu') -> 'composantes' ->> 'bant')::numeric from r1), 0::numeric,
          'E : non qualifié, la grille BANT compte 0');
select is((select pg_temp.el(j, 'Non Retenu') ->> 'action' from r1), 'aucune', 'E : aucune action proposée');
select is((public.scores_prospects('en_baisse') -> 'elements' -> 0 ->> 'nom'), 'Saran Baisse', 'filtre « en baisse »');
select is((public.scores_prospects('chaud') ->> 'total')::int, 1, 'filtre « chaud »');
select is((public.scores_prospects(p_recherche => 'pharmacie') ->> 'total')::int, 1, 'recherche par entreprise');

-- 2. Opportunité ouverte (1)
insert into public.deals (title, contact_id, product_id, owner_id)
values ('Pharmacie Score – SC', 'c9000000-0000-0000-0000-00000000000a', 'produit_sctest', 'c9000000-0000-0000-0000-0000000000c1');
select is((pg_temp.el(public.scores_prospects(), 'Kadiatou Score') ->> 'action'), 'suivre',
          'A : opportunité ouverte → simple suivi');

-- 3. Droits et réglages (7)
select is((public.scores_prospects() -> 'reglages' ->> 'peut_regler')::boolean, false, 'commercial : ne règle pas');
select throws_ok($$select public.regler_score(25, 35, 25, 15, 60, 30, 60, 10)$$, '42501', null,
                 'commercial : réglage refusé');
update public.score_reglages set seuil_chaud = 50 where id = 1;
select is((select seuil_chaud::int from public.score_reglages), 70, 'commercial : modification directe de la table sans effet');
select throws_ok($$select public.scores_prospects('brulant')$$, '22023', null, 'paramètre invalide refusé');
select pg_temp.se_connecter('c9000000-0000-0000-0000-0000000000e1');
select throws_ok($$select public.scores_prospects()$$, '42501', null, 'technique : pas d''accès au score');
select pg_temp.se_connecter('c9000000-0000-0000-0000-0000000000a1', 'aal2');
select throws_ok($$select public.regler_score(30, 35, 25, 15, 70, 40, 60, 10)$$, 'P0001', null,
                 'poids dont le total n''est pas 100 : refusé');
select public.regler_score(25, 35, 25, 15, 70, 20, 60, 10);
select is((pg_temp.el(public.scores_prospects(), 'Ibrahima Froid') ->> 'temperature'), 'tiede',
          'seuil « tiède » abaissé à 20 : B (23) devient tiède');
reset role;

select * from finish();
rollback;
