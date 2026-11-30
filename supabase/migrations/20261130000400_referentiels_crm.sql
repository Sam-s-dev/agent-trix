-- =====================================================================================
-- Produits et étapes du pipeline : gérés par l'administrateur OU toute personne qui en a le droit
--   * produits → droit « total » sur le sous-espace Catalogue produits et tarifs (crm_catalogue)
--   * étapes   → droit « total » sur le sous-espace Opportunités (crm_opportunites)
-- « Supprimer » = archiver : l'élément disparaît des choix mais reste dans l'historique.
-- =====================================================================================

-- L'ordre d'affichage peut être réorganisé librement (plus d'unicité sur la position).
alter table public.products        drop constraint products_position_key;
alter table public.pipeline_stages drop constraint pipeline_stages_position_key;

-- -------------------------------------------------------------------------------------
-- Droits
-- -------------------------------------------------------------------------------------
create function private.gere_produits()
returns boolean language sql stable security definer set search_path = ''
as $$ select private.sub_space_access('crm_catalogue') = 'total'; $$;

create function private.gere_etapes()
returns boolean language sql stable security definer set search_path = ''
as $$ select private.sub_space_access('crm_opportunites') = 'total'; $$;

revoke all on function private.gere_produits(), private.gere_etapes() from public;
grant execute on function private.gere_produits(), private.gere_etapes() to authenticated;

drop policy products_insert on public.products;
drop policy products_update on public.products;
create policy products_insert on public.products for insert to authenticated
  with check (private.gere_produits());
create policy products_update on public.products for update to authenticated
  using (private.gere_produits()) with check (private.gere_produits());

drop policy stages_insert on public.pipeline_stages;
drop policy stages_update on public.pipeline_stages;
create policy stages_insert on public.pipeline_stages for insert to authenticated
  with check (private.gere_etapes());
create policy stages_update on public.pipeline_stages for update to authenticated
  using (private.gere_etapes()) with check (private.gere_etapes());

-- -------------------------------------------------------------------------------------
-- Gardes sur les étapes : le pipeline reste toujours cohérent
-- -------------------------------------------------------------------------------------
create function private.etapes_garde()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.id <> old.id then
    raise exception 'L''identifiant d''une étape ne change pas.' using errcode = '23514';
  end if;

  -- Pas de suppression d'une étape qui contient encore des opportunités en cours.
  if tg_op = 'UPDATE' and new.archived_at is not null and old.archived_at is null
     and exists (select 1 from public.deals d
                  where d.stage_id = old.id and d.archived_at is null) then
    raise exception 'Cette étape contient encore des opportunités : déplacez-les avant de la supprimer.'
      using errcode = '23514';
  end if;

  -- Il reste toujours au moins une étape « gagnée » et une étape « perdue ».
  if tg_op = 'UPDATE' and (old.is_won or old.is_lost)
     and (new.archived_at is not null or new.is_won <> old.is_won or new.is_lost <> old.is_lost) then
    if old.is_won and not exists (select 1 from public.pipeline_stages s
                                   where s.is_won and s.archived_at is null and s.id <> old.id) then
      raise exception 'Il doit toujours rester une étape « gagnée ».' using errcode = '23514';
    end if;
    if old.is_lost and not exists (select 1 from public.pipeline_stages s
                                    where s.is_lost and s.archived_at is null and s.id <> old.id) then
      raise exception 'Il doit toujours rester une étape « perdue ».' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$$;

create trigger etapes_garde before update on public.pipeline_stages
  for each row execute function private.etapes_garde();

create function private.produits_garde()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.id <> old.id then
    raise exception 'L''identifiant d''un produit ne change pas.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger produits_garde before update on public.products
  for each row execute function private.produits_garde();

-- Une opportunité ne peut être créée ou déplacée que vers un produit et une étape actifs.
create function private.deals_references_actives()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if (tg_op = 'INSERT' or new.product_id is distinct from old.product_id)
     and exists (select 1 from public.products p where p.id = new.product_id and p.archived_at is not null) then
    raise exception 'Ce produit a été supprimé : choisissez un produit actif.' using errcode = '23514';
  end if;
  if (tg_op = 'INSERT' or new.stage_id is distinct from old.stage_id)
     and exists (select 1 from public.pipeline_stages s where s.id = new.stage_id and s.archived_at is not null) then
    raise exception 'Cette étape a été supprimée : choisissez une étape active.' using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger deals_references_actives before insert or update of product_id, stage_id on public.deals
  for each row execute function private.deals_references_actives();

revoke all on function private.etapes_garde(), private.produits_garde(),
  private.deals_references_actives() from public;
