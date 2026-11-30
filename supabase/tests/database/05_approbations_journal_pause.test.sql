-- Tests de l'étape 4 : journal infalsifiable, niveaux, approbations, pause, exécution, échéances.
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

insert into auth.users (id, email) values
  ('c0000000-0000-0000-0000-0000000000ad', 'admin@app.test'),
  ('c0000000-0000-0000-0000-0000000000e5', 'resp@app.test'),
  ('c0000000-0000-0000-0000-0000000000c1', 'com1@app.test'),
  ('c0000000-0000-0000-0000-0000000000c2', 'com2@app.test'),
  ('c0000000-0000-0000-0000-0000000000f1', 'fin@app.test'),
  ('c0000000-0000-0000-0000-0000000000e1', 'tech@app.test');
insert into public.members (id, email, full_name, role_id) values
  ('c0000000-0000-0000-0000-0000000000ad', 'admin@app.test', 'Admin', 'administrateur'),
  ('c0000000-0000-0000-0000-0000000000e5', 'resp@app.test',  'Resp',  'resp_commercial'),
  ('c0000000-0000-0000-0000-0000000000c1', 'com1@app.test',  'Com1',  'commercial'),
  ('c0000000-0000-0000-0000-0000000000c2', 'com2@app.test',  'Com2',  'commercial'),
  ('c0000000-0000-0000-0000-0000000000f1', 'fin@app.test',   'Fin',   'finance'),
  ('c0000000-0000-0000-0000-0000000000e1', 'tech@app.test',  'Tech',  'technique');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

-- Création d'une action comme le ferait le serveur (après classement).
create function pg_temp.action(p_par uuid, p_espace text, p_niveau public.action_level,
                               p_dest text[] default '{}', p_externe boolean default false)
returns uuid language plpgsql as $$
declare v uuid;
begin
  insert into public.agent_actions (requested_by, tool, space_id, summary, payload, level,
                                    recipients, external_trigger, idempotency_key)
  values (p_par, 'trix.test_envoi', p_espace, 'Action de test', jsonb_build_object('texte', 'Bonjour'),
          p_niveau, p_dest, p_externe, gen_random_uuid()::text)
  returning id into v;
  return v;
end;
$$;

-- =====================================================================================
-- 1. Journal d'audit
-- =====================================================================================
select ok((select count(*) > 0 from public.audit_log where table_name = 'members'
            and record_id = 'c0000000-0000-0000-0000-0000000000c1'),
          'la création d''un membre est journalisée automatiquement');
select is((select valide from public.verifier_journal()), true, 'la chaîne du journal est intacte');
select throws_ok($$update public.audit_log set action = 'falsifie' where id = (select max(id) from public.audit_log)$$,
                 '42501', null, 'le journal ne se modifie pas (même par le propriétaire)');
select throws_ok($$delete from public.audit_log$$, '42501', null, 'le journal ne s''efface pas');
select throws_ok($$truncate public.audit_log$$, '42501', null, 'le journal ne se vide pas');
select ok(not exists (select 1 from public.audit_log where details ? 'token_hash'),
          'aucune empreinte de jeton dans le journal');

select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000c1');
select is((select count(*)::int from public.audit_log), 0, 'commercial : ne lit pas le journal');
select throws_ok($$select * from public.verifier_journal()$$, '42501', null, 'commercial : ne vérifie pas le journal');
reset role;
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000e5', 'aal2');
select ok((select count(*) > 0 from public.audit_log), 'responsable commercial : lit le journal');
reset role;

-- =====================================================================================
-- 2. Niveaux : la base ne fait que relever
-- =====================================================================================
select set_config('request.jwt.claims', '', true);

create temp table t (nom text primary key, id uuid);
grant select on t to authenticated, service_role;  -- table de travail du test uniquement
insert into t values ('externe', pg_temp.action('c0000000-0000-0000-0000-0000000000c1', 'prospection', 'petit', '{}', true));
select results_eq($$select level::text, status::text from public.agent_actions where id = (select id from t where nom = 'externe')$$,
                  $$values ('moyen', 'programmee')$$, 'contenu externe : jamais « petit » (relevé en moyen)');
select ok((select execute_after between now() + interval '299 seconds' and now() + interval '301 seconds'
             from public.agent_actions where id = (select id from t where nom = 'externe')),
          'moyen : délai d''annulation de 5 minutes');

