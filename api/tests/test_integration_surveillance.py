"""Intégration (Supabase local + faux Composio) : TRIX surveille seul (étape 10)."""

import uuid
from datetime import UTC, datetime, timedelta

from app.agent.surveillance import expediteur, surveiller
from tests.supabase_local import (
    SI_SUPABASE_LOCAL,
    api,  # noqa: F401 — fixture
    h,
    membre,
    sb,  # noqa: F401 — fixture
    settings_local,  # noqa: F401 — fixture
)
from tests.test_integration_trix import _contact, faux  # noqa: F401

pytestmark = SI_SUPABASE_LOCAL


def _plus_tard(heures: int) -> datetime:
    return datetime.now(UTC) + timedelta(hours=heures)


def _notifications(api, jeton):  # noqa: F811
    return api.get("/notifications", headers=h(jeton)).json()


def test_mail_d_un_contact_signale_a_son_responsable(api, sb, faux):  # noqa: F811
    com = membre(sb, "commercial")
    autre = membre(sb, "commercial")
    email = _contact(api, com["jeton"])
    ident = uuid.uuid4().hex
    faux.boite = {
        "messages": [
            {
                "messageId": ident,
                "sender": f"Client <{email}>",
                "subject": "Demande\nde devis",
                "messageText": "Contenu jamais transmis",
            },
            {"messageId": uuid.uuid4().hex, "sender": "inconnu@pub.example", "subject": "Promo"},
        ]
    }
    bilan = surveiller(sb, _plus_tard(1))
    assert bilan["mails"] >= 1, bilan

    notes = [n for n in _notifications(api, com["jeton"]) if n["title"].startswith("Nouveau mail")]
    assert len(notes) == 1
    assert notes[0]["title"] == "Nouveau mail de Client Test"
    assert notes[0]["body"] == "Objet : Demande de devis"  # une ligne, sans le contenu
    assert "Contenu" not in notes[0]["body"]
    # Lecture seule, sur la boîte connectée elle-même.
    outil, arguments, _ = faux.appels[-1]
    assert outil == "GMAIL_FETCH_EMAILS" and arguments["user_id"] == "me"
    # Un collègue n'est pas prévenu ; un expéditeur inconnu n'est signalé à personne.
    assert not [n for n in _notifications(api, autre["jeton"]) if "Nouveau mail" in n["title"]]

    # Passage suivant : le même mail n'est pas signalé deux fois.
    surveiller(sb, _plus_tard(2))
    notes = [n for n in _notifications(api, com["jeton"]) if n["title"].startswith("Nouveau mail")]
    assert len(notes) == 1


def test_pause_arrete_la_surveillance(api, sb, faux):  # noqa: F811
    admin = membre(sb, "administrateur", double_verification=True)
    nb = len(faux.appels)
    api.post("/admin/trix/pause", headers=h(admin["jeton"]), json={"pause": True})
    try:
        assert surveiller(sb, _plus_tard(3)) == {"pause": True}
    finally:
        api.post("/admin/trix/pause", headers=h(admin["jeton"]), json={"pause": False})
    assert len(faux.appels) == nb


def test_surveillance_des_mails_desactivable(api, sb, faux):  # noqa: F811
    admin = membre(sb, "administrateur", double_verification=True)
    r = api.patch(
        "/admin/trix/reglages", headers=h(admin["jeton"]), json={"surveillance_mails": False}
    )
    assert r.status_code == 200 and r.json()["surveillance_mails"] is False
    try:
        assert surveiller(sb, _plus_tard(4))["mails"] is None
    finally:
        api.patch(
            "/admin/trix/reglages", headers=h(admin["jeton"]), json={"surveillance_mails": True}
        )


def test_resume_une_fois_par_jour_et_pas_avant_l_heure(sb, faux):  # noqa: F811
    tot = datetime.now(UTC).replace(hour=0, minute=0)
    assert surveiller(sb, tot)["resume"] is None or tot.hour >= 8
    tard = datetime.now(UTC).replace(hour=23, minute=0)
    surveiller(sb, tard)
    assert surveiller(sb, tard)["resume"] is None  # déjà fait aujourd'hui


def test_reglages_proteges(api, sb):  # noqa: F811
    com = membre(sb, "commercial")
    r = api.patch("/admin/trix/reglages", headers=h(com["jeton"]), json={"relance_jours": 1})
    assert r.status_code == 403


def test_expediteur():
    assert expediteur({"sender": "Awa Diallo <Awa@Client.gn>"}) == "awa@client.gn"
    assert expediteur({"payload": {"headers": [{"name": "From", "value": "b@x.gn"}]}}) == "b@x.gn"
    assert expediteur({"sender": "pas d'adresse"}) is None
