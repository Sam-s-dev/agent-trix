-- Tests de l'étape 10 : surveillance (résumé du matin, signalements).
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

insert into auth.users (id, email) values
  ('b1000000-0000-0000-0000-0000000000ad', 'admin@surv.test'),
  ('b1000000-0000-0000-0000-0000000000c1', 'com1@surv.test'),
  ('b1000000-0000-0000-0000-0000000000c2', 'com2@surv.test');
insert into public.members (id, email, full_name, role_id) values
  ('b1000000-0000-0000-0000-0000000000ad', 'admin@surv.test', 'Admin', 'administrateur'),
  ('b1000000-0000-0000-0000-0000000000c1', 'com1@surv.test',  'Com1',  'commercial'),
  ('b1000000-0000-0000-0000-0000000000c2', 'com2@surv.test',  'Com2',  'commercial');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- Les membres n'ont aucun accès aux fonctions et tables de surveillance.
select pg_temp.se_connecter('b1000000-0000-0000-0000-0000000000c1');
select throws_ok($$select public.surveillance_resume_quotidien()$$, '42501', null, 'un membre ne lance pas la surveillance');
select throws_ok($$select public.surveillance_signaler('mail', 'x', 'b1000000-0000-0000-0000-0000000000c2', 'info', 'faux', 'faux')$$,
                 '42501', null, 'un membre ne fabrique pas de signalement');
select throws_ok($$select * from public.trix_signalements$$, '42501', null, 'signalements illisibles pour un membre');
reset role;

-- Une opportunité de com1 sans suivi depuis 10 jours ; une récente de com2.
insert into public.companies (id, name, owner_id, created_by) values
  ('b1100000-0000-0000-0000-000000000001', 'Client Surveillance', 'b1000000-0000-0000-0000-0000000000c1', 'b1000000-0000-0000-0000-0000000000c1');
insert into public.deals (title, company_id, product_id, owner_id, created_by, created_at, updated_at, amount_gnf) values
  ('Affaire endormie', 'b1100000-0000-0000-0000-000000000001', (select id from public.products where archived_at is null limit 1),
   'b1000000-0000-0000-0000-0000000000c1', 'b1000000-0000-0000-0000-0000000000c1', now() - interval '10 days', now() - interval '10 days', 1000),
  ('Affaire récente', 'b1100000-0000-0000-0000-000000000001', (select id from public.products where archived_at is null limit 1),
   'b1000000-0000-0000-0000-0000000000c2', 'b1000000-0000-0000-0000-0000000000c2', now(), now(), 1000);

-- Une demande « grande » de com1 attend une décision.
insert into public.agent_actions (requested_by, tool, space_id, summary, payload, level, status, recipients, idempotency_key)
values ('b1000000-0000-0000-0000-0000000000c1', 'GMAIL_SEND_EMAIL', 'prospection', 'Relance',
        '{"recipient_email":"x@client.gn"}', 'grand', 'en_attente', array['x@client.gn'], 'surv-test-1');

select ok(public.surveillance_resume_quotidien() >= 2, 'le résumé part (au moins com1 et l''administrateur)');
select ok(exists (select 1 from public.notifications n where n.member_id = 'b1000000-0000-0000-0000-0000000000c1'
                  and n.title = 'Votre résumé du jour' and n.body like '%Affaire endormie%'),
          'com1 : son opportunité sans suivi est signalée');
select ok(not exists (select 1 from public.notifications n where n.member_id = 'b1000000-0000-0000-0000-0000000000c1'
                      and n.body like '%attendent votre décision%'),
          'com1 : sa propre demande ne lui est pas présentée comme « à trancher »');
select ok(exists (select 1 from public.notifications n where n.member_id = 'b1000000-0000-0000-0000-0000000000ad'
                  and n.title = 'Votre résumé du jour' and n.body like '%attendent votre décision%'),
          'administrateur : la demande à trancher est signalée');
select ok(not exists (select 1 from public.notifications n where n.member_id = 'b1000000-0000-0000-0000-0000000000c2'
                      and n.title = 'Votre résumé du jour'),
          'com2 : rien à signaler, aucune notification (pas de bruit)');
select is(public.surveillance_resume_quotidien(), 0, 'une seule fois par jour (pas de doublon)');
select ok(exists (select 1 from public.audit_log where table_name = 'trix_signalements' and actor_type = 'trix'),
          'les signalements sont journalisés au nom de TRIX');

-- Signalement de mail : unique, et rien pendant la pause.
select ok(public.surveillance_signaler('mail', 'msg-1', 'b1000000-0000-0000-0000-0000000000c1', 'info', 'Nouveau mail', 'Objet : x'),
          'premier signalement');
select ok(not public.surveillance_signaler('mail', 'msg-1', 'b1000000-0000-0000-0000-0000000000c1', 'info', 'Nouveau mail', 'Objet : x'),
          'même mail : pas de doublon');
update public.agent_settings set paused = true where id = 1;
select ok(not public.surveillance_signaler('mail', 'msg-2', 'b1000000-0000-0000-0000-0000000000c1', 'info', 'Nouveau mail', 'Objet : y'),
          'pause : aucun signalement');
select is(public.surveillance_resume_quotidien(), 0, 'pause : aucun résumé');
update public.agent_settings set paused = false where id = 1;

-- Membre suspendu : plus rien.
update public.members set status = 'suspendu' where id = 'b1000000-0000-0000-0000-0000000000c2';
select ok(not public.surveillance_signaler('mail', 'msg-3', 'b1000000-0000-0000-0000-0000000000c2', 'info', 'x', 'y'),
          'membre suspendu : aucun signalement');

select * from finish();
rollback;
