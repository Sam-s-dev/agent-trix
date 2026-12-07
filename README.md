# TRIX · TRILLIONX

Agent d'intelligence artificielle qui surveille l'activité de TRILLIONX, prépare le travail répétitif
et prévient l'équipe quand une décision humaine est nécessaire.

## Structure

| Dossier | Contenu |
|---|---|
| `api/` | Serveur FastAPI (règles, agent, connexions) |
| `supabase/` | Base de données : migrations, règles RLS, tests |
| `web/` | Application web Vue.js |
| `mobile/` | Application mobile Expo (iOS et Android) : voir `mobile/README.md` |
| `docs/` | Décisions, espaces, sécurité |

## Démarrer l'API (développement)

```bash
cd api
cp .env.example .env      # puis remplir les valeurs
uv sync
uv run pytest             # tests
uv run uvicorn app.main:app --reload
```

Vérification : <http://127.0.0.1:8000/health> · Documentation interactive (hors production) :
<http://127.0.0.1:8000/docs>

| Routes | Rôle |
|---|---|
| `/moi/analyses-ventes`, `/moi/activite-trix` | tableaux de bord intelligents : indicateurs, entonnoir, tendances, prévisions, activité de TRIX (calculés avec les droits du membre) |
| `/moi`, `/moi/navigation`, `/moi/tableau-de-bord` | profil ; barre latérale (13 espaces et sous-espaces autorisés pour le rôle, tirés des données) ; chiffres et compteurs filtrés par les droits |
| `/admin/invitations`, `/admin/membres` | administration (administrateur doublement vérifié) |
| `/invitations/verifier`, `/invitations/accepter` | pages publiques du lien d'invitation (24 h) |
| `/crm/entreprises`, `/crm/contacts`, `/crm/opportunites`, `/crm/activites`, `/crm/pipeline` | CRM, filtré par la base selon le rôle |
| `/crm/produits`, `/crm/etapes` | référentiels (ajout, modification, suppression = archivage, restauration) |
| `/trix/actions` | demander une action à TRIX (en-tête `Idempotency-Key` obligatoire) ; le serveur la classe |
| `/modeles`, `/modeles/{id}/approuver`, `/modeles/{id}/envoyer` | modèles de messages : écrire, approuver (quatre yeux), archiver, envoyer à un contact du CRM (« moyen » si tout est en règle) |
| `/approbations` | décisions : approuver (avec modification possible), refuser |
| `/notifications`, `/notifications/tout-lire`, `/journal`, `/journal/verifier` | alertes ; journal d'audit et vérification de sa chaîne |
| `/admin/trix/pause`, `/admin/trix/reglages` | bouton pause, délais et plafonds |
| `/trix/conversations`, `/trix/conversations/{id}/messages`, `/trix/conversations/{id}/archiver` | parler à TRIX (conversations privées, plafond de messages par heure) |
| `/integrations`, `/admin/integrations/{outil}/connecter`, `/admin/integrations/{outil}/actualiser` | connexions aux outils via Composio (Gmail, Google Agenda, Drive, Docs, Sheets d'entreprise : `{outil}` = `gmail`, `googlecalendar`, `googledrive`, `googledocs`, `googlesheets`) |

Premier administrateur (identifiants lus dans `api/.env`, jamais dans le code) :
`uv run python -m app.creer_admin` — sans effet si le compte existe déjà.

Tâche de fond (actions dues, rappels, escalades, expirations ; surveillance : résumé du matin,
mails importants des contacts du CRM) : `uv run python -m app.worker`

Base de données locale : voir `supabase/README.md`.

Tests d'intégration : ils utilisent une **base séparée** (`npm run db:test:start`, ports 553xx),
jamais la base de travail. `npm run db:test:reset` la remet à neuf avec les dernières migrations.

## Démarrer l'application web (développement)

```bash
cd web
cp .env.example .env.local   # clé PUBLIQUE uniquement (publishable)
npm install
npm run dev                  # http://localhost:5173
```

Charte graphique n° 1 (blanc et bleu) : `web/src/styles/theme.css`. Police, icônes (Hugeicons) et
logos des outils sont servis localement : la page ne contacte aucun site extérieur.

## Sécurité

Lire `docs/securite/modele-de-menaces.md` avant toute contribution. Aucun secret dans le code.
