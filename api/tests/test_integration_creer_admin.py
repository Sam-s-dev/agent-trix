"""Intégration (Supabase local) : création de l'administrateur depuis .env."""

import pytest

from app.core.config import Environment
from app.creer_admin import CreationRefusee, creer_admin
from tests.conftest import make_settings
from tests.supabase_local import (
    MDP,
    SI_SUPABASE_LOCAL,
    connexion,
    nouvel_email,
    sb,  # noqa: F401 — fixture
)

pytestmark = SI_SUPABASE_LOCAL


def test_creation_idempotente(sb):  # noqa: F811
    email = nouvel_email()
    reglages = make_settings(
        premier_admin_email=email.upper(), premier_admin_mot_de_passe=MDP, premier_admin_nom="A B"
    )
    assert "créé" in creer_admin(reglages, sb)
    ligne = sb.system.select("members", {"select": "role_id,status", "email": f"eq.{email}"})
    assert ligne == [{"role_id": "administrateur", "status": "actif"}]
    assert connexion(email).status_code == 200
    # Relancer ne change rien (le mot de passe n'est pas réinitialisé).
    autre = make_settings(premier_admin_email=email, premier_admin_mot_de_passe="Autre-Mdp-2026!")
    assert "existe déjà" in creer_admin(autre, sb)
    assert connexion(email).status_code == 200


@pytest.mark.parametrize(
    ("email", "mdp", "message"),
    [
        (None, None, "Renseignez"),
        ("pas-une-adresse", MDP, "adresse valide"),
        ("x@trillionx.test", "court", "trop faible"),
    ],
)
def test_refus(sb, email, mdp, message):  # noqa: F811
    with pytest.raises(CreationRefusee, match=message):
        creer_admin(make_settings(premier_admin_email=email, premier_admin_mot_de_passe=mdp), sb)


def test_production_un_seul_premier_admin(sb):  # noqa: F811
    reglages = make_settings(
        app_env=Environment.PRODUCTION,
        allowed_hosts=["api.trillionx.example"],
        web_app_url="https://app.trillionx.example",
        premier_admin_email=nouvel_email(),
        premier_admin_mot_de_passe=MDP,
    )
    with pytest.raises(CreationRefusee, match="existe déjà"):
        creer_admin(reglages, sb)
