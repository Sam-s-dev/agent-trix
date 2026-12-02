"""Crée l'administrateur à partir de api/.env (jamais d'identifiant écrit dans le code).

    PREMIER_ADMIN_EMAIL=...
    PREMIER_ADMIN_NOM=...
    PREMIER_ADMIN_MOT_DE_PASSE=...      (12 caractères minimum, majuscule, chiffre, symbole)

Lancement : `uv run python -m app.creer_admin`. Sans effet si le compte existe déjà, donc
relançable après chaque réinitialisation de la base locale. En production, refusé dès qu'un
administrateur actif existe (les suivants passent par une invitation).
Le mot de passe n'est jamais affiché. À la première connexion, la double vérification est
demandée (obligatoire pour ce rôle).
"""

import sys

from app.core.config import Settings, get_settings
from app.core.securite import normaliser_email, problemes_mot_de_passe
from app.core.supabase import Supabase, get_supabase


class CreationRefusee(Exception):
    pass


def creer_admin(settings: Settings, sb: Supabase) -> str:
    if not settings.premier_admin_email or settings.premier_admin_mot_de_passe is None:
        raise CreationRefusee(
            "Renseignez PREMIER_ADMIN_EMAIL et PREMIER_ADMIN_MOT_DE_PASSE dans api/.env."
        )
    try:
        email = normaliser_email(settings.premier_admin_email)
    except ValueError as err:
        raise CreationRefusee("PREMIER_ADMIN_EMAIL n'est pas une adresse valide.") from err
    mot_de_passe = settings.premier_admin_mot_de_passe.get_secret_value()
    manques = problemes_mot_de_passe(mot_de_passe)
    if manques:
        raise CreationRefusee("Mot de passe trop faible : il manque " + ", ".join(manques) + ".")

    if sb.system.select("members", {"select": "id", "email": f"eq.{email}"}):
        return f"Le compte {email} existe déjà : rien n'a été modifié."
    if settings.is_production and sb.system.select(
        "members",
        {"select": "id", "role_id": "eq.administrateur", "status": "eq.actif", "limit": "1"},
    ):
        raise CreationRefusee(
            "Un administrateur existe déjà : invitez les suivants depuis l'application."
        )

    nom = settings.premier_admin_nom.strip()[:200] or "Administrateur"
    user_id = sb.admin_creer_utilisateur(email, mot_de_passe, nom)
    try:
        sb.system.insert(
            "members",
            {"id": user_id, "email": email, "full_name": nom, "role_id": "administrateur"},
        )
    except Exception:
        sb.admin_supprimer_utilisateur(user_id)  # pas de compte à moitié créé
        raise
    return (
        f"Administrateur créé : {email}. À la première connexion, activez la double "
        "vérification. Vous pouvez maintenant retirer PREMIER_ADMIN_MOT_DE_PASSE de api/.env."
    )


def main() -> None:
    try:
        print(creer_admin(get_settings(), get_supabase()))
    except CreationRefusee as exc:
        print(f"Refusé : {exc}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