insert into t values ('six', pg_temp.action('c0000000-0000-0000-0000-0000000000c1', 'prospection', 'moyen',
                                            array['a@x.gn','b@x.gn','c@x.gn','d@x.gn','e@x.gn','f@x.gn']));
select is((select level::text from public.agent_actions where id = (select id from t where nom = 'six')), 'grand',
          'plus de 5 destinataires : relevé en « grand »');

update public.agent_settings set plafond_moyen_membre_heure = 1 where id = 1;
insert into t values ('plafond', pg_temp.action('c0000000-0000-0000-0000-0000000000c1', 'prospection', 'moyen'));
select is((select level::text from public.agent_actions where id = (select id from t where nom = 'plafond')), 'grand',
          'plafond horaire du membre atteint : relevé en « grand »');
update public.agent_settings set plafond_moyen_membre_heure = 20 where id = 1;

insert into t values ('interdit', pg_temp.action('c0000000-0000-0000-0000-0000000000c1', 'prospection', 'interdit'));
select is((select status::text from public.agent_actions where id = (select id from t where nom = 'interdit')), 'bloquee',
          'interdit : bloquée');
select ok(exists (select 1 from public.notifications where action_id = (select id from t where nom = 'interdit')
                    and member_id = 'c0000000-0000-0000-0000-0000000000ad' and level = 'urgent'),
          'interdit : l''administrateur reçoit une alerte urgente');
select is((select public.commencer_execution((select id from t where nom = 'interdit')) ->> 'raison'), 'non_executable',
          'une action interdite ne s''exécute jamais');
select throws_ok($$update public.agent_actions set level = 'petit' where id = (select id from t where nom = 'six')$$,
                 '42501', null, 'le niveau ne s''abaisse jamais');

-- =====================================================================================
-- 3. Approbations
-- =====================================================================================
insert into t values ('grand_com1', pg_temp.action('c0000000-0000-0000-0000-0000000000c1', 'prospection', 'grand'));
select ok((select expires_at between now() + interval '23 hours 59 minutes' and now() + interval '24 hours 1 minute'
             from public.agent_actions where id = (select id from t where nom = 'grand_com1')),
          'grand : expire après 24 heures');
select ok(exists (select 1 from public.notifications where action_id = (select id from t where nom = 'grand_com1')
                    and member_id = 'c0000000-0000-0000-0000-0000000000e5' and level = 'a_valider'),
          'le responsable commercial est prévenu qu''une décision est attendue');
select ok(not exists (select 1 from public.notifications where action_id = (select id from t where nom = 'grand_com1')
                        and member_id = 'c0000000-0000-0000-0000-0000000000f1'),
          'la finance n''est pas prévenue d''une action commerciale');
select is((select public.commencer_execution((select id from t where nom = 'grand_com1')) ->> 'raison'), 'non_executable',
          'grand non approuvée : jamais exécutée');

select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000c2');
select is((select count(*)::int from public.agent_actions where id = (select id from t where nom = 'grand_com1')), 0,
          'un autre commercial ne voit pas la demande');
select throws_ok(format($$select public.decider_action(%L, 'approuver')$$, (select id from t where nom = 'grand_com1')),
                 '42501', null, 'un commercial ne peut pas approuver');
reset role;
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000c1');
select is((select count(*)::int from public.agent_actions where id = (select id from t where nom = 'grand_com1')), 1,
          'le demandeur voit sa demande');
reset role;
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000f1', 'aal2');
select throws_ok(format($$select public.decider_action(%L, 'approuver')$$, (select id from t where nom = 'grand_com1')),
                 '42501', null, 'la finance n''approuve pas une action commerciale');
reset role;

-- Le responsable approuve en modifiant le texte : l'empreinte approuvée est celle du texte final.
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000e5', 'aal2');
select is(public.decider_action((select id from t where nom = 'grand_com1'), 'approuver', 'OK corrigé',
                                '{"texte": "Bonjour Madame"}'::jsonb)::text,
          'approuvee', 'le responsable commercial approuve (avec modification)');
reset role;
select ok((select approved_hash = payload_hash and payload ->> 'texte' = 'Bonjour Madame'
             from public.agent_actions where id = (select id from t where nom = 'grand_com1')),
          'l''approbation porte sur l''empreinte du contenu final');
select throws_ok($$update public.agent_actions set payload = '{"texte": "Piégé"}' where id = (select id from t where nom = 'grand_com1')$$,
                 '42501', null, 'après approbation, le contenu ne peut plus changer');

