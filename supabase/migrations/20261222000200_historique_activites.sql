-- =====================================================================================
-- Ventes et CRM › Activités et historique
--   * historique_activites(...) : le journal de toutes les activités que le membre peut voir
--     (appels, e-mails, WhatsApp, réunions, notes, tâches ; par un membre ou par TRIX), avec le
--     nom de l'entreprise, du contact et de l'opportunité, filtres (période, type, auteur, TRIX,
--     recherche), pagination, et statistiques de la période (par type, par jour, par membre) ;
--   * exécutée AVEC LES DROITS DU MEMBRE (security invoker) : la RLS des activités décide (un
--     commercial : ses contacts, ses opportunités et ce qu'il a écrit). Les activités ne se
--     modifient ni ne se suppriment (ajout seul).
-- =====================================================================================

-- Nom d'un membre (seulement le nom, pour signer une activité déjà visible).
create function private.nom_membre(p_id uuid)
returns text language sql stable security definer set search_path = ''
as $$ select m.full_name from public.members m where m.id = p_id; $$;
revoke all on function private.nom_membre(uuid) from public;
grant execute on function private.nom_membre(uuid) to authenticated;

create function public.historique_activites(
  p_jours     integer default 30,
  p_type      text default null,
  p_acteur    text default null,
  p_auteur    uuid default null,
  p_recherche text default null,
  p_limite    integer default 50,
  p_decalage  integer default 0)
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_depuis timestamptz;
  v_motif  text;
begin
  if not private.is_active_member() or private.sub_space_access('crm_activites') = 'aucun' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if p_jours is not null and (p_jours < 1 or p_jours > 3650) then
    raise exception 'Période invalide.' using errcode = '22023';
  end if;
  if p_type is not null and p_type not in ('appel', 'email', 'whatsapp', 'reunion', 'note', 'tache') then
    raise exception 'Type d''activité inconnu.' using errcode = '22023';
  end if;
  if p_acteur is not null and p_acteur not in ('membre', 'trix') then
    raise exception 'Auteur inconnu.' using errcode = '22023';
  end if;
  v_depuis := case when p_jours is null then '-infinity'::timestamptz
                   else date_trunc('day', now()) - make_interval(days => p_jours - 1) end;
  -- Recherche : texte simple, caractères spéciaux du motif LIKE neutralisés.
  v_motif := nullif(trim(left(coalesce(p_recherche, ''), 80)), '');
  if v_motif is not null then
    v_motif := '%' || replace(replace(replace(v_motif, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  end if;

  return (
    with base as (
      select a.*
        from public.activities a
       where a.occurred_at >= v_depuis
         and (p_type is null or a.type::text = p_type)
         and (p_acteur is null or a.actor::text = p_acteur)
         and (p_auteur is null or a.author_id = p_auteur)
    ),
    filtrees as (
      select b.*,
             c.name  as entreprise,
             ct.full_name as contact,
             d.title as opportunite
        from base b
        left join public.companies c on c.id = b.company_id
        left join public.contacts ct on ct.id = b.contact_id
        left join public.deals d on d.id = b.deal_id
       where v_motif is null
          or b.subject ilike v_motif or b.body ilike v_motif
          or c.name ilike v_motif or ct.full_name ilike v_motif or d.title ilike v_motif
    )
    select jsonb_build_object(
      'total', (select count(*) from filtrees),
      'elements', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'id', f.id, 'type', f.type, 'sujet', f.subject, 'detail', left(f.body, 2000),
                 'quand', f.occurred_at, 'acteur', f.actor,
                 'auteur_id', f.author_id, 'auteur', private.nom_membre(f.author_id),
                 'entreprise_id', f.company_id, 'entreprise', f.entreprise,
                 'contact_id', f.contact_id, 'contact', f.contact,
                 'opportunite_id', f.deal_id, 'opportunite', f.opportunite)
               order by f.occurred_at desc, f.id)
          from (select * from filtrees order by occurred_at desc, id
                 limit least(greatest(coalesce(p_limite, 50), 1), 200)
                offset greatest(coalesce(p_decalage, 0), 0)) f), '[]'::jsonb),
      'stats', jsonb_build_object(
        'par_type', coalesce((select jsonb_object_agg(t, n) from
                     (select type::text as t, count(*) as n from filtrees group by type) x), '{}'::jsonb),
        'par_trix', (select count(*) from filtrees where actor = 'trix'),
        'par_jour', coalesce((select jsonb_agg(jsonb_build_object('jour', j, 'nombre', n) order by j) from
                     (select (occurred_at at time zone 'UTC')::date as j, count(*) as n
                        from filtrees where occurred_at <= now() group by 1) x), '[]'::jsonb),
        'par_auteur', coalesce((select jsonb_agg(jsonb_build_object(
                         'auteur_id', author_id, 'auteur', private.nom_membre(author_id), 'nombre', n)
                         order by n desc) from
                     (select author_id, count(*) as n from filtrees where actor = 'membre'
                       group by author_id) x), '[]'::jsonb),
        'a_venir', (select count(*) from filtrees where occurred_at > now()))
    )
  );
end;
$$;

revoke all on function public.historique_activites(integer, text, text, uuid, text, integer, integer) from public, anon;
grant execute on function public.historique_activites(integer, text, text, uuid, text, integer, integer) to authenticated;
