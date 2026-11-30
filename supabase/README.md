# Base de données (Supabase local)

Prérequis : Docker démarré, puis `npm install` à la racine (CLI Supabase à version figée).

| Commande | Effet |
|---|---|
| `npm run db:start` | démarre Supabase en local (Studio : <http://127.0.0.1:54323>) |
| `npm run db:reset` | recrée la base depuis les migrations |
| `npm run db:test` | lance les tests RLS et droits (pgTAP) |
| `npm run db:lint` | analyse de sécurité de la base |
| `npm run db:stop` | arrête Supabase |

Si un proxy ou un antivirus bloque les téléchargements : `$env:NODE_OPTIONS="--use-system-ca"`.

## Règles

- Chaque table : RLS activée, GRANT explicites, jamais de DELETE, et un test dans `tests/database/`.
- Les fonctions d'aide sont dans le schéma `private` (non exposé par l'API).
- Droits : `private.space_access(espace)`, `private.sub_space_access(sous_espace)`,
  `private.can_read(espace)`, `private.can_write(espace)`, `private.is_admin()`.
- Un membre n'a de droits que s'il est `actif` ; Administrateur, Responsable commercial et Finance
  doivent en plus être connectés avec la double vérification (jeton `aal2`).
- Configuration durcie (`config.jsonc`) : pas d'inscription libre, mots de passe de 12 caractères
  avec majuscules, chiffres et symboles, e-mail confirmé, double vérification TOTP activée.
