# Application mobile TRIX (React Native + Expo, SDK 58)

Mêmes règles que le web : aucune clé secrète, chaque droit est vérifié par la base et le serveur.
La session est rangée dans le **trousseau chiffré du téléphone** (Keychain iOS, Keystore Android).

## Écrans

- **Connexion** : orbite des outils autour de TRIX, double vérification (code, ou activation en
  un geste : « Ouvrir l'application d'authentification »).
- **Accueil** : constats de TRIX, indicateurs, chiffre gagné, entonnoir, activité de TRIX.
- **TRIX** : conversation, historique, mémoire.
- **Décisions** : approuver ou refuser les demandes de TRIX.
- **Alertes** : notifications.
- **Espaces** : les 13 espaces et sous-espaces autorisés (tirés de la base) ; écrans CRM,
  tableau de bord des ventes, activité, journal, mémoire, modèles, membres, connexions, pause.

## Lancer (développement)

```bash
cd mobile
cp .env.example .env.local     # valeurs PUBLIQUES uniquement
npm install
npx expo start                 # puis scanner le QR code avec l'application Expo Go
```

Sur un téléphone, `127.0.0.1` désigne le téléphone lui-même : dans `.env.local`, mettez l'adresse
IP de l'ordinateur sur le Wi-Fi (ex. `http://192.168.1.20:8000`) et lancez l'API avec
`--host 0.0.0.0`. Aperçu dans le navigateur : `npx expo start --web`.

Vérification des types : `npx tsc --noEmit`.
