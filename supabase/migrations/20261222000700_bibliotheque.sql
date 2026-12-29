-- =====================================================================================
-- Documents › Bibliothèque : les documents de l'espace Documents (moteur d'archive existant :
-- fichiers privés, versions, favoris, corbeille, journal), rangés par DOSSIER.
--   * documents.dossier : nom du dossier (vide = « Sans dossier ») ; changer de dossier ne
--     crée pas de version mais est journalisé ;
--   * bibliotheque_resume(espace) : dossiers et nombre de documents, volume, types de fichiers,
--     avec les droits du membre (security invoker : la RLS décide).
-- =====================================================================================

alter table public.documents
  add column dossier text not null default ''
    check (char_length(dossier) <= 80 and dossier !~ '[/\\<>]' and dossier = trim(dossier));
create index documents_dossier_idx on public.documents (space_id, dossier);

grant insert (dossier), update (dossier) on public.documents to authenticated;

create function public.bibliotheque_resume(p_espace text default 'documents')
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
begin
  if not private.is_active_member() or p_espace !~ '^[a-z_]{1,40}$'
     or private.space_access(p_espace) = 'aucun' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;

  return (
    with d as (
      select * from public.documents
       where space_id = p_espace and supprime_le is null and archived_at is null
    )
    select jsonb_build_object(
      'total', (select count(*) from d),
      'taille', (select coalesce(sum(fichier_taille), 0) from d),
      'dossiers', coalesce((
          select jsonb_agg(jsonb_build_object('nom', x.dossier, 'nombre', x.n, 'dernier', x.dernier)
                           order by x.dossier = '', lower(x.dossier))
            from (select dossier, count(*) as n, max(updated_at) as dernier from d group by dossier) x),
          '[]'::jsonb),
      'types', (select jsonb_build_object(
          'pdf', count(*) filter (where fichier_type = 'application/pdf'),
          'word', count(*) filter (where fichier_type = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'),
          'image', count(*) filter (where fichier_type like 'image/%'),
          'autre', count(*) filter (where fichier_type is not null and fichier_type <> 'application/pdf'
                                     and fichier_type <> 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'
                                     and fichier_type not like 'image/%'),
          'sans_fichier', count(*) filter (where fichier_type is null))
          from d),
      'corbeille', (select count(*) from public.documents
                     where space_id = p_espace and supprime_le is not null),
      'archives', (select count(*) from public.documents
                    where space_id = p_espace and supprime_le is null and archived_at is not null),
      'peut_deposer', private.space_access(p_espace) in ('limite', 'total'),
      'peut_tout_gerer', private.space_access(p_espace) = 'total'
    )
  );
end;
$$;
revoke all on function public.bibliotheque_resume(text) from public, anon;
grant execute on function public.bibliotheque_resume(text) to authenticated;
