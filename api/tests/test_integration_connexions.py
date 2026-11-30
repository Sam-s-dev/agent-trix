"""Intégration (Supabase local + faux Composio) : connexion Gmail d'entreprise et exécution."""

import uuid

import pytest

from app.agent.service import proposer_action
from app.core.auth import MembreConnecte
from app.integrations import composio_client
from app.integrations.composio_client import get_composio
from tests.faux_composio import FauxComposio
from tests.supabase_local import (
    SI_SUPABASE_LOCAL,
    api,  # noqa: F401 — fixture
    h,
    membre,
    sb,  # noqa: F401 — fixture
    settings_local,  # noqa: F401 — fixture
)

pytestmark = SI_SUPABASE_LOCAL


@pytest.fixture
def faux(api, monkeypatch):  # noqa: F811
    f = FauxComposio()
    api.app.dependency_overrides[get_composio] = lambda: f
    monkeypatch.setattr(composio_client, "get_composio", lambda: f)
    return f


def _m(m: dict) -> MembreConnecte:
    return MembreConnecte(id=m["id"], email=m["email"], jeton=m["jeton"])


def test_connexion_gmail_et_lecture(api, sb, faux):  # noqa: F811
    admin = membre(sb, "administrateur", double_verification=True)
    com = membre(sb, "commercial")

    # Seul l'administrateur connecte un outil d'entreprise.
    assert (
        api.post("/admin/integrations/gmail/connecter", headers=h(com["jeton"])).status_code == 403
    )
    assert (
        api.post("/admin/integrations/autre/connecter", headers=h(admin["jeton"])).status_code
        == 422
    )

    r = api.post("/admin/integrations/gmail/connecter", headers=h(admin["jeton"]))
    assert r.status_code == 200, r.text
    assert r.json()["lien"].startswith("https://accounts.google.com/")
    etats = {c["toolkit"]: c for c in api.get("/integrations", headers=h(com["jeton"])).json()}
    assert etats["gmail"]["status"] == "connexion_en_cours"  # visible par toute l'équipe

    # Après autorisation chez Google : l'état réel est relevé.
    r = api.post("/admin/integrations/gmail/actualiser", headers=h(admin["jeton"]))
    assert r.status_code == 200, r.text
    assert r.json()["status"] == "actif"
    assert r.json()["account_email"] == "boite.entreprise@exemple.gn"

    # Lecture des mails (« petit ») : exécutée tout de suite, toujours sur le compte connecté.
    action, _ = proposer_action(
        sb,
        _m(com),
        outil="GMAIL_FETCH_EMAILS",
        espace="prospection",
        resume="Lire les mails",
        payload={"max_results": 5, "user_id": "autre.boite@exemple.gn"},
        idempotency_key=uuid.uuid4().hex,
    )
    assert action["level"] == "petit" and action["status"] == "executee", action
    outil, arguments, compte = faux.appels[-1]
    assert outil == "GMAIL_FETCH_EMAILS" and compte == "ca_test"
    assert arguments["user_id"] == "me"  # jamais une autre boîte

    # Suppression définitive : jamais exécutée, Composio n'est même pas appelé.
    nb = len(faux.appels)
    action, _ = proposer_action(
        sb,
        _m(com),
        outil="GMAIL_DELETE_MESSAGE",
        espace="prospection",
        resume="Supprimer",
        payload={"message_id": "18c0ffee"},
        idempotency_key=uuid.uuid4().hex,
    )
    assert action["status"] == "bloquee" and len(faux.appels) == nb

    # Connexion expirée : l'action échoue proprement et la connexion passe « à reconnecter ».
    faux.expiree = True
    action, _ = proposer_action(
        sb,
        _m(com),
        outil="GMAIL_FETCH_EMAILS",
        espace="prospection",
        resume="Lire",
        payload={"max_results": 1},
        idempotency_key=uuid.uuid4().hex,
    )
    assert action["status"] == "echec" and "expired" in action["error"]
    etats = {c["toolkit"]: c for c in api.get("/integrations", headers=h(com["jeton"])).json()}
    assert etats["gmail"]["status"] == "a_reconnecter"

    # Tant qu'elle n'est pas reconnectée, TRIX ne fait rien dans Gmail.
    faux.expiree = False
    nb = len(faux.appels)
    action, _ = proposer_action(
        sb,
        _m(com),
        outil="GMAIL_FETCH_EMAILS",
        espace="prospection",
        resume="Lire",
        payload={"max_results": 1},
        idempotency_key=uuid.uuid4().hex,
    )
    assert action["status"] == "echec" and "Reconnectez" in action["error"]
    assert len(faux.appels) == nb
    assert (
        api.post("/admin/integrations/gmail/actualiser", headers=h(admin["jeton"])).json()["status"]
        == "actif"
    )


def test_envoi_gmail_avec_piece_jointe_ou_expediteur_toujours_approuve(api, sb, faux):  # noqa: F811
    com = membre(sb, "commercial")
    email = f"client.{uuid.uuid4().hex[:8]}@exemple.gn"
    api.post(
        "/crm/contacts",
        headers=h(com["jeton"]),
        json={
            "full_name": "Client",
            "email": email,
            "consent": "oui",
            "consent_source": "Formulaire",
        },
    )
    for extra, raison in (
        ({"attachment": {"name": "devis.pdf"}}, "pièce jointe"),
        ({"from_email": "patron@exemple.gn"}, "expéditeur"),
    ):
        action, classement = proposer_action(
            sb,
            _m(com),
            outil="GMAIL_SEND_EMAIL",
            espace="prospection",
            resume="Suivi",
            payload={"recipient_email": email, "subject": "Bonjour", "body": "Merci.", **extra},
            idempotency_key=uuid.uuid4().hex,
            modele_approuve=True,
        )
        assert classement.niveau == "grand" and action["status"] == "en_attente"
        assert any(raison in r for r in classement.raisons)