-- Quatre yeux.
insert into t values ('grand_resp', pg_temp.action('c0000000-0000-0000-0000-0000000000e5', 'prospection', 'grand'));
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000e5', 'aal2');
select throws_ok(format($$select public.decider_action(%L, 'approuver')$$, (select id from t where nom = 'grand_resp')),
                 '42501', null, 'quatre yeux : on n''approuve pas sa propre demande');
reset role;
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000ad', 'aal2');
select is(public.decider_action((select id from t where nom = 'grand_resp'), 'refuser', 'Pas maintenant')::text,
          'refusee', 'l''administrateur peut refuser');
reset role;

-- Domaines : finance → facturation, technique → technique.
insert into t values ('facture', pg_temp.action('c0000000-0000-0000-0000-0000000000ad', 'facturation', 'grand'));
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000f1', 'aal2');
select is(public.decider_action((select id from t where nom = 'facture'), 'approuver')::text, 'approuvee',
          'la finance approuve une action de facturation');
reset role;
insert into t values ('tech', pg_temp.action('c0000000-0000-0000-0000-0000000000ad', 'technique', 'grand'));
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000e1');
select is(public.decider_action((select id from t where nom = 'tech'), 'approuver')::text, 'approuvee',
          'la technique approuve une action technique');
reset role;

-- =====================================================================================
-- 4. Exécution
-- =====================================================================================
select is((select public.commencer_execution((select id from t where nom = 'grand_com1')) ->> 'ok'), 'true',
          'approuvée : exécution autorisée');
select is(public.terminer_execution((select id from t where nom = 'grand_com1'), true, '{"message_id": "x"}')::text,
          'executee', 'exécution terminée');
select is((select public.commencer_execution((select id from t where nom = 'grand_com1')) ->> 'raison'), 'non_executable',
          'une action ne s''exécute qu''une fois');
select throws_ok($$update public.agent_actions set status = 'prete' where id = (select id from t where nom = 'grand_com1')$$,
                 '42501', null, 'transition interdite refusée');

select is((select public.commencer_execution((select id from t where nom = 'externe')) ->> 'raison'), 'non_executable',
          'moyen : pas avant la fin du délai d''annulation');

-- Nouvel essai espacé, puis échec définitif après 3 tentatives.
insert into t values ('petit', pg_temp.action('c0000000-0000-0000-0000-0000000000c1', 'prospection', 'petit'));
select is((select public.commencer_execution((select id from t where nom = 'petit')) ->> 'ok'), 'true', 'petit : exécution immédiate');
select is(public.terminer_execution((select id from t where nom = 'petit'), false, null, 'Gmail ne répond pas', true)::text,
          'a_reessayer', 'outil indisponible : nouvel essai prévu');
select public.commencer_execution((select id from t where nom = 'petit'));
select public.terminer_execution((select id from t where nom = 'petit'), false, null, 'toujours rien', true);
select public.commencer_execution((select id from t where nom = 'petit'));
select is(public.terminer_execution((select id from t where nom = 'petit'), false, null, 'toujours rien', true)::text,
          'echec', 'après 3 tentatives : échec définitif');

-- Droits retirés entre-temps : rien ne part.
insert into t values ('retire', pg_temp.action('c0000000-0000-0000-0000-0000000000c2', 'prospection', 'petit'));
update public.members set status = 'suspendu' where id = 'c0000000-0000-0000-0000-0000000000c2';
select is((select public.commencer_execution((select id from t where nom = 'retire')) ->> 'raison'), 'droits_retires',
          'demandeur suspendu : l''action ne part pas');
select is((select status::text from public.agent_actions where id = (select id from t where nom = 'retire')), 'annulee',
          'et elle est annulée');

-- =====================================================================================
-- 5. Bouton pause
-- =====================================================================================
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000e5', 'aal2');
select throws_ok($$select public.definir_pause(true)$$, '42501', null, 'seul l''administrateur met TRIX en pause');
reset role;
insert into t values ('avant_pause', pg_temp.action('c0000000-0000-0000-0000-0000000000c1', 'prospection', 'petit'));
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000ad', 'aal2');
select is(public.definir_pause(true), true, 'l''administrateur met TRIX en pause');
reset role;
select is((select public.commencer_execution((select id from t where nom = 'avant_pause')) ->> 'raison'), 'pause',
          'en pause : aucune exécution');
select throws_ok($$select pg_temp.action('c0000000-0000-0000-0000-0000000000c1', 'prospection', 'petit')$$,
                 'P0001', null, 'en pause : aucune nouvelle action');
