"""Couche d'adaptation vers Composio (remplaçable sans toucher au reste du code).

Noms vérifiés dans le SDK Python officiel `composio` 0.35.0 :
`Composio().tools.execute(slug, arguments, connected_account_id=…, version=…)` renvoie
`{"successful": bool, "data": dict, "error": str | None}` ; `connected_accounts.link/get/list` ;
`auth_configs.list/create`.
"""

import logging
from dataclasses import dataclass
from functools import lru_cache
from typing import Any, Protocol

from app.core.config import Settings, get_settings

log = logging.getLogger("trix.composio")

# États Composio → états de TRIX (section 13 du dossier).
ETATS = {
    "ACTIVE": "actif",
    "INITIALIZING": "connexion_en_cours",
    "INITIATED": "connexion_en_cours",
    "EXPIRED": "a_reconnecter",
    "INACTIVE": "a_reconnecter",
    "REVOKED": "a_reconnecter",
    "FAILED": "erreur",
}


class OutilIndisponible(Exception):
    """Erreur passagère (réseau, limite de débit, panne) : un nouvel essai sera tenté."""


class ErreurOutil(Exception):
    """Refus définitif de l'outil (paramètre invalide, connexion expirée…)."""

    def __init__(self, message: str, connexion_expiree: bool = False) -> None:
        super().__init__(message)
        self.connexion_expiree = connexion_expiree


@dataclass(frozen=True)
class CompteConnecte:
    id: str
    etat: str  # état TRIX


class Connecteur(Protocol):
    def executer(
        self, outil: str, arguments: dict[str, Any], compte_id: str, utilisateur: str
    ) -> dict[str, Any]: ...
    def lien_connexion(
        self, utilisateur: str, auth_config_id: str, retour: str
    ) -> tuple[str, str]: ...
    def comptes(self, utilisateur: str, toolkit: str) -> list[CompteConnecte]: ...
    def auth_config(self, toolkit: str) -> str: ...


class ComposioClient:
    def __init__(self, settings: Settings) -> None:
        if settings.composio_api_key is None:
            raise ErreurOutil("Composio n'est pas configuré (COMPOSIO_API_KEY).")
        if settings.certificats_systeme:
            import truststore

            truststore.inject_into_ssl()  # vérification TLS conservée, magasin du système
        from composio import Composio

        self._s = settings
        self._c = Composio(api_key=settings.composio_api_key.get_secret_value())
        import composio_client

        self._transitoires = tuple(
            getattr(composio_client, nom)
            for nom in (
                "APIConnectionError",
                "APITimeoutError",
                "RateLimitError",
                "InternalServerError",
            )
            if hasattr(composio_client, nom)
        )

    def _version(self, outil: str) -> str:
        """Version figée de l'outil : une mise à jour chez Composio ne change rien sans nous."""
        from app.agent.outils import OUTILS

        toolkit = OUTILS[outil].toolkit if outil in OUTILS else None
        version = (
            self._s.composio_version_gmail
            if toolkit == "gmail"
            else self._s.composio_versions.get(toolkit or "")
        )
        if not version:
            raise ErreurOutil(f"Version de l'outil {outil} non figée : exécution refusée.")
        return version

    def executer(
        self, outil: str, arguments: dict[str, Any], compte_id: str, utilisateur: str
    ) -> dict[str, Any]:
        # Composio exige l'utilisateur propriétaire en plus du compte connecté.
        version = self._version(outil)
        try:
            reponse = self._c.tools.execute(
                outil,
                arguments,
                connected_account_id=compte_id,
                user_id=utilisateur,
                version=version,
            )
        except self._transitoires as exc:
            raise OutilIndisponible(type(exc).__name__) from exc
        except Exception as exc:  # noqa: BLE001 — toute autre erreur est définitive
            raise ErreurOutil(f"Composio a refusé la demande ({type(exc).__name__}).") from exc
        if not reponse.get("successful"):
            message = str(reponse.get("error") or "Échec de l'outil.")[:300]
            expiree = any(m in message.lower() for m in ("expired", "revoked", "invalid_grant"))
            raise ErreurOutil(message, connexion_expiree=expiree)
        return reponse.get("data") or {}

    def lien_connexion(self, utilisateur: str, auth_config_id: str, retour: str) -> tuple[str, str]:
        # allow_multiple : reconnecter (compte expiré, autre version de TRIX) doit rester possible ;
        # « actualiser » retient ensuite le compte actif le plus récent.
        try:
            demande = self._c.connected_accounts.link(
                utilisateur, auth_config_id, callback_url=retour, allow_multiple=True
            )
        except self._transitoires as exc:
            raise ErreurOutil("Composio ne répond pas, réessayez dans un instant.") from exc
        except Exception as exc:  # noqa: BLE001 — jamais d'erreur 500 brute vers l'écran
            log.warning("Lien de connexion refusé : %s", type(exc).__name__)
            raise ErreurOutil(f"Composio a refusé la connexion ({type(exc).__name__}).") from exc
        if not demande.redirect_url:
            raise ErreurOutil("Composio n'a pas fourni de lien de connexion.")
        return demande.id, demande.redirect_url

    def comptes(self, utilisateur: str, toolkit: str) -> list[CompteConnecte]:
        reponse = self._c.connected_accounts.list(
            user_ids=[utilisateur],
            toolkit_slugs=[toolkit],
            order_by="updated_at",
            order_direction="desc",
        )
        return [
            CompteConnecte(id=c.id, etat=ETATS.get(str(c.status), "erreur")) for c in reponse.items
        ]

    def auth_config(self, toolkit: str) -> str:
        """Configuration d'authentification : celle du .env, sinon l'existante, sinon créée
        (application gérée par Composio — à remplacer par une application Google à droits
        limités avant la mise en ligne, décision D14)."""
        if toolkit == "gmail" and self._s.composio_gmail_auth_config_id:
            return self._s.composio_gmail_auth_config_id
        existantes = self._c.auth_configs.list(toolkit_slug=toolkit)
        if getattr(existantes, "items", None):
            return existantes.items[0].id
        return self._c.auth_configs.create(toolkit, {"type": "use_composio_managed_auth"}).id


@lru_cache
def _client_partage() -> ComposioClient:
    return ComposioClient(get_settings())


def get_composio() -> Connecteur:
    return _client_partage()
