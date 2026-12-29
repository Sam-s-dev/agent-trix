-- Tests : espaces et sous-espaces archivés (absents du menu, sans droit, jamais supprimés).
begin;
create extension if not exists pgtap with schema extensions;
select plan(6);

insert into auth.users (id, email) values
  ('ca000000-0000-0000-0000-0000000000a1', 'adm@ne.test'),
  ('ca000000-0000-0000-0000-0000000000e1', 'tech@ne.test');
insert into public.members (id, email, full_name, role_id) values
  ('ca000000-0000-0000-0000-0000000000a1', 'adm@ne.test', 'Adm', 'administrateur'),
  ('ca000000-0000-0000-0000-0000000000e1', 'tech@ne.test', 'Tech', 'technique');

create function pg_temp.se_connecter(uid uuid, aal text default 'aal1')
returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid::text, 'role', 'authenticated', 'aal', aal)::text, true);
  perform set_config('role', 'authenticated', true);
end;
$$;

select is((select count(*)::int from public.sub_spaces
            where id in ('tec_erreurs', 'tec_code', 'tec_taches_dev', 'tec_etat_services',
                         'pro_segments', 'pro_carte_chaleur', 'sup_sante_client', 'sup_satisfaction')
              and archived_at is not null), 8, 'les 8 sous-espaces sont archivés, pas supprimés');

select pg_temp.se_connecter('ca000000-0000-0000-0000-0000000000a1', 'aal2');
select ok(not exists (select 1 from jsonb_array_elements(public.ma_navigation()) e where e ->> 'id' = 'technique'),
          'administrateur : plus d''espace Technique dans le menu');
select ok(not exists (select 1 from jsonb_array_elements(public.ma_navigation()) e,
                             jsonb_array_elements(e -> 'sous_espaces') s
                       where s ->> 'id' in ('pro_segments', 'pro_carte_chaleur', 'sup_sante_client', 'sup_satisfaction')),
          'administrateur : les sous-espaces retirés n''apparaissent plus');
select ok(exists (select 1 from jsonb_array_elements(public.ma_navigation()) e,
                         jsonb_array_elements(e -> 'sous_espaces') s
                   where s ->> 'id' in ('pro_score', 'sup_tickets')),
          'les autres sous-espaces restent');
select is(private.sub_space_access('pro_carte_chaleur')::text, 'aucun', 'sous-espace archivé : aucun droit');
select is(private.space_access('technique')::text, 'aucun', 'espace archivé : aucun droit');
reset role;

select * from finish();
rollback;
