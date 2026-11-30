# TRIX · TRILLIONX

Agent d'intelligence artificielle qui surveille l'activité de TRILLIONX, prépare le travail répétitif
et prévient l'équipe quand une décision humaine est nécessaire.

## Structure

| Dossier | Contenu |
|---|---|
| `api/` | Serveur FastAPI (règles, agent, connexions) |
| `supabase/` | Base de données : migrations, règles RLS, tests |
| `web/` | Application web Vue.js (à venir) |
| `mobile/` | Application mobile Expo (à venir) |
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
| `/admin/invitations`, `/admin/membres` | administration (administrateur doublement vérifié) |
| `/invitations/verifier`, `/invitations/accepter` | pages publiques du lien d'invitation (24 h) |
| `/crm/entreprises`, `/crm/contacts`, `/crm/opportunites`, `/crm/activites`, `/crm/pipeline` | CRM, filtré par la base selon le rôle |
| `/crm/produits`, `/crm/etapes` | référentiels |

Base de données locale : voir `supabase/README.md`.

## Sécurité

Lire `docs/securite/modele-de-menaces.md` avant toute contribution. Aucun secret dans le code.
