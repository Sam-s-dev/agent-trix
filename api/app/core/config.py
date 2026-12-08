"""Configuration de l'API, lue depuis les variables d'environnement (fichier .env en local).

Règles :
- les secrets sont des `SecretStr` : jamais affichés dans un log, une erreur ou un repr ;
- une clé inconnue dans .env fait échouer le démarrage (faute de frappe = erreur visible) ;
- la production refuse les réglages dangereux (hôtes ou origines « * », http, SMTP non chiffré).
"""

from enum import StrEnum
from functools import lru_cache
from typing import Literal

from pydantic import Field, SecretStr, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict


class Environment(StrEnum):
    DEVELOPMENT = "development"
    TEST = "test"
    PRODUCTION = "production"


class AIProvider(StrEnum):
    GROQ = "groq"
    ANTHROPIC = "anthropic"


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=".env",
        env_file_encoding="utf-8",
        extra="forbid",
        case_sensitive=False,
    )

    app_env: Environment = Environment.DEVELOPMENT

    # Hôtes acceptés dans l'en-tête Host, et origines web autorisées (CORS).
    allowed_hosts: list[str] = ["localhost", "127.0.0.1"]
    cors_origins: list[str] = []

    # Adresse de l'application web (liens envoyés par e-mail).
    web_app_url: str = "http://localhost:5173"

    # Supabase. La clé secrète est réservée aux tâches système listées (voir core/supabase.py).
    supabase_url: str | None = None
    supabase_publishable_key: str | None = None
    supabase_secret_key: SecretStr | None = None

    # Envoi d'e-mails par SMTP (service externe en production, boîte de test en local).
    smtp_host: str | None = None
    smtp_port: int = 587
    smtp_security: Literal["starttls", "ssl", "none"] = "starttls"
    smtp_username: str | None = None
    smtp_password: SecretStr | None = None
    smtp_from: str = "TRIX · TRILLIONX <no-reply@localhost>"

    # Composio (étape 5)
    composio_api_key: SecretStr | None = None
    # Identifiant, chez Composio, de « l'entreprise » qui possède les connexions d'entreprise.
    composio_utilisateur_entreprise: str = "trillionx-entreprise"
    # Configuration d'authentification Gmail (vide : créée ou retrouvée automatiquement).
    composio_gmail_auth_config_id: str | None = None
    # Version FIGÉE des outils Gmail : une mise à jour chez Composio ne change rien sans nous.
    composio_version_gmail: str = "20261125_00"
    # Versions FIGÉES des autres boîtes (vérifiées le 2026-12-02). Sans version : refus.
    composio_versions: dict[str, str] = {
        "googlecalendar": "20261125_00",
        "googledrive": "20261125_00",
        "googledocs": "20261125_00",
        "googlesheets": "20261125_00",
    }
    # Développement derrière un proxy/antivirus : utiliser les certificats du système.
    certificats_systeme: bool = False

    # Premier administrateur, créé par `uv run python -m app.creer_admin` (jamais dans le code).
    # Après création, la ligne du mot de passe peut être retirée de .env.
    premier_admin_email: str | None = None
    premier_admin_nom: str = "Administrateur"
    premier_admin_mot_de_passe: SecretStr | None = None

    # Hébergement à un seul service (offre gratuite) : la tâche de fond tourne dans l'API.
    tache_de_fond_integree: bool = False

    # Images de la facture (logos, cachet et signature du gérant) : dossier PRIVÉ, hors Git.
    # Logos : logo_trillionx.png, logo_<code produit en minuscules>.png ; cachet_signature.png.
    dossier_images_facture: str = "../donnees-privees/facture"

    # Modèle IA (étape 6) — derrière une couche d'adaptation, Groq au départ (décision D6)
    ai_provider: AIProvider = AIProvider.GROQ
    ai_model: str = Field(default="openai/gpt-oss-120b", min_length=1)
    # Utilisé si le modèle principal ne répond pas (quota, panne).
    ai_model_secours: str | None = "openai/gpt-oss-20b"
    # Détecteur de tentatives de manipulation, appliqué aux contenus externes (mails…).
    ai_model_garde: str | None = "meta-llama/llama-prompt-guard-2-86m"
    # Au-delà de ce score, un contenu externe est retiré avant que TRIX ne le lise.
    seuil_manipulation: float = 0.5
    groq_api_key: SecretStr | None = None
    anthropic_api_key: SecretStr | None = None

    @property
    def is_production(self) -> bool:
        return self.app_env is Environment.PRODUCTION

    @model_validator(mode="after")
    def _refuser_reglages_dangereux_en_production(self) -> "Settings":
        if not self.is_production:
            return self
        if not self.allowed_hosts or "*" in self.allowed_hosts:
            raise ValueError("ALLOWED_HOSTS doit lister des hôtes précis en production.")
        for origin in self.cors_origins:
            if origin == "*" or not origin.startswith("https://"):
                raise ValueError(
                    "CORS_ORIGINS : seules des origines https:// précises en production."
                )
        if not self.web_app_url.startswith("https://"):
            raise ValueError("WEB_APP_URL doit être en https:// en production.")
        if self.supabase_url and not self.supabase_url.startswith("https://"):
            raise ValueError("SUPABASE_URL doit être en https:// en production.")
        if self.smtp_host and self.smtp_security == "none":
            raise ValueError("SMTP_SECURITY ne peut pas être « none » en production.")
        return self


@lru_cache
def get_settings() -> Settings:
    return Settings()
