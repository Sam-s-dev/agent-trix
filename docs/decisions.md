# Journal des décisions

Chaque décision validée est notée ici avec sa date. On ne la remet pas en question sans nouvelle décision.

| # | Date | Décision |
|---|---|---|
| D1 | 2026-11-30 | Nom de l'agent : **TRIX** (et non DJELI). |
| D2 | 2026-11-30 | L'objectif commercial daté du document n'influence pas le développement. Priorité : sécurité maximale. |
| D3 | 2026-11-30 | Les maquettes du front-end sont mises de côté ; on commence par le serveur et la base. |
| D4 | 2026-11-30 | Les 13 grands espaces ont tous des sous-espaces de gestion (voir `espaces.md`), pilotés par les données. |
| D5 | 2026-11-30 | TRIX peut envoyer seul les petites et moyennes tâches ; les grandes passent par une personne autorisée. Classement fait par le serveur (voir ci-dessous). |
| D6 | 2026-11-30 | Modèle IA derrière une couche d'adaptation. Départ : **offre gratuite de Groq**. Changement de fournisseur possible sans réécriture. |
| D7 | 2026-11-30 | Ordre : fondations → rôles/RLS → invitations → CRM → approbations, journal, pause → Composio → agent → interfaces. |
| D8 | 2026-11-30 | Les 10 mesures de sécurité supplémentaires proposées sont acceptées (voir `securite/modele-de-menaces.md`). |

## Niveaux d'envoi (D5)

| Niveau | Comportement | Exemples |
|---|---|---|
| Petit | Automatique, noté au journal | trier, étiqueter, créer une tâche, rappel d'un rendez-vous accepté, notification interne |
| Moyen | Automatique avec délai d'annulation (5 min), plafond horaire, notification au responsable | relance d'un prospect connu avec modèle approuvé, réponse dans une conversation existante, invitation sur créneau libre |
| Grand | Approbation obligatoire | premier contact, prix/remise/devis/facture/argent, plus de 5 destinataires, publication publique, changement de réglage |
| Interdit | Jamais | suppression définitive, paiement, partage de secrets |

Garde-fous : destinataire absent du CRM ⇒ Grand ; envoi déclenché par un contenu externe ⇒ jamais Petit.
Les seuils sont réglables par l'administrateur.
