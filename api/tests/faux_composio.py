"""Faux Composio pour les tests : aucun appel réseau, aucune vraie boîte Gmail touchée."""

from typing import Any

from app.integrations.composio_client import CompteConnecte, ErreurOutil


class FauxComposio:
    def __init__(self) -> None:
        self.appels: list[tuple[str, dict[str, Any], str]] = []
        self.etat = "actif"
        self.expiree = False
        # Ce que « contient » la boîte (modifiable par un test, ex. un mail piégé).
        self.boite: dict[str, Any] = {
            "messages": [{"messageId": "18c0ffee", "subject": "Demande de démo"}]
        }

    def auth_config(self, toolkit: str) -> str:
        return f"ac_test_{toolkit}"

    def lien_connexion(self, utilisateur: str, auth_config_id: str, retour: str) -> tuple[str, str]:
        return "cr_test", "https://accounts.google.com/o/oauth2/v2/auth?test=1"

    def comptes(self, utilisateur: str, toolkit: str) -> list[CompteConnecte]:
        return [CompteConnecte(id="ca_test", etat=self.etat)]

    def executer(
        self, outil: str, arguments: dict[str, Any], compte_id: str, utilisateur: str
    ) -> dict[str, Any]:
        # Comme le vrai Composio : l'utilisateur propriétaire est obligatoire.
        if utilisateur != "trillionx-entreprise":
            raise ErreurOutil("User ID is required with connected account.")
        self.appels.append((outil, arguments, compte_id))
        if self.expiree:
            raise ErreurOutil("Connected account expired", connexion_expiree=True)
        if outil == "GMAIL_GET_PROFILE":
            return {"emailAddress": "boite.entreprise@exemple.gn"}
        return self.boite