select ok(exists (select 1 from public.audit_log where table_name = 'agent_settings' and details ? 'paused'),
          'la mise en pause est journalisée');
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000ad', 'aal2');
select is(public.definir_pause(false), false, 'reprise');
reset role;
select is((select public.commencer_execution((select id from t where nom = 'avant_pause')) ->> 'ok'), 'true',
          'après la reprise : exécution possible');

-- =====================================================================================
-- 6. Annulation
-- =====================================================================================
insert into t values ('a_annuler', pg_temp.action('c0000000-0000-0000-0000-0000000000c1', 'prospection', 'moyen'));
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000c1');
select is(public.annuler_action((select id from t where nom = 'a_annuler'))::text, 'annulee',
          'le demandeur annule pendant le délai');
select throws_ok(format($$select public.annuler_action(%L)$$, (select id from t where nom = 'grand_com1')),
                 'P0001', null, 'une action exécutée ne s''annule plus');
reset role;

-- =====================================================================================
-- 7. Échéances : rappel 4 h, escalade 12 h, expiration 24 h (jamais d'exécution)
-- =====================================================================================
insert into t values ('vieille', pg_temp.action('c0000000-0000-0000-0000-0000000000c1', 'prospection', 'grand'));
alter table public.agent_actions disable trigger actions_avant_maj;
update public.agent_actions set created_at = now() - interval '13 hours'
 where id = (select id from t where nom = 'vieille');
alter table public.agent_actions enable trigger actions_avant_maj;
select ok((public.traiter_echeances() ->> 'rappels')::int >= 1, 'les rappels sont traités');
select isnt((select reminded_at from public.agent_actions where id = (select id from t where nom = 'vieille')), null,
            'rappel envoyé après 4 h');
select ok(exists (select 1 from public.notifications where action_id = (select id from t where nom = 'vieille')
                    and member_id = 'c0000000-0000-0000-0000-0000000000ad' and level = 'urgent'),
          'escalade à l''administrateur après 12 h');

alter table public.agent_actions disable trigger actions_avant_maj;
update public.agent_actions set expires_at = now() - interval '1 minute'
 where id = (select id from t where nom = 'vieille');
alter table public.agent_actions enable trigger actions_avant_maj;
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000e5', 'aal2');
select is(public.decider_action((select id from t where nom = 'vieille'), 'approuver')::text, 'expiree',
          'approuver une demande expirée : refusé, rien n''est envoyé');
reset role;
select is((select status::text from public.agent_actions where id = (select id from t where nom = 'vieille')), 'expiree',
          'la demande reste expirée');

-- =====================================================================================
-- 8. Notifications et privilèges
-- =====================================================================================
select pg_temp.se_connecter('c0000000-0000-0000-0000-0000000000c1');
select ok((select count(*) > 0 from public.notifications), 'le commercial voit ses notifications');
select is((select count(*)::int from public.notifications
            where member_id <> 'c0000000-0000-0000-0000-0000000000c1'), 0, 'et seulement les siennes');
select lives_ok($$update public.notifications set read_at = now()$$, 'il les marque comme lues');
select throws_ok($$update public.notifications set title = 'x'$$, '42501', null, 'il ne peut rien y modifier d''autre');
select throws_ok($$insert into public.agent_actions (requested_by, tool, space_id, summary, payload, level, idempotency_key)
                   values ('c0000000-0000-0000-0000-0000000000c1', 'x', 'prospection', 'x', '{}', 'petit', 'abcdefgh1')$$,
                 '42501', null, 'un membre ne crée pas d''action directement (seul le serveur classe)');
reset role;

set local role service_role;
select throws_ok($$update public.agent_actions set status = 'approuvee'$$, '42501', null,
                 'même le serveur ne change pas un statut directement');
select throws_ok($$insert into public.audit_log (occurred_at, actor_type, action, hash) values (now(), 'systeme', 'x', repeat('a', 64))$$,
                 '42501', null, 'même le serveur n''écrit pas directement dans le journal');
reset role;

-- =====================================================================================
-- 9. Détection d'une falsification (en contournant volontairement la protection)
-- =====================================================================================
select set_config('request.jwt.claims', '', true);
alter table public.audit_log disable trigger journal_immuable_ligne;
update public.audit_log set action = 'falsifie' where id = (select min(id) from public.audit_log where table_name = 'members');
alter table public.audit_log enable trigger journal_immuable_ligne;
select is((select valide from public.verifier_journal()), false, 'une ligne falsifiée est détectée par la vérification');

select * from finish();
rollback;
