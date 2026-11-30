"""Tests de la protection P13 (en-têtes, hôtes, docs) et P14 (secrets) du modèle de menaces."""

import pytest
from fastapi.testclient import TestClient
from pydantic import ValidationError

from app.core.config import Environment
from app.main import create_app
from tests.conftest import make_settings

EN_TETES_OBLIGATOIRES = {
    "x-content-type-options": "nosniff",
    "x-frame-options": "DENY",
    "referrer-policy": "no-referrer",
    "cache-control": "no-store",
}


def test_en_tetes_de_securite_presents(client):
    response = client.get("/health")
    for nom, valeur in EN_TETES_OBLIGATOIRES.items():
        assert response.headers[nom] == valeur
    assert "default-src 'none'" in response.headers["content-security-policy"]


def test_en_tetes_presents_meme_sur_une_erreur_404(client):
    response = client.get("/n-existe-pas")
    assert response.status_code == 404
    assert response.headers["x-content-type-options"] == "nosniff"


def test_hsts_uniquement_en_production(client, prod_client):
    assert "strict-transport-security" not in client.get("/health").headers
    assert "max-age=" in prod_client.get("/health").headers["strict-transport-security"]


def test_hote_non_autorise_rejete():
    app = create_app(make_settings(allowed_hosts=["api.trillionx.example"]))
    response = TestClient(app).get("/health")  # Host: testserver
    assert response.status_code == 400
    assert response.headers["x-frame-options"] == "DENY"


def test_documentation_masquee_en_production(prod_client):
    assert prod_client.get("/docs").status_code == 404
    assert prod_client.get("/openapi.json").status_code == 404


def test_documentation_disponible_hors_production(client):
    assert client.get("/openapi.json").status_code == 200


def test_cors_refuse_une_origine_inconnue(prod_client):
    response = prod_client.get("/health", headers={"Origin": "https://pirate.example"})
    assert "access-control-allow-origin" not in response.headers


@pytest.mark.parametrize(
    ("hosts", "origins"),
    [
        (["*"], []),
        ([], []),
        (["api.trillionx.example"], ["*"]),
        (["api.trillionx.example"], ["http://app.trillionx.example"]),
    ],
)
def test_production_refuse_les_reglages_dangereux(hosts, origins):
    with pytest.raises(ValidationError):
        make_settings(app_env=Environment.PRODUCTION, allowed_hosts=hosts, cors_origins=origins)


def test_les_secrets_ne_sont_jamais_affiches():
    secret = "sk-ceci-est-un-secret-de-test"
    settings = make_settings(groq_api_key=secret, supabase_service_role_key=secret)
    assert secret not in repr(settings)
    assert secret not in str(settings.model_dump())
    assert settings.groq_api_key.get_secret_value() == secret


def test_cle_inconnue_refusee():
    with pytest.raises(ValidationError):
        make_settings(cle_inventee="x")
