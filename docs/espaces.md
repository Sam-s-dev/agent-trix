# Les 13 espaces et leurs sous-espaces

Validé le 2026-11-30. Cette liste sert de **données initiales** (tables `spaces` et `sub_spaces`) :
ajouter, renommer ou retirer un sous-espace ne demande pas de modifier le code.
Les droits se règlent par rôle et par sous-espace. TRIX est accessible depuis tous les espaces.

| # | Espace | Sous-espaces |
|---|---|---|
| 1 | Tableau de bord | Vue générale · Objectifs et trajectoire · Alertes · Activité de TRIX en direct · Comparaison de périodes · Mode projection |
| 2 | Prospection | Prospects · Import et qualification · Score des prospects · Séquences de relance |
| 3 | Ventes et CRM | Contacts · Entreprises · Opportunités (pipeline par produit) · Devis et propositions · Catalogue produits et tarifs · Activités et historique · Prévisions |
| 4 | Clients et support | Fiches clients · Tickets · Base de connaissances · Réponses préparées |
| 5 | Réunions et agenda | Calendrier · Prise de rendez-vous · Comptes rendus · Rappels |
| 6 | Facturation | Factures · Paiements reçus · Impayés et relances · Mobile Money (FedaPay) · Rapports financiers |
| 7 | Équipe et tâches | Mes tâches · Tâches de l'équipe · Tableaux kanban · Performance par membre |
| 8 | Documents | Bibliothèque (Drive) · Modèles · Documents générés par TRIX · Résumés |
| 9 | Marketing | Calendrier éditorial · Réseaux sociaux · Campagnes e-mail · Statistiques |
| 10 | ~~Technique~~ | Archivé le 2026-12-29 (Erreurs, Code et dépôts, Tâches de développement, État des services) |
| 11 | Approbations | En attente · Mes décisions · Historique · Expirées · Règles d'approbation |
| 12 | Notifications et journal | Centre des notifications · Journal d'audit · Activité de TRIX · Mes préférences |
| 13 | Administration | Membres et invitations · Rôles et droits · Connexions aux outils · Réglages de TRIX · Sécurité · Paramètres de l'entreprise |

> **Archivés le 2026-12-29** (décision de l'utilisateur, jamais supprimés, réactivables en effaçant `archived_at`) : l'espace Technique et ses 4 sous-espaces ; Prospection › Segments et listes, Carte de chaleur ; Clients et support › Santé client, Satisfaction.

Produits : Ordivex, SmartSchool, BoutikFlow, N'ma Restaurant, Nobilis X.

## Ce que TRIX fait dans chaque espace (dossier d'origine, section 5)

Ces listes servent de base aux règles du serveur. **La décision D5 prime** : les envois « moyens »
(ex. relance d'un prospect connu avec un modèle approuvé) partent seuls, avec délai d'annulation.

| Espace | TRIX fait seul | Soumis à validation | Jamais |
|---|---|---|---|
| Tableau de bord | chiffres en direct, écarts de trajectoire, rapport du matin, retards | envoyer un rapport hors de l'équipe | modifier un chiffre de vente sans trace |
| Prospection | importer depuis Sheets, doublons, classer (produit, ville, intérêt), brouillons, détecter les réponses, planifier les relances J+2/J+5/J+10 | premier message, lancer une séquence complète | contacter sans accord ou après refus ; envoi de masse sans validation |
| Ventes et CRM | créer/mettre à jour les fiches, prévision pondérée, opportunités dormantes, lier mails et rendez-vous, exporter vers Sheets | changer l'étape d'une grosse opportunité, fusionner deux fiches | supprimer définitivement une fiche |
| Clients et support | questions fréquentes, ouvrir et classer les demandes, résumer, mesurer les délais | prix spéciaux, contrats, litiges ; transmettre à un humain | promettre remise ou remboursement ; donner les infos d'un client à un autre |
| Réunions et agenda | créneaux libres, liens, ordre du jour, rappels internes, résumé de compte rendu et tâches | inviter des clients, déplacer/annuler un rendez-vous client | prétendre assister à une réunion |
| Facturation | soldes, impayés et retards, brouillon de facture, classer les pièces, point de trésorerie | envoyer une facture, relancer un impayé, plan de paiement | encaisser, rembourser, transférer ; modifier un montant facturé sans la Finance |
| Équipe et tâches | tâches depuis réunion ou mail, échéances, charge par membre, blocages | affecter une tâche à un autre membre | supprimer les tâches d'un autre |
| Documents | classer, retrouver, rédiger des projets, répondre à partir des documents | partager hors de l'entreprise, publier un contrat | supprimer définitivement, rendre public |
| Marketing | idées, légendes et scripts, calendrier éditorial, statistiques | publier, lancer une campagne e-mail | publier sans validation ; écrire sans consentement |
| Technique | erreurs fréquentes, résumé des issues, rapport technique | créer une issue ou une pull request | déployer en production, modifier seul la branche principale |

## Outils connectés par phase

| Phase | Outils |
|---|---|
| 1 · Socle | Gmail, Google Agenda, Sheets, Drive, Docs |
| 2 · Prospection et support | WhatsApp, Zoom, Notion, Trello, Typeform |
| 3 · Marketing et technique | Facebook, Instagram, TikTok, YouTube, Mailchimp, GitHub, Sentry, FedaPay (outil personnalisé) |
| Plus tard | HubSpot, Zendesk |
| Écartés | Stripe, PayPal, Coinbase, QuickBooks, Xero, Jira, Linear, Postman, Telegram |

Connexion d'entreprise (faite par l'administrateur, ex. WhatsApp Business, Notion) ou personnelle
(chaque membre, ex. son Gmail et son agenda).

## États et niveaux

- États d'un outil : non connecté · connexion en cours · actif · à reconnecter · erreur · en pause.
- Niveaux de notification : Info · À valider · Urgent · Erreur. Heures calmes (sauf Urgent),
  regroupement, escalade, préférences par membre.
- Alertes CRM : aucun contact depuis 7 jours · devis sans réponse depuis 3 jours · impayé de plus de
  15 jours · rendez-vous sans compte rendu.
