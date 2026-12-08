# Mettre TRIX en ligne (100 % gratuit)

Choix validé le 2026-12-08 : **Supabase** (base, connexion, fichiers) + **Render** (API et tâche
de fond) + **Cloudflare Pages** (application web installable, PWA).

Règles :
- **Vous** créez les comptes et **vous** tapez les clés secrètes, toujours dans les tableaux de
  bord (jamais dans Git, jamais dans une conversation).
- Rien ne part en production tout seul : Render et Cloudflare sont réglés en déploiement manuel.
- Gardez tous les mots de passe dans un gestionnaire de mots de passe.

Comptez environ 1 h la première fois.

---

## Étape 1 — Supabase (la base)

1. Créez un compte sur <https://supabase.com> (connexion avec GitHub).
2. **New project** :
   - nom : `trix` ;
   - mot de passe de la base : cliquez sur *Generate a password* et gardez-le ;
   - région : **Central EU (Frankfurt)**, la même que Render ;
   - offre : **Free**.
3. Dans votre terminal, à la racine du projet :
   ```
   npx supabase login
   npx supabase link --project-ref <REF>
   npx supabase db push
   ```
   - `<REF>` est la suite de lettres dans l'adresse du projet :
     `https://supabase.com/dashboard/project/<REF>`.
   - Le mot de passe de la base vous est demandé : tapez-le vous-même.
   - `db push` installe toutes les tables, les règles de sécurité et les stockages privés.
4. Chargez les données privées (catalogue, skills, textes des factures). Prenez la chaîne de
   connexion dans **Connect › Session pooler**, remplacez `[YOUR-PASSWORD]`, puis :
   ```
   docker run --rm -i -v "${PWD}/donnees-privees:/d" postgres:17 psql "<CHAINE>" -v ON_ERROR_STOP=1 -f /d/catalogue.sql -f /d/skills.sql -f /d/factures.sql
   ```
5. **Authentication › Sign In / Providers** :
   - *Allow new users to sign up* : **désactivé**. On entre seulement sur invitation.
   - *Confirm email* : activé.
6. **Authentication › Passwords** (ou *Policies*) :
   - longueur minimale **12** ;
   - exigences : minuscules, majuscules, chiffres et symboles.
7. **Authentication › Multi-Factor** : **TOTP activé** (double vérification).
8. **Authentication › URL Configuration** : à remplir à l'étape 4, quand l'adresse Cloudflare
   sera connue.
9. **Authentication › Emails › SMTP Settings** : activez *Custom SMTP* avec Brevo (gratuit,
   300 e-mails par jour), avec les mêmes valeurs qu'à l'étape 2.
10. **Storage › facture-identite** : déposez les 3 images du dossier `donnees-privees/facture/`.
    Ce stockage est privé : aucun membre, même administrateur, ne peut lire ces images ; seul
    le serveur le peut, et seulement pour une facture approuvée.
    - `logo_trillionx.png`
    - `logo_ord.png`
    - `cachet_signature.png`
11. **Project Settings › API Keys** : notez la *Publishable key* et la *Secret key*. La Secret
    key ne va QUE dans Render, jamais dans le web.

## Étape 2 — Render (l'API)

1. Créez un compte sur <https://render.com> (connexion avec GitHub) et autorisez l'accès au
   dépôt `agent-trix`.
2. **New › Blueprint** : choisissez le dépôt. Render lit `render.yaml` et prépare le service
   `trix-api` (offre Free, Francfort, déploiement manuel).
