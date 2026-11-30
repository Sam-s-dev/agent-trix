"""Intégration (Supabase local) : actions de TRIX, approbations, pause, journal, notifications."""

import uuid

import pytest

from app.agent.service import ENVOIS_DE_TEST, proposer_action, traiter_file
from app.core.auth import MembreConnecte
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
def equipe(sb):  # noqa: F811
    return {
        "admin": membre(sb, "administrateur", double_verification=True),
        "resp": membre(sb, "resp_commercial", double_verification=True),
        "com1": membre(sb, "commercial"),
        "com2": membre(sb, "commercial"),
    }


@pytest.fixture(autouse=True)
def _pas_de_pause(sb):  # noqa: F811
    """Chaque test commence et finit avec TRIX actif."""
    yield
    sb.system.rpc("traiter_echeances", {})


def _cle() -> dict:
    return {"Idempotency-Key": uuid.uuid4().hex}


def _contact(api, jeton, consent="oui") -> str:  # noqa: F811
    email = f"client.{uuid.uuid4().hex[:10]}@exemple.gn"
    corps = {"full_name": "Client Test", "email": email, "consent": consent}
    if consent == "oui":
        corps["consent_source"] = "Formulaire"
    assert api.post("/crm/contacts", headers=h(jeton), json=corps).status_code == 201
    return email


def _envoi(dest: str, texte: str = "Bonjour, merci pour votre visite.") -> dict:
    return {
        "outil": "trix.test_envoi",
        "espace": "prospection",
        "resume": "Message de suivi",
        "contenu": {"destinataires": [dest], "texte": texte},
    }


def test_parcours_approbation(api, equipe):  # noqa: F811
    com1, com2, resp, admin = (equipe[k]["jeton"] for k in ("com1", "com2", "resp", "admin"))
    email = _contact(api, com1)

    # 1. Envoi par l'API : sans modèle vérifié par le serveur → toujours « grand ».
    r = api.post("/trix/actions", headers={**h(com1), **_cle()}, json=_envoi(email))
    assert r.status_code == 201, r.text
    action = r.json()
    assert action["level"] == "grand" and action["status"] == "en_attente"
    assert action["recipients"] == [email]

    # 2. Le responsable la voit et est prévenu ; l'autre commercial ne la voit pas.
    assert action["id"] in [a["id"] for a in api.get("/approbations", headers=h(resp)).json()]
    assert action["id"] not in [a["id"] for a in api.get("/approbations", headers=h(com2)).json()]
    notifs = api.get("/notifications", headers=h(resp), params={"non_lues": True}).json()
    notif = next(n for n in notifs if n["action_id"] == action["id"])
    assert notif["level"] == "a_valider"
    assert api.post(f"/notifications/{notif['id']}/lue", headers=h(resp)).json()["read_at"]

    # 3. Le demandeur ne peut pas approuver ; on ne peut pas changer les destinataires.
    r = api.post(f"/approbations/{action['id']}/approuver", headers=h(com1), json={})
    assert r.status_code == 403
    r = api.post(
        f"/approbations/{action['id']}/approuver",
        headers=h(resp),
        json={"contenu_modifie": {"destinataires": ["pirate@x.gn"], "texte": "x"}},
    )
    assert r.status_code == 422

    # 4. Le responsable corrige le texte et approuve : c'est le texte final qui part, une fois.
    avant = len(ENVOIS_DE_TEST)
    texte_final = "Bonjour Madame, merci pour votre visite."
    r = api.post(
        f"/approbations/{action['id']}/approuver",
        headers=h(resp),
        json={
            "commentaire": "Formule corrigée",
            "contenu_modifie": {"destinataires": [email], "texte": texte_final},
        },
    )
    assert r.status_code == 200, r.text
    assert r.json()["status"] == "executee"
    assert ENVOIS_DE_TEST[avant:] == [{"destinataires": [email], "texte": texte_final}]
    assert (
        api.post(f"/approbations/{action['id']}/approuver", headers=h(resp), json={}).status_code
        == 409
    )

    # 5. Le journal contient la décision et la chaîne est intacte.
    lignes = api.get(
        "/journal", headers=h(admin), params={"table": "agent_actions", "element": action["id"]}
    ).json()
    assert any("decided_by" in ligne["details"] for ligne in lignes)
    verification = api.get("/journal/verifier", headers=h(admin)).json()
    assert verification["valide"] is True
    assert api.get("/journal", headers=h(com1)).json() == []


