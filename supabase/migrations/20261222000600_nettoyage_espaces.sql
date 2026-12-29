-- =====================================================================================
-- Nettoyage du menu (décision du 2026-12-29) : l'espace Technique et quatre sous-espaces
-- jamais développés sont ARCHIVÉS (jamais supprimés) : ils disparaissent du menu, leurs droits
-- tombent à « aucun » ; on peut les remettre en effaçant archived_at.
--   * Technique : Erreurs, Code et dépôts, Tâches de développement, État des services ;
--   * Prospection : Segments et listes, Carte de chaleur ;
--   * Clients et support : Santé client, Satisfaction.
-- =====================================================================================
update public.spaces set archived_at = now()
 where id = 'technique' and archived_at is null;
update public.sub_spaces set archived_at = now()
 where id in ('tec_erreurs', 'tec_code', 'tec_taches_dev', 'tec_etat_services',
              'pro_segments', 'pro_carte_chaleur', 'sup_sante_client', 'sup_satisfaction')
   and archived_at is null;
