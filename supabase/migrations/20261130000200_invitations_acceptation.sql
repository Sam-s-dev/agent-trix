-- =====================================================================================
-- Étape 2 · Invitations (24 h), acceptation atomique, suspension et retrait
-- =====================================================================================

-- Invitation valable 24 h maximum (décision D10).
alter table public.invitations drop constraint invitations_check;
alter table public.invitations add constraint invitations_duree_24h
  check (expires_at > created_at and expires_at <= created_at + interval '24 hours');

-- Une seule invitation en cours par adresse (protège aussi contre les doubles clics).
create unique index invitations_une_en_cours_par_email
  on public.invitations (email) where accepted_at is null and revoked_at is null;

-- -------------------------------------------------------------------------------------
-- Statuts : le retrait est définitif (on garde l'historique, on ne revient pas en arrière).
-- -------------------------------------------------------------------------------------
create function private.members_status_guard()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if old.status = 'retire' and new.status <> 'retire' then
    raise exception 'Un membre retiré ne peut pas être réactivé. Envoyez une nouvelle invitation à une autre adresse.'
      using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger members_status_guard
before update of status on public.members
for each row execute function private.members_status_guard();

revoke all on function private.members_status_guard() from public;

-- -------------------------------------------------------------------------------------
-- Acceptation d'une invitation (appelée UNIQUEMENT par le serveur, clé secrète).
-- Tout se fait dans une transaction, avec verrou : une invitation ne sert qu'une fois.
-- -------------------------------------------------------------------------------------
create function public.accept_invitation(p_token_hash text, p_user_id uuid, p_full_name text)
returns text
language plpgsql security definer set search_path = ''
as $$
declare
  v_inv        public.invitations%rowtype;
  v_user_email text;
begin
  select * into v_inv from public.invitations
   where token_hash = p_token_hash
   for update;

  -- Message volontairement identique dans tous les cas d'échec : on ne révèle rien.
  if not found
     or v_inv.accepted_at is not null
     or v_inv.revoked_at is not null
     or v_inv.expires_at <= now() then
    raise exception 'Invitation invalide ou expirée.' using errcode = '22023';
  end if;

  select lower(u.email) into v_user_email from auth.users u where u.id = p_user_id;
  if v_user_email is distinct from v_inv.email then
    raise exception 'Invitation invalide ou expirée.' using errcode = '22023';
  end if;

  insert into public.members (id, email, full_name, role_id, status)
  values (p_user_id, v_inv.email, left(coalesce(trim(p_full_name), ''), 200), v_inv.role_id, 'actif');

  update public.invitations set accepted_at = now() where id = v_inv.id;

  return v_inv.role_id;
end;
$$;

revoke all on function public.accept_invitation(text, uuid, text) from public, anon, authenticated;
grant execute on function public.accept_invitation(text, uuid, text) to service_role;
