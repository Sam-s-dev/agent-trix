-- =====================================================================================
-- Prospection › Score des prospects
--   * score_reglages : UNE ligne de réglages (poids des quatre familles, total 100 ;
--     seuils chaud / tiède ; jours avant qu'un prospect soit « refroidi » ; baisse signalée) ;
--     modifiable seulement avec l'accès total au sous-espace, chaque changement journalisé ;
--   * scores_prospects(...) : le score sur 100 de chaque prospect, calculé PAR LA BASE sur
--     des faits réels, jamais par le modèle :
--       - profil (fonction, fonction de décideur, entreprise, e-mail, téléphone, consentement),
--       - grille BANT (oui = 1, inconnu = 0,3, non = 0 ; non qualifié = 0),
--       - engagement (échanges réels des 90 derniers jours : réunion 3, appel 2, e-mail ou
--         WhatsApp 1 ; les notes et tâches internes ne comptent pas ; opportunité ouverte),
--       - fraîcheur (jours depuis le dernier échange) ;
--     chaque point est expliqué ; la variation est comparée au score d'il y a 14 jours
--     (mêmes profil et BANT, engagement et fraîcheur recalculés à cette date) ;
--   * regler_score(...) : enregistre de nouveaux réglages ;
--   * tout s'exécute AVEC LES DROITS DU MEMBRE (security invoker) : un commercial ne voit que
--     ses prospects.
-- =====================================================================================

create table public.score_reglages (
  id               smallint primary key default 1 check (id = 1),
  poids_profil     smallint not null default 25 check (poids_profil between 0 and 100),
  poids_bant       smallint not null default 35 check (poids_bant between 0 and 100),
  poids_engagement smallint not null default 25 check (poids_engagement between 0 and 100),
  poids_fraicheur  smallint not null default 15 check (poids_fraicheur between 0 and 100),
  seuil_chaud      smallint not null default 70 check (seuil_chaud between 1 and 100),
  seuil_tiede      smallint not null default 40 check (seuil_tiede between 0 and 99),
  fraicheur_jours  smallint not null default 60 check (fraicheur_jours between 14 and 365),
  baisse_points    smallint not null default 10 check (baisse_points between 1 and 50),
  updated_at       timestamptz not null default now(),
  updated_by       uuid references public.members (id) on delete restrict,
  constraint score_poids_100 check (poids_profil + poids_bant + poids_engagement + poids_fraicheur = 100),
  constraint score_seuils check (seuil_tiede < seuil_chaud)
);
insert into public.score_reglages (id) values (1);

alter table public.score_reglages enable row level security;
create policy score_reglages_select on public.score_reglages for select to authenticated
  using (private.is_active_member() and private.sub_space_access('pro_score') <> 'aucun');
create policy score_reglages_update on public.score_reglages for update to authenticated
  using (private.is_active_member() and private.sub_space_access('pro_score') = 'total')
  with check (private.is_active_member() and private.sub_space_access('pro_score') = 'total');

revoke all on public.score_reglages from anon, authenticated, service_role;
grant select on public.score_reglages to authenticated, service_role;
grant update (poids_profil, poids_bant, poids_engagement, poids_fraicheur, seuil_chaud, seuil_tiede,
              fraicheur_jours, baisse_points, updated_at, updated_by)
  on public.score_reglages to authenticated;

create trigger audit_score_reglages after insert or update or delete on public.score_reglages
  for each row execute function private.audit_ligne();

-- -------------------------------------------------------------------------------------
-- Calcul (une ligne par prospect visible ; composantes entre 0 et 1)
-- -------------------------------------------------------------------------------------
create function private.scores_calcules(p_responsable uuid default null)
returns table (
  id uuid, nom text, poste text, entreprise text, entreprise_id uuid, email text, telephone text,
  whatsapp text, ville text, consentement text, qualification text, budget text, decideur text,
  besoin text, delai text, recontacter_le date, responsable_id uuid, cree_le timestamptz,
  derniere timestamptz, echanges_90 integer, opp_ouverte boolean,
  c_fonction numeric, c_decideur numeric, c_entreprise numeric, c_email numeric, c_tel numeric,
  c_consent numeric, profil numeric, bant numeric, engagement numeric, fraicheur numeric,
  jours integer, score integer, score_avant integer)
language sql stable security invoker set search_path = ''
as $$
  with r as (select * from public.score_reglages where id = 1),
  p as (
    select c.*, e.name as entreprise
      from public.contacts c
      left join public.companies e on e.id = c.company_id
     where c.archived_at is null and c.lifecycle_stage = 'prospect'
       and (p_responsable is null or c.owner_id = p_responsable)
  ),
  ech as (
    select p.id,
           max(x.occurred_at) filter (where x.occurred_at <= now()) as derniere,
           max(x.occurred_at) filter (where x.occurred_at <= now() - interval '14 days') as derniere_avant,
           coalesce(sum(x.w) filter (where x.occurred_at > now() - interval '90 days' and x.occurred_at <= now()), 0) as eng,
           coalesce(sum(x.w) filter (where x.occurred_at > now() - interval '104 days'
                                        and x.occurred_at <= now() - interval '14 days'), 0) as eng_avant,
           count(*) filter (where x.occurred_at > now() - interval '90 days' and x.occurred_at <= now())::integer as nb
      from p
      left join lateral (
        select a.occurred_at,
               case a.type when 'reunion' then 3 when 'appel' then 2 else 1 end::numeric as w
          from public.activities a
         where a.contact_id = p.id and a.type in ('appel', 'email', 'whatsapp', 'reunion')
        union all
        select a.occurred_at,
               case a.type when 'reunion' then 3 when 'appel' then 2 else 1 end::numeric
          from public.activities a
          join public.deals d on d.id = a.deal_id
         where d.contact_id = p.id and a.contact_id is distinct from p.id
           and a.type in ('appel', 'email', 'whatsapp', 'reunion')
      ) x on true
     group by p.id
  ),
  opp as (
    select p.id,
           bool_or(d.id is not null) as ouverte,
           bool_or(d.created_at <= now() - interval '14 days') as ouverte_avant
      from p
      left join lateral (
        select d.id, d.created_at
          from public.deals d
          join public.pipeline_stages s on s.id = d.stage_id
         where d.contact_id = p.id and d.archived_at is null and d.closed_at is null
           and not s.is_won and not s.is_lost
      ) d on true
     group by p.id
  ),
  comp as (
    select p.*, e.derniere, e.nb, coalesce(o.ouverte, false) as ouverte,
           case when p.job_title <> '' then 0.15 else 0 end::numeric as c_fonction,
           case when p.job_title ~* '(directeur|directrice|\mdg\M|\mpdg\M|g[ée]rant|ceo|fondat|pr[ée]sident|propri[ée]taire|dirigeant|responsable|manager|\mchef|promoteur|associ[ée])'
                then 0.25 else 0 end::numeric as c_decideur,
           case when p.company_id is not null then 0.20 else 0 end::numeric as c_entreprise,
           case when p.email is not null then 0.15 else 0 end::numeric as c_email,
           case when p.phone is not null or p.whatsapp is not null then 0.15 else 0 end::numeric as c_tel,
           case when p.consent = 'oui' then 0.10 else 0 end::numeric as c_consent,
           case when p.qualification = 'non_qualifie' then 0
                else (  (case p.bant_budget   when 'oui' then 1 when 'non' then 0 else 0.3 end)
                      + (case p.bant_decideur when 'oui' then 1 when 'non' then 0 else 0.3 end)
                      + (case p.bant_besoin   when 'oui' then 1 when 'non' then 0 else 0.3 end)
                      + (case p.bant_delai    when 'oui' then 1 when 'non' then 0 else 0.3 end)) / 4
           end::numeric as bant,
           least(1, e.eng / 6 + case when coalesce(o.ouverte, false) then 0.3 else 0 end)::numeric as engagement,
           least(1, e.eng_avant / 6 + case when coalesce(o.ouverte_avant, false) then 0.3 else 0 end)::numeric as engagement_avant,
           floor(extract(epoch from now() - coalesce(e.derniere, p.created_at)) / 86400)::integer as jours,
           floor(extract(epoch from (now() - interval '14 days') - coalesce(e.derniere_avant, p.created_at)) / 86400)::integer as jours_avant
      from p
      join ech e on e.id = p.id
      left join opp o on o.id = p.id
  ),
  notes as (
    select c.*,
           c.c_fonction + c.c_decideur + c.c_entreprise + c.c_email + c.c_tel + c.c_consent as profil,
           case when c.jours <= 7 then 1
                else greatest(0, 1 - (c.jours - 7)::numeric / (r.fraicheur_jours - 7)) end as fraicheur,
           case when c.jours_avant <= 7 then 1
                else greatest(0, 1 - (c.jours_avant - 7)::numeric / (r.fraicheur_jours - 7)) end as fraicheur_avant,
           r.poids_profil, r.poids_bant, r.poids_engagement, r.poids_fraicheur
      from comp c cross join r
  )
  select n.id, n.full_name, n.job_title, n.entreprise, n.company_id, n.email, n.phone, n.whatsapp, n.city,
         n.consent::text, n.qualification, n.bant_budget, n.bant_decideur, n.bant_besoin, n.bant_delai,
         n.recontacter_le, n.owner_id, n.created_at, n.derniere, n.nb, n.ouverte,
         n.c_fonction, n.c_decideur, n.c_entreprise, n.c_email, n.c_tel, n.c_consent,
         n.profil, n.bant, n.engagement, n.fraicheur, n.jours,
         round(n.profil * n.poids_profil + n.bant * n.poids_bant
               + n.engagement * n.poids_engagement + n.fraicheur * n.poids_fraicheur)::integer,
         case when n.created_at <= now() - interval '14 days' then
           round(n.profil * n.poids_profil + n.bant * n.poids_bant
                 + n.engagement_avant * n.poids_engagement + n.fraicheur_avant * n.poids_fraicheur)::integer
         end
    from notes n;
$$;
revoke all on function private.scores_calcules(uuid) from public;
grant execute on function private.scores_calcules(uuid) to authenticated;

-- -------------------------------------------------------------------------------------
-- Écran
-- -------------------------------------------------------------------------------------
create function public.scores_prospects(
  p_temperature text default 'tous',
  p_responsable uuid default null,
  p_recherche   text default null,
  p_tri         text default 'score',
  p_limite      integer default 50,
  p_decalage    integer default 0)
returns jsonb
language plpgsql stable security invoker set search_path = ''
as $$
declare
  v_r     public.score_reglages;
  v_motif text;
begin
  if not private.is_active_member() or private.sub_space_access('pro_score') = 'aucun' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if p_temperature not in ('tous', 'chaud', 'tiede', 'froid', 'en_baisse')
     or p_tri not in ('score', 'variation', 'nom', 'fraicheur')
     or p_limite not between 1 and 200 or p_decalage < 0 then
    raise exception 'Paramètre invalide.' using errcode = '22023';
  end if;
  select * into v_r from public.score_reglages where id = 1;
  if not found then
    raise exception 'Réglages du score introuvables.' using errcode = 'P0001';
  end if;
  v_motif := nullif(trim(left(coalesce(p_recherche, ''), 80)), '');
  if v_motif is not null then
    v_motif := '%' || replace(replace(replace(v_motif, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  end if;

  return (
    with s as (
      select x.*,
             case when x.score >= v_r.seuil_chaud then 'chaud'
                  when x.score >= v_r.seuil_tiede then 'tiede' else 'froid' end as temperature,
             x.score - x.score_avant as variation
        from private.scores_calcules(p_responsable) x
    ),
    f as (
      select s.* from s
       where (p_temperature = 'tous'
              or (p_temperature = 'en_baisse' and s.variation <= -v_r.baisse_points)
              or s.temperature = p_temperature)
         and (v_motif is null or s.nom ilike v_motif or s.entreprise ilike v_motif
              or s.email ilike v_motif or s.telephone ilike v_motif or s.poste ilike v_motif)
    ),
    page as (
      select o.* from (
        select f.*, row_number() over (
                 order by case when p_tri = 'score' then -f.score end,
                          case when p_tri = 'variation' then coalesce(f.variation, 0) end,
                          case when p_tri = 'fraicheur' then -f.jours end,
                          case when p_tri = 'nom' then lower(f.nom) end,
                          f.score desc, f.id) as ord
          from f) o
       where o.ord > p_decalage and o.ord <= p_decalage + p_limite
    )
    select jsonb_build_object(
      'reglages', jsonb_build_object(
          'poids_profil', v_r.poids_profil, 'poids_bant', v_r.poids_bant,
          'poids_engagement', v_r.poids_engagement, 'poids_fraicheur', v_r.poids_fraicheur,
          'seuil_chaud', v_r.seuil_chaud, 'seuil_tiede', v_r.seuil_tiede,
          'fraicheur_jours', v_r.fraicheur_jours, 'baisse_points', v_r.baisse_points,
          'modifie_le', v_r.updated_at, 'modifie_par', private.nom_membre(v_r.updated_by),
          'peut_regler', private.sub_space_access('pro_score') = 'total'),
      'compteurs', (select jsonb_build_object(
          'total', count(*),
          'chaud', count(*) filter (where s.temperature = 'chaud'),
          'tiede', count(*) filter (where s.temperature = 'tiede'),
          'froid', count(*) filter (where s.temperature = 'froid'),
          'en_baisse', count(*) filter (where s.variation <= -v_r.baisse_points),
          'en_hausse', count(*) filter (where s.variation >= v_r.baisse_points),
          'chauds_sans_opportunite', count(*) filter (where s.temperature = 'chaud' and not s.opp_ouverte),
          'score_moyen', round(avg(s.score)),
          'score_moyen_avant', round(avg(s.score_avant)))
          from s),
      'moyennes', (select jsonb_build_object(
          'profil', round(avg(s.profil) * v_r.poids_profil, 1),
          'bant', round(avg(s.bant) * v_r.poids_bant, 1),
          'engagement', round(avg(s.engagement) * v_r.poids_engagement, 1),
          'fraicheur', round(avg(s.fraicheur) * v_r.poids_fraicheur, 1))
          from s),
      'repartition', (select jsonb_agg(jsonb_build_object('de', b * 10, 'a', b * 10 + 9 + (b = 9)::int,
                                                          'nombre', (select count(*) from s where least(s.score / 10, 9) = b))
                                       order by b)
                        from generate_series(0, 9) b),
      'par_responsable', coalesce((
          select jsonb_agg(jsonb_build_object('id', t.responsable_id, 'nom', private.nom_membre(t.responsable_id),
                                              'prospects', t.n, 'score_moyen', t.moy, 'chauds', t.chauds,
                                              'en_baisse', t.baisse)
                           order by t.moy desc)
            from (select s.responsable_id, count(*) as n, round(avg(s.score)) as moy,
                         count(*) filter (where s.temperature = 'chaud') as chauds,
                         count(*) filter (where s.variation <= -v_r.baisse_points) as baisse
                    from s group by s.responsable_id) t), '[]'::jsonb),
      'total', (select count(*) from f),
      'elements', coalesce((
          select jsonb_agg(jsonb_build_object(
                   'id', g.id, 'nom', g.nom, 'poste', g.poste, 'entreprise', g.entreprise,
                   'entreprise_id', g.entreprise_id, 'email', g.email, 'telephone', g.telephone,
                   'whatsapp', g.whatsapp, 'ville', g.ville, 'consentement', g.consentement,
                   'qualification', g.qualification, 'responsable', private.nom_membre(g.responsable_id),
                   'score', g.score, 'score_avant', g.score_avant, 'variation', g.variation,
                   'temperature', g.temperature, 'derniere_activite', g.derniere,
                   'jours_sans_contact', g.jours, 'echanges_90j', g.echanges_90,
                   'opportunite_ouverte', g.opp_ouverte,
                   'composantes', jsonb_build_object(
                       'profil', round(g.profil * v_r.poids_profil, 1),
                       'bant', round(g.bant * v_r.poids_bant, 1),
                       'engagement', round(g.engagement * v_r.poids_engagement, 1),
                       'fraicheur', round(g.fraicheur * v_r.poids_fraicheur, 1)),
                   'faits', jsonb_build_array(
                       jsonb_build_object('groupe', 'profil', 'ok', g.c_fonction > 0, 'libelle',
                         case when g.c_fonction > 0 then 'Fonction : ' || g.poste else 'Fonction inconnue' end,
                         'points', round(0.15 * v_r.poids_profil, 1) * (g.c_fonction > 0)::int),
                       jsonb_build_object('groupe', 'profil', 'ok', g.c_decideur > 0, 'libelle',
                         case when g.c_decideur > 0 then 'Fonction de décideur' else 'Pas identifié comme décideur' end,
                         'points', round(0.25 * v_r.poids_profil, 1) * (g.c_decideur > 0)::int),
                       jsonb_build_object('groupe', 'profil', 'ok', g.c_entreprise > 0, 'libelle',
                         case when g.c_entreprise > 0 then 'Entreprise : ' || g.entreprise else 'Aucune entreprise rattachée' end,
                         'points', round(0.20 * v_r.poids_profil, 1) * (g.c_entreprise > 0)::int),
                       jsonb_build_object('groupe', 'profil', 'ok', g.c_email > 0, 'libelle',
                         case when g.c_email > 0 then 'E-mail connu' else 'Pas d''e-mail' end,
                         'points', round(0.15 * v_r.poids_profil, 1) * (g.c_email > 0)::int),
                       jsonb_build_object('groupe', 'profil', 'ok', g.c_tel > 0, 'libelle',
                         case when g.c_tel > 0 then 'Téléphone ou WhatsApp connu' else 'Pas de téléphone' end,
                         'points', round(0.15 * v_r.poids_profil, 1) * (g.c_tel > 0)::int),
                       jsonb_build_object('groupe', 'profil', 'ok', g.c_consent > 0, 'libelle',
                         case when g.c_consent > 0 then 'Consentement donné' else 'Consentement non obtenu' end,
                         'points', round(0.10 * v_r.poids_profil, 1) * (g.c_consent > 0)::int),
                       jsonb_build_object('groupe', 'bant', 'ok', g.bant >= 0.5, 'libelle',
                         case when g.qualification = 'non_qualifie' then 'Non qualifié : la grille BANT compte 0'
                              when g.qualification is null and g.budget is null then 'Grille BANT pas encore remplie'
                              else format('Budget : %s · Décideur : %s · Besoin : %s · Délai : %s',
                                          coalesce(g.budget, 'inconnu'), coalesce(g.decideur, 'inconnu'),
                                          coalesce(g.besoin, 'inconnu'), coalesce(g.delai, 'inconnu')) end,
                         'points', round(g.bant * v_r.poids_bant, 1)),
                       jsonb_build_object('groupe', 'engagement', 'ok', g.echanges_90 > 0, 'libelle',
                         case when g.echanges_90 = 0 then 'Aucun échange en 90 jours'
                              when g.echanges_90 = 1 then '1 échange en 90 jours'
                              else g.echanges_90 || ' échanges en 90 jours' end
                         || case when g.opp_ouverte then ' · opportunité ouverte' else '' end,
                         'points', round(g.engagement * v_r.poids_engagement, 1)),
                       jsonb_build_object('groupe', 'fraicheur', 'ok', g.fraicheur >= 0.5, 'libelle',
                         case when g.derniere is null then 'Aucun échange depuis la création, il y a ' || g.jours || ' j'
                              when g.jours = 0 then 'Dernier échange aujourd''hui'
                              else 'Dernier échange il y a ' || g.jours || ' j' end,
                         'points', round(g.fraicheur * v_r.poids_fraicheur, 1))),
                   'action', case
                       when g.qualification = 'non_qualifie' then 'aucune'
                       when g.temperature = 'chaud' and not g.opp_ouverte then 'creer_opportunite'
                       when g.qualification is null then 'qualifier'
                       when g.qualification = 'a_recontacter' and g.recontacter_le <= current_date then 'rappeler'
                       when g.fraicheur < 0.5 then 'relancer'
                       when g.email is null and g.telephone is null and g.whatsapp is null then 'completer'
                       when g.consentement <> 'oui' then 'consentement'
                       else 'suivre' end,
                   'recontacter_le', g.recontacter_le)
                 order by g.ord)
            from page g), '[]'::jsonb)
    )
  );
end;
$$;
revoke all on function public.scores_prospects(text, uuid, text, text, integer, integer) from public, anon;
grant execute on function public.scores_prospects(text, uuid, text, text, integer, integer) to authenticated;

-- -------------------------------------------------------------------------------------
-- Réglages
-- -------------------------------------------------------------------------------------
create function public.regler_score(
  p_poids_profil     integer,
  p_poids_bant       integer,
  p_poids_engagement integer,
  p_poids_fraicheur  integer,
  p_seuil_chaud      integer,
  p_seuil_tiede      integer,
  p_fraicheur_jours  integer,
  p_baisse_points    integer)
returns jsonb
language plpgsql volatile security invoker set search_path = ''
as $$
begin
  if not private.is_active_member() or private.sub_space_access('pro_score') <> 'total' then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  if p_poids_profil not between 0 and 100 or p_poids_bant not between 0 and 100
     or p_poids_engagement not between 0 and 100 or p_poids_fraicheur not between 0 and 100
     or p_seuil_chaud not between 1 and 100 or p_seuil_tiede not between 0 and 99
     or p_fraicheur_jours not between 14 and 365 or p_baisse_points not between 1 and 50 then
    raise exception 'Paramètre invalide.' using errcode = '22023';
  end if;
  if p_poids_profil + p_poids_bant + p_poids_engagement + p_poids_fraicheur <> 100 then
    raise exception 'Les quatre poids doivent faire 100 au total (actuellement %).',
      p_poids_profil + p_poids_bant + p_poids_engagement + p_poids_fraicheur using errcode = 'P0001';
  end if;
  if p_seuil_tiede >= p_seuil_chaud then
    raise exception 'Le seuil « tiède » doit être inférieur au seuil « chaud ».' using errcode = 'P0001';
  end if;

  update public.score_reglages
     set poids_profil = p_poids_profil, poids_bant = p_poids_bant,
         poids_engagement = p_poids_engagement, poids_fraicheur = p_poids_fraicheur,
         seuil_chaud = p_seuil_chaud, seuil_tiede = p_seuil_tiede,
         fraicheur_jours = p_fraicheur_jours, baisse_points = p_baisse_points,
         updated_at = now(), updated_by = auth.uid()
   where id = 1;
  if not found then
    raise exception 'Votre rôle ne permet pas cette action.' using errcode = '42501';
  end if;
  return jsonb_build_object('enregistre', true);
end;
$$;
revoke all on function public.regler_score(integer, integer, integer, integer, integer, integer, integer, integer) from public, anon;
grant execute on function public.regler_score(integer, integer, integer, integer, integer, integer, integer, integer) to authenticated;
