-- Activité de TRIX sur 30 jours : les actions visibles sont lues UNE seule fois (les règles
-- d'accès sont évaluées une fois par action), puis regroupées par jour. L'ancienne version
-- relisait la table 90 fois et dépassait le délai maximal de la base.
create or replace function public.activite_trix_30j()
returns jsonb
language sql stable security invoker set search_path = ''
as $$
  with visibles as materialized (
    select date_trunc('day', a.created_at) as jour, a.status
      from public.agent_actions a
     where a.created_at >= date_trunc('day', now()) - interval '29 days'
  ),
  par_jour as (
    select jour,
           count(*) filter (where status = 'executee') as executees,
           count(*) filter (where status in ('en_attente', 'programmee', 'approuvee', 'prete')) as en_attente,
           count(*) filter (where status in ('refusee', 'annulee', 'expiree', 'bloquee', 'echec')) as refusees
      from visibles group by jour
  )
  select jsonb_agg(jsonb_build_object(
           'jour', to_char(j, 'YYYY-MM-DD'),
           'executees', coalesce(p.executees, 0),
           'en_attente', coalesce(p.en_attente, 0),
           'refusees', coalesce(p.refusees, 0))
         order by j)
    from generate_series(date_trunc('day', now()) - interval '29 days', date_trunc('day', now()),
                         interval '1 day') j
    left join par_jour p on p.jour = j
   where private.is_active_member();
$$;
