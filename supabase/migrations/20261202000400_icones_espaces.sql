-- =====================================================================================
-- W2 · Icône de chaque grand espace (barre latérale), pilotée par les données.
-- La valeur est le nom d'une icône Hugeicons ; l'application n'affiche que les icônes de sa
-- liste connue (une valeur inconnue donne une icône neutre).
-- =====================================================================================

alter table public.spaces
  add column icone text not null default 'Folder01Icon' check (icone ~ '^[A-Za-z0-9]{1,60}$');

update public.spaces s set icone = v.icone
from (values
  ('tableau_de_bord',       'DashboardSquare01Icon'),
  ('prospection',           'Target02Icon'),
  ('ventes_crm',            'ChartIncreaseIcon'),
  ('clients_support',       'CustomerSupportIcon'),
  ('reunions_agenda',       'Calendar03Icon'),
  ('facturation',           'Invoice03Icon'),
  ('equipe_taches',         'UserGroupIcon'),
  ('documents',             'Folder01Icon'),
  ('marketing',             'Megaphone01Icon'),
  ('technique',             'CodeIcon'),
  ('approbations',          'CheckmarkBadge01Icon'),
  ('notifications_journal', 'Notification03Icon'),
  ('administration',        'Settings02Icon')
) as v(id, icone)
where s.id = v.id;

create or replace function public.ma_navigation()
returns jsonb
language sql stable security definer set search_path = ''
as $$
  select coalesce(jsonb_agg(t.espace order by t.position), '[]'::jsonb)
  from (
    select s.position,
           jsonb_build_object(
             'id', s.id,
             'nom', s.name,
             'icone', s.icone,
             'acces', private.space_access(s.id),
             'sous_espaces', coalesce((
               select jsonb_agg(jsonb_build_object(
                        'id', ss.id, 'nom', ss.name, 'acces', private.sub_space_access(ss.id))
                      order by ss.position)
                 from public.sub_spaces ss
                where ss.space_id = s.id and ss.archived_at is null
                  and private.sub_space_access(ss.id) <> 'aucun'), '[]'::jsonb)
           ) as espace
      from public.spaces s
     where s.archived_at is null
       and private.is_active_member()
       and (private.space_access(s.id) <> 'aucun'
            or exists (select 1 from public.sub_spaces ss
                        where ss.space_id = s.id and ss.archived_at is null
                          and private.sub_space_access(ss.id) <> 'aucun'))
  ) t;
$$;
