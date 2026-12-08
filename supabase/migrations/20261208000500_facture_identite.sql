-- =====================================================================================
-- Images d'identité des factures (logos, cachet et signature du gérant) en production.
--
-- Stockage PRIVÉ « facture-identite » : AUCUNE règle d'accès pour les membres (ni lecture,
-- ni dépôt). Seul le serveur le lit, avec la clé système (tâche système listée dans
-- api/app/core/supabase.py), pour dessiner une facture APPROUVÉE. Les images y sont déposées
-- par la direction depuis le tableau de bord Supabase ; elles ne sont jamais dans Git.
-- =====================================================================================

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('facture-identite', 'facture-identite', false, 2097152, array['image/png'])
on conflict (id) do nothing;