def test_classements_et_garde_fous(api, equipe):  # noqa: F811
    com1 = equipe["com1"]["jeton"]

    # Destinataire inconnu du CRM → grand, avec la raison.
    r = api.post("/trix/actions", headers={**h(com1), **_cle()}, json=_envoi("inconnu@x.gn"))
    assert r.json()["level"] == "grand"
    assert any("absent du CRM" in raison for raison in r.json()["level_reasons"])

    # Contact qui a refusé → interdit, jamais envoyé.
    refus = _contact(api, com1, consent="non")
    r = api.post("/trix/actions", headers={**h(com1), **_cle()}, json=_envoi(refus))
    assert r.json()["level"] == "interdit" and r.json()["status"] == "bloquee"

    # Outil hors liste blanche et suppression définitive → refusés.
    r = api.post(
        "/trix/actions",
        headers={**h(com1), **_cle()},
        json={**_envoi("a@b.gn"), "outil": "GMAIL_HACK"},
    )
    assert r.status_code == 403
    r = api.post(
        "/trix/actions",
        headers={**h(com1), **_cle()},
        json={
            "outil": "GMAIL_DELETE_MESSAGE",
            "espace": "prospection",
            "resume": "Supprimer",
            "contenu": {"message_id": "1"},
        },
    )
    assert r.json()["status"] == "bloquee"

    # Espace sans droit : un commercial n'agit pas dans la facturation.
    r = api.post(
        "/trix/actions",
        headers={**h(com1), **_cle()},
        json={**_envoi("a@b.gn"), "espace": "facturation"},
    )
    assert r.status_code == 403

    # Même demande reçue deux fois : une seule action.
    cle = _cle()
    premiere = api.post("/trix/actions", headers={**h(com1), **cle}, json=_envoi("inconnu@x.gn"))
    seconde = api.post("/trix/actions", headers={**h(com1), **cle}, json=_envoi("inconnu@x.gn"))
    assert premiere.json()["id"] == seconde.json()["id"]

    # Champs inventés refusés (le client ne peut pas se déclarer « modèle approuvé »).
    r = api.post(
        "/trix/actions",
        headers={**h(com1), **_cle()},
        json={**_envoi("a@b.gn"), "modele_approuve": True},
    )
    assert r.status_code == 422


def test_moyen_delai_annulation_et_petit(api, equipe, sb):  # noqa: F811
    com1 = equipe["com1"]
    email = _contact(api, com1["jeton"])
    m = MembreConnecte(id=com1["id"], email=com1["email"], jeton=com1["jeton"])

    # Conditions vérifiées par le serveur (modèle approuvé) → moyen, part après 5 min.
    action, classement = proposer_action(
        sb,
        m,
        outil="trix.test_envoi",
        espace="prospection",
        resume="Relance",
        payload={"destinataires": [email], "texte": "Bonjour, avez-vous des questions ?"},
        idempotency_key=uuid.uuid4().hex,
        modele_approuve=True,
    )
    assert classement.niveau == "moyen" and action["status"] == "programmee"
    traiter_file(sb)
    assert api.get(
        "/trix/actions", headers=h(com1["jeton"]), params={"statut": "programmee"}
    ).json()  # pas encore partie

    r = api.post(f"/trix/actions/{action['id']}/annuler", headers=h(com1["jeton"]))
    assert r.status_code == 200 and r.json()["status"] == "annulee"

    # Petit : exécuté tout de suite (outil Gmail pas encore branché → échec propre).
    action, _ = proposer_action(
        sb,
        m,
        outil="GMAIL_FETCH_EMAILS",
        espace="prospection",
        resume="Lire les mails",
        payload={"max_results": 5},
        idempotency_key=uuid.uuid4().hex,
    )
    assert action["level"] == "petit" and action["status"] == "echec"
    assert action["error"] == "Outil pas encore branché."


def test_bouton_pause(api, equipe):  # noqa: F811
    admin, resp, com1 = (equipe[k]["jeton"] for k in ("admin", "resp", "com1"))
    assert api.post("/admin/trix/pause", headers=h(resp), json={"pause": True}).status_code == 403
    try:
        r = api.post("/admin/trix/pause", headers=h(admin), json={"pause": True})
        assert r.status_code == 200 and r.json()["paused"] is True
        r = api.post("/trix/actions", headers={**h(com1), **_cle()}, json=_envoi("a@b.gn"))
        assert r.status_code == 409 and "pause" in r.json()["detail"]
    finally:
        r = api.post("/admin/trix/pause", headers=h(admin), json={"pause": False})
    assert r.json()["paused"] is False


def test_reglages(api, equipe):  # noqa: F811
    admin, resp = equipe["admin"]["jeton"], equipe["resp"]["jeton"]
    assert (
        api.patch(
            "/admin/trix/reglages", headers=h(resp), json={"plafond_moyen_membre_heure": 99}
        ).status_code
        == 403
    )
    r = api.patch("/admin/trix/reglages", headers=h(admin), json={"plafond_moyen_membre_heure": 25})
    assert r.status_code == 200 and r.json()["plafond_moyen_membre_heure"] == 25
    api.patch("/admin/trix/reglages", headers=h(admin), json={"plafond_moyen_membre_heure": 20})
    assert (
        api.patch(
            "/admin/trix/reglages", headers=h(admin), json={"delai_moyen_secondes": 5}
        ).status_code
        == 422
    )
