import pytest
from fastapi.testclient import TestClient

from app.core.config import Environment, Settings
from app.main import create_app


def make_settings(**overrides) -> Settings:
    """Réglages de test, sans jamais lire le fichier .env local."""
    values = {"app_env": Environment.TEST, "allowed_hosts": ["testserver"]}
    values.update(overrides)
    return Settings(_env_file=None, **values)


@pytest.fixture
def client() -> TestClient:
    return TestClient(create_app(make_settings()))


@pytest.fixture
def prod_client() -> TestClient:
    settings = make_settings(
        app_env=Environment.PRODUCTION,
        cors_origins=["https://app.trillionx.example"],
        web_app_url="https://app.trillionx.example",
    )
    return TestClient(create_app(settings), base_url="https://testserver")
