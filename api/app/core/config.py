"""Configuration de l'API, lue depuis les variables d'environnement (fichier .env en local).

Règles :
- les secrets sont des `SecretStr` : jamais affichés dans un log, une erreur ou un repr ;
- une clé inconnue dans .env fait échouer le démarrage (faute de frappe = erreur visible) ;
- la production refuse les réglages dangereux (hôtes ou origines « * », origines en http).
"""

from enum import StrEnum
from functools import lru_cache

from pydantic import SecretStr, model_validator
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

    # Supabase (étape 1)
    supabase_url: str | None = None
    supabase_anon_key: SecretStr | None = None
    supabase_service_role_key: SecretStr | None = None

    # Composio (étape 5)
    composio_api_key: SecretStr | None = None

    # Modèle IA (étape 6) — derrière une couche d'adaptation, Groq au départ (décision D6)
    ai_provider: AIProvider = AIProvider.GROQ
    ai_model: str | None = None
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
        return self


@lru_cache
def get_settings() -> Settings:
    return Settings()
