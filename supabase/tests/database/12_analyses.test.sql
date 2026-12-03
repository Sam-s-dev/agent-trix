-- Tests : analyses des ventes et activité de TRIX (calculées avec les droits du membre).
begin;
create extension if not exists pgtap with schema extensions;
select * from no_plan();

insert into auth.users (id, email) values
  ('d3000000-0000-0000-0000-0000000000a1', 'resp@ana.test'),
  ('d3000000-0000-0000-0000-0000000000c1', 'com1@ana.test'),
  ('d3000000-0000-0000-0000-0000000000c2', 'com2@ana.test'),
  ('d3000000-0000-0000-0000-0000000000f1', 'fin@ana.test');
insert into public.members (id, email, full_name, role_id) values
  ('d3000000-0000-0000-0000-0000000000a1', 'resp@ana.test', 'Resp', 'resp_commercial'),
  ('d3000000-0000-0000-0000-0000000000c1', 'com1@ana.test', 'Com1', 'commercial'),
  ('d3000000-0000-0000-0000-0000000000c2', 'com2@ana.test', 'Com2', 'commercial'),
  ('d3000000-0000-0000-0000-0000000000f1', 'fin@ana.test',  'Fin',  'observateur');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

insert into public.companies (id, name, owner_id, created_by) values
  ('d3100000-0000-0000-0000-000000000001', 'Analyse SA', 'd3000000-0000-0000-0000-0000000000c1', 'd3000000-0000-0000-0000-0000000000c1');
insert into public.deals (title, company_id, product_id, stage_id, owner_id, created_by, amount_gnf) values
  ('Affaire com1', 'd3100000-0000-0000-0000-000000000001', (select id from public.products where archived_at is null order by position limit 1),
   'prospect', 'd3000000-0000-0000-0000-0000000000c1', 'd3000000-0000-0000-0000-0000000000c1', 1000000),
  ('Affaire com2', 'd3100000-0000-0000-0000-000000000001', (select id from public.products where archived_at is null order by position limit 1),
   'prospect', 'd3000000-0000-0000-0000-0000000000c2', 'd3000000-0000-0000-0000-0000000000c2', 5000000);
update public.deals set stage_id = (select id from public.pipeline_stages where is_won and archived_at is null limit 1)
 where title = 'Affaire com2';

select is((select count(*)::int from public.sub_spaces where id = 'crm_tableau_de_bord'), 1, 'sous-espace « Tableau de bord des ventes » créé');

select pg_temp.se_connecter('d3000000-0000-0000-0000-0000000000c1');
select is((public.analyses_ventes() -> 'kpis' ->> 'pipeline_ouvert')::bigint, 1000000::bigint,
          'commercial : seulement SES opportunités dans le pipeline');
select is((public.analyses_ventes() -> 'kpis' ->> 'gagne_mois')::bigint, 0::bigint,
          'commercial : le gain d''un collègue ne compte pas');
select ok(public.analyses_ventes() -> 'equipe' = 'null'::jsonb, 'commercial : pas de classement de l''équipe');
select is(jsonb_array_length(public.analyses_ventes() -> 'gagne_par_mois'), 12, '12 mois de chiffre gagné');
select is(jsonb_array_length(public.activite_trix_30j()), 30, '30 jours d''activité de TRIX');
reset role;

select pg_temp.se_connecter('d3000000-0000-0000-0000-0000000000a1', 'aal2');
select ok((public.analyses_ventes() -> 'kpis' ->> 'gagne_mois')::bigint >= 5000000, 'responsable : voit les gains de l''équipe');
select ok(jsonb_array_length(public.analyses_ventes() -> 'equipe') >= 2, 'responsable : classement de l''équipe');
reset role;

select * from finish();
rollback;
