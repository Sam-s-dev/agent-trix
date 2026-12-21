# Mettre TRIX en ligne (100 % gratuit)

Choix validé le 2026-12-08 : **Supabase** (base, connexion, fichiers) + **Render** (API et tâche
de fond) + **Cloudflare Pages** (application web installable, PWA).

Règles :
- **Vous** créez les comptes et **vous** tapez les clés secrètes, toujours dans les tableaux de
  bord (jamais dans Git, jamais dans une conversation).
- Rien ne part en production tout seul : Render et Cloudflare sont réglés en déploiement manuel.
- Gardez tous les mots de passe dans un gestionnaire de mots de passe.

Comptez environ 1 h la première fois.

## Adresses actuelles (mises en ligne le 2026-12-08)

| Quoi | Adresse |
|---|---|
| Application TRIX (à ouvrir et installer) | <https://trix-trillionx.pages.dev> |
| API | `https://trix-api-lq2g.onrender.com` (vérification : `/health`) |
| Base Supabase | projet `hojbbdvamxxevbrytpcm`, région eu-west-1 (Irlande) |

Render a ajouté `-lq2g` au nom `trix-api` (nom déjà pris) : partout ci-dessous, utilisez
l'adresse que Render affiche réellement.

---

## Étape 1 — Supabase (la base)

1. Créez un compte sur <https://supabase.com> (connexion avec GitHub).
2. **New project** :
   - nom : `trix` ;
   - mot de passe de la base : cliquez sur *Generate a password* et gardez-le ;
   - région : en Europe, proche de Render (Francfort). Le projet actuel est en eu-west-1 ;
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
   300 e-mails par jour), avec les mêmes identifiants qu'à l'étape 2 (ici le port `587`
   fonctionne : seul Render bloque ce port).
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
   | `SMTP_HOST` / `SMTP_PORT` | `smtp-relay.brevo.com` / **`2525`** (Render gratuit bloque 25, 465 et 587 : avec 587, les invitations échouent) |
   | `SMTP_USERNAME` / `SMTP_PASSWORD` | identifiants SMTP Brevo |
   | `SMTP_FROM` | `TRIX · TRILLIONX <adresse validée chez Brevo>` |
   | `ALLOWED_HOSTS` | `["trix-api-lq2g.onrender.com"]` (l'adresse que Render affiche) |
   | `CORS_ORIGINS` | provisoire `["https://exemple.pages.dev"]`, corrigé à l'étape 4 |
   | `WEB_APP_URL` | provisoire `https://exemple.pages.dev`, corrigé à l'étape 4 |

4. **Manual Deploy › Deploy latest commit**. Vérifiez ensuite que
   `https://trix-api-lq2g.onrender.com/health` répond.

## Étape 3 — Cloudflare Pages (l'application web)

L'application est construite sur l'ordinateur, puis envoyée telle quelle à Cloudflare
(« envoi direct ») : rien ne se publie seul depuis GitHub.

1. Créez un compte sur <https://dash.cloudflare.com> (gratuit), puis un jeton :
   **My Profile › API Tokens › Create Token › modèle « Edit Cloudflare Workers »**.
2. Construisez l'application avec les valeurs de production (ce ne sont pas des secrets) :

   | Variable | Valeur |
   |---|---|
   | `VITE_SUPABASE_URL` | `https://<REF>.supabase.co` |
   | `VITE_SUPABASE_PUBLISHABLE_KEY` | Publishable key (JAMAIS la Secret key) |
   | `VITE_API_URL` | `https://trix-api-lq2g.onrender.com` |

   puis `npm run build` dans `web/`.
3. Vérifiez qu'aucune clé secrète (`sb_secret_…`) ni adresse locale (`127.0.0.1:8000`) n'est
   dans `web/dist/assets`.
4. Publiez avec l'outil `wrangler` (version 4), **lancé depuis un dossier hors du projet**, avec
   `CLOUDFLARE_API_TOKEN` et `CLOUDFLARE_ACCOUNT_ID` dans l'environnement :
   ```
   npx wrangler@4 pages project create trix-trillionx --production-branch main --force
   npx wrangler@4 pages deploy <chemin>/web/dist --project-name trix-trillionx --branch main --commit-dirty=true
   ```
   - La création ne se fait qu'**une fois**. `--force` y est indispensable : sans lui,
     Cloudflare crée un « Worker » (autre adresse, en `workers.dev`) au lieu d'un projet Pages.
   - Lancé depuis `web/`, wrangler **modifie seul** `package.json` et `vite.config.ts` et
     ajoute des dépendances non vérifiées : à refuser (`git checkout` de ces fichiers).
5. L'adresse est `https://trix-trillionx.pages.dev`. Pour une mise à jour : refaire les
   étapes 2 à 4 (sans la création).
6. Un Worker `trix-trillionx` créé par erreur le 2026-12-08 existe encore, **désactivé** (son
   adresse `workers.dev` est coupée). Il ne sert à rien et ne coûte rien.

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
- URL : `https://trix-api-lq2g.onrender.com/health`
- toutes les **10 minutes**

750 h par mois sont incluses, mais **pour tout l'espace Render**, pas par service. TRIX
éveillé 24 h/24 en consomme environ 744 : si d'autres services gratuits du même espace
restent aussi éveillés, l'espace dépasse le quota et tout s'arrête jusqu'au mois suivant.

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
