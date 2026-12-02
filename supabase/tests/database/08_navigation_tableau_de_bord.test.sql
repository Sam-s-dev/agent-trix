-- Tests de l'étape 7 : menu (barre latérale) et tableau de bord.
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

insert into auth.users (id, email) values
  ('f0000000-0000-0000-0000-0000000000ad', 'admin@nav.test'),
  ('f0000000-0000-0000-0000-0000000000c1', 'com1@nav.test'),
  ('f0000000-0000-0000-0000-0000000000c2', 'com2@nav.test');
insert into public.members (id, email, full_name, role_id) values
  ('f0000000-0000-0000-0000-0000000000ad', 'admin@nav.test', 'Admin', 'administrateur'),
  ('f0000000-0000-0000-0000-0000000000c1', 'com1@nav.test',  'Com1',  'commercial'),
  ('f0000000-0000-0000-0000-0000000000c2', 'com2@nav.test',  'Com2',  'commercial');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

create temp table nav (role text, menu jsonb);
grant select, insert on nav to authenticated;

-- ---------------------------------------------------------------- menu
select pg_temp.se_connecter('f0000000-0000-0000-0000-0000000000ad', 'aal2');
insert into nav values ('admin', public.ma_navigation());
reset role;
select pg_temp.se_connecter('f0000000-0000-0000-0000-0000000000c1');
insert into nav values ('commercial', public.ma_navigation());
reset role;
select pg_temp.se_connecter('f0000000-0000-0000-0000-0000000000ad');  -- sans double vérification
insert into nav values ('admin_aal1', public.ma_navigation());
reset role;

select is((select jsonb_array_length(menu) from nav where role = 'admin'),
          (select count(*)::int from public.spaces where archived_at is null),
          'administrateur : tous les grands espaces');
select is((select array_agg(e ->> 'id' order by ord) from nav, jsonb_array_elements(menu) with ordinality x(e, ord) where role = 'admin'),
          (select array_agg(id order by position) from public.spaces where archived_at is null),
          'les espaces suivent l''ordre défini dans les données');
select is((select sum(jsonb_array_length(e -> 'sous_espaces'))::int from nav, jsonb_array_elements(menu) e where role = 'admin'),
          (select count(*)::int from public.sub_spaces ss join public.spaces s on s.id = ss.space_id
            where ss.archived_at is null and s.archived_at is null),
          'administrateur : tous les sous-espaces');
select is((select count(*)::int from nav, jsonb_array_elements(menu) e where role = 'admin' and e ->> 'icone' is null), 0,
          'chaque espace du menu a son icône');
select ok((select jsonb_array_length(menu) from nav where role = 'commercial')
          < (select jsonb_array_length(menu) from nav where role = 'admin'),
          'commercial : moins d''espaces que l''administrateur');
select is((select jsonb_array_length(menu) from nav where role = 'admin_aal1'), 0,
          'administrateur sans double vérification : menu vide');

-- Aucun espace ni sous-espace interdit n'apparaît (vérifié avec les droits du commercial).
select pg_temp.se_connecter('f0000000-0000-0000-0000-0000000000c1');
select is((select count(*)::int from nav, jsonb_array_elements(menu) e, jsonb_array_elements(e -> 'sous_espaces') ss
            where role = 'commercial' and public.mon_acces_sous_espace(ss ->> 'id') = 'aucun'), 0,
          'commercial : aucun sous-espace interdit dans le menu');
select is((select count(*)::int from nav, jsonb_array_elements(menu) e
            where role = 'commercial' and e ->> 'acces' = 'aucun' and jsonb_array_length(e -> 'sous_espaces') = 0), 0,
          'commercial : aucun espace vide ou interdit dans le menu');
select ok(not exists (select 1 from nav, jsonb_array_elements(menu) e where role = 'commercial' and e ->> 'id' = 'administration'),
          'commercial : pas d''Administration');
reset role;

-- Piloté par les données : un sous-espace archivé disparaît, un renommage apparaît.
update public.sub_spaces set archived_at = now()
 where id = (select ss.id from public.sub_spaces ss where ss.space_id = 'prospection' order by position limit 1);
update public.spaces set name = 'Prospection (renommée)' where id = 'prospection';
select pg_temp.se_connecter('f0000000-0000-0000-0000-0000000000ad', 'aal2');
select is((select jsonb_array_length(e -> 'sous_espaces') from jsonb_array_elements(public.ma_navigation()) e where e ->> 'id' = 'prospection'),
          (select count(*)::int from public.sub_spaces where space_id = 'prospection' and archived_at is null),
          'un sous-espace archivé disparaît du menu');
select is((select e ->> 'nom' from jsonb_array_elements(public.ma_navigation()) e where e ->> 'id' = 'prospection'),
          'Prospection (renommée)', 'un renommage apparaît sans changer le code');
reset role;

-- Membre suspendu : menu vide.
update public.members set status = 'suspendu' where id = 'f0000000-0000-0000-0000-0000000000c2';
select pg_temp.se_connecter('f0000000-0000-0000-0000-0000000000c2');
select is(jsonb_array_length(public.ma_navigation()), 0, 'membre suspendu : menu vide');
select throws_ok($$select public.mon_tableau_de_bord()$$, '42501', null, 'membre suspendu : pas de tableau de bord');
reset role;

-- ---------------------------------------------------------------- tableau de bord
-- Une demande « grande » de com1 attend une décision.
insert into public.agent_actions (requested_by, tool, space_id, summary, payload, level, status, recipients, idempotency_key)
values ('f0000000-0000-0000-0000-0000000000c1', 'GMAIL_SEND_EMAIL', 'prospection', 'Relance',
        '{"recipient_email":"x@client.gn"}', 'grand', 'en_attente', array['x@client.gn'], 'nav-test-1');

select pg_temp.se_connecter('f0000000-0000-0000-0000-0000000000c1');
select is((public.mon_tableau_de_bord() ->> 'approbations_a_decider')::int, 0,
          'le demandeur ne compte pas sa propre demande à trancher (quatre yeux)');
select ok((public.mon_tableau_de_bord() -> 'mes_actions_7_jours' ->> 'en_attente')::int >= 1,
          'le demandeur voit sa demande en attente');
select ok(not (public.mon_tableau_de_bord() -> 'badges' ? 'administration'),
          'commercial : pas de compteur Administration');
reset role;

select pg_temp.se_connecter('f0000000-0000-0000-0000-0000000000ad', 'aal2');
select ok((public.mon_tableau_de_bord() ->> 'approbations_a_decider')::int >= 1,
          'l''administrateur voit la demande à trancher');
select ok((public.mon_tableau_de_bord() -> 'badges' ->> 'approbations')::int >= 1,
          'badge « Approbations » dans le menu');
select ok(public.mon_tableau_de_bord() -> 'pipeline' is not null, 'administrateur : pipeline présent');
reset role;

select * from finish();
rollback;
