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
| D9 | 2026-11-30 | Développement avec Supabase en local (Docker). |
| D10 | 2026-11-30 | Invitation valable **24 h**, par notre propre jeton (empreinte seule stockée). Les liens de mot de passe de Supabase restent à 1 h. |
| D11 | 2026-11-30 | E-mails envoyés par un **service externe** via SMTP (fournisseur choisi à la mise en ligne ; domaine authentifié SPF/DKIM/DMARC pour éviter les spams). En local : boîte de test Mailpit. |
| D12 | 2026-11-30 | Après le backend de la phase 1 : proposer un plan front-end avant de le commencer. |
| D16 | 2026-12-01 | Modèles IA (Groq) : cerveau `openai/gpt-oss-120b`, secours `openai/gpt-oss-20b`, détecteur de manipulation `meta-llama/llama-prompt-guard-2-86m` (seuil 0,5). Plafond : 30 messages à TRIX par membre et par heure (réglable). |
| D15 | 2026-12-01 | E-mails de la plateforme : Brevo (SMTP, clé dans `api/.env.production`, jamais versionnée). Envoi réel après l'achat et l'authentification d'un nom de domaine (SPF, DKIM, DMARC). |
| D14 | 2026-11-30 | Gmail connecté à TRIX : l'adresse de l'entreprise (connexion d'entreprise via Composio). Clé Composio uniquement dans `api/.env`. À revoir avant la mise en ligne : application Google à droits limités. |
| D13 | 2026-11-30 | CRM : étapes Prospect 10 % · Contacté 20 % · Démo 40 % · Proposition 60 % · Gagné 100 % · Perdu 0 % (modifiables par l'administrateur) ; montants en GNF entiers ; prospects et clients dans une seule table `contacts` (stade de cycle de vie) ; les entreprises sont visibles par tous les rôles ayant accès au CRM (anti-doublons), pas les contacts ni les opportunités des autres. |

## Niveaux d'envoi (D5)

| Niveau | Comportement | Exemples |
|---|---|---|
| Petit | Automatique, noté au journal | trier, étiqueter, créer une tâche, rappel d'un rendez-vous accepté, notification interne |
| Moyen | Automatique avec délai d'annulation (5 min), plafond horaire, notification au responsable | relance d'un prospect connu avec modèle approuvé, réponse dans une conversation existante, invitation sur créneau libre |
| Grand | Approbation obligatoire | premier contact, prix/remise/devis/facture/argent, plus de 5 destinataires, publication publique, changement de réglage |
| Interdit | Jamais | suppression définitive, paiement, partage de secrets |

Garde-fous : destinataire absent du CRM ⇒ Grand ; envoi déclenché par un contenu externe ⇒ jamais Petit.
Les seuils sont réglables par l'administrateur.