3. Remplissez les valeurs demandées :

   | Clé | Valeur |
   |---|---|
   | `SUPABASE_URL` | `https://<REF>.supabase.co` |
   | `SUPABASE_PUBLISHABLE_KEY` | Publishable key (étape 1.11) |
   | `SUPABASE_SECRET_KEY` | Secret key (étape 1.11) |
   | `GROQ_API_KEY` | votre clé Groq |
   | `COMPOSIO_API_KEY` | votre clé de projet Composio |
   | `SMTP_HOST` / `SMTP_PORT` | `smtp-relay.brevo.com` / `587` |
   | `SMTP_USERNAME` / `SMTP_PASSWORD` | identifiants SMTP Brevo |
   | `SMTP_FROM` | `TRIX · TRILLIONX <adresse validée chez Brevo>` |
   | `ALLOWED_HOSTS` | `["trix-api.onrender.com"]` (l'adresse que Render affiche) |
   | `CORS_ORIGINS` | provisoire `["https://exemple.pages.dev"]`, corrigé à l'étape 4 |
   | `WEB_APP_URL` | provisoire `https://exemple.pages.dev`, corrigé à l'étape 4 |

4. **Manual Deploy › Deploy latest commit**. Vérifiez ensuite que
   `https://trix-api.onrender.com/health` répond.

## Étape 3 — Cloudflare Pages (l'application web)

1. Créez un compte sur <https://dash.cloudflare.com> (gratuit).
2. **Workers & Pages › Create › Pages › Connect to Git** : choisissez le dépôt.
3. Réglages de construction :
   - Framework preset : *None*
   - Build command : `npm run build`
   - Build output directory : `dist`
   - Root directory : `web`
4. Variables d'environnement (ce ne sont pas des secrets) :

   | Variable | Valeur |
   |---|---|
   | `VITE_SUPABASE_URL` | `https://<REF>.supabase.co` |
   | `VITE_SUPABASE_PUBLISHABLE_KEY` | Publishable key (JAMAIS la Secret key) |
   | `VITE_API_URL` | `https://trix-api.onrender.com` |
   | `NODE_VERSION` | `24` |

5. Nom du projet : `trix-trillionx`. L'adresse sera `https://trix-trillionx.pages.dev`.
6. Après le premier déploiement : **Settings › Builds › Branch control** → désactivez les
   déploiements automatiques. Ensuite, vous redéployez à la demande (*Retry deployment*).

## Étape 4 — Relier les trois

1. **Render › Environment** :
   - `CORS_ORIGINS` = `["https://trix-trillionx.pages.dev"]`
   - `WEB_APP_URL` = `https://trix-trillionx.pages.dev`

   Puis *Manual Deploy*.
2. **Supabase › Authentication › URL Configuration** :
   - Site URL : `https://trix-trillionx.pages.dev`
   - Redirect URLs : `https://trix-trillionx.pages.dev/**`

## Étape 5 — Garder l'API éveillée (gratuit)

Render Free s'endort après 15 minutes sans visite (1 minute de réveil), et la tâche de fond
s'arrête avec lui. Pour l'éviter, créez un compte gratuit sur <https://cron-job.org> et ajoutez
une tâche :
- URL : `https://trix-api.onrender.com/health`
- toutes les **10 minutes**

750 h par mois sont incluses : assez pour 24 h/24.

## Étape 6 — Premier administrateur

Dans votre terminal, dans `api/`, définissez **pour cette session seulement** les variables
pointant vers la base en ligne, puis créez le compte :
```
$env:SUPABASE_URL="https://<REF>.supabase.co"
$env:SUPABASE_PUBLISHABLE_KEY="<publishable>"
$env:SUPABASE_SECRET_KEY="<secret>"
$env:PREMIER_ADMIN_EMAIL="<adresse>"
$env:PREMIER_ADMIN_NOM="<nom>"
$env:PREMIER_ADMIN_MOT_DE_PASSE="<mot de passe fort>"
uv run python -m app.creer_admin
```
Fermez ensuite le terminal : les valeurs disparaissent. Connectez-vous sur l'application,
activez la double vérification, puis invitez le second administrateur.

## Étape 7 — Installer TRIX sur le téléphone et l'ordinateur

- **Android (Chrome)** : ouvrez l'adresse › menu ⋮ › *Installer l'application*.
- **iPhone (Safari)** : bouton *Partager* › *Sur l'écran d'accueil*.
- **Ordinateur (Chrome / Edge)** : icône d'installation dans la barre d'adresse.

L'icône est le logo de TRIX, sous le nom **TRIX**.

---

## Limites de l'offre gratuite

| Service | Limite | Effet |
|---|---|---|
| Supabase Free | 500 Mo de base, 1 Go de fichiers ; pause après 7 jours sans activité | le réveil de l'étape 5 et la tâche de fond l'évitent |
| Render Free | 512 Mo de mémoire, 750 h/mois ; redémarrage à chaque déploiement | suffisant pour l'équipe |
| Cloudflare Pages | 500 constructions/mois | aucun effet |
| Groq gratuit | quotas par minute | TRIX patiente puis bascule sur le modèle de secours |

Le jour où l'équipe grandit, on passe Supabase et Render en offre payante sans rien changer
au code.
