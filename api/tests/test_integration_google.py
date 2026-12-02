"""Intégration (Supabase local + faux Composio + faux modèle) : outils Google (étape 9)."""

import pytest

from tests.faux_modele import FauxModele, appel, texte
from tests.supabase_local import (
    SI_SUPABASE_LOCAL,
    api,  # noqa: F401 — fixture
    h,
    membre,
    sb,  # noqa: F401 — fixture
    settings_local,  # noqa: F401 — fixture
)
from tests.test_integration_trix import _brancher, _contact, _conversation, _ecrire, faux  # noqa: F401

pytestmark = SI_SUPABASE_LOCAL


def _etat_connexion(sb, toolkit: str, statut: str) -> None:  # noqa: F811
    valeurs = {"status": statut, "composio_connected_account_id": "ca_agenda", "last_error": None}
    existante = sb.system.select(
        "integrations", {"select": "id", "toolkit": f"eq.{toolkit}", "kind": "eq.entreprise"}
    )
    if existante:
        sb.system.update("integrations", {"id": f"eq.{existante[0]['id']}"}, valeurs)
    else:
        sb.system.insert(
            "integrations",
            {
                "toolkit": toolkit,
                "kind": "entreprise",
                "composio_user_id": "trillionx-entreprise",
                **valeurs,
            },
        )


@pytest.fixture
def agenda(sb, faux):  # noqa: F811
    _etat_connexion(sb, "googlecalendar", "actif")
    yield faux
    _etat_connexion(sb, "googlecalendar", "actif")


def test_connecter_les_outils_google(api, sb, faux):  # noqa: F811
    admin = membre(sb, "administrateur", double_verification=True)
    for toolkit in ("googlecalendar", "googledrive", "googledocs", "googlesheets"):
        r = api.post(f"/admin/integrations/{toolkit}/connecter", headers=h(admin["jeton"]))
        assert r.status_code == 200, r.text
    assert (
        api.post("/admin/integrations/github/connecter", headers=h(admin["jeton"])).status_code
        == 422
    )


def test_evenement_interne_cree_tout_de_suite(api, sb, agenda):  # noqa: F811
    com = membre(sb, "commercial")
    ia = _brancher(
        api,
        FauxModele(
            [
                appel(
                    "GOOGLECALENDAR_CREATE_EVENT",
                    summary="Préparer la démo",
                    start_datetime="2026-12-03T10:00:00",
                    event_duration_hour=1,
                    resume="Bloquer un créneau de préparation",
                    calendar_id="autre@agenda.gn",  # champ non proposé : refusé
                ),
                appel(
                    "GOOGLECALENDAR_CREATE_EVENT",
                    summary="Préparer la démo",
                    start_datetime="2026-12-03T10:00:00",
                    event_duration_hour=1,
                    resume="Bloquer un créneau de préparation",
                ),
                texte("C'est noté dans l'agenda."),
            ]
        ),
    )
    conv = _conversation(api, com["jeton"])
    r = _ecrire(api, com["jeton"], conv, "Bloque-moi demain 10h pour préparer la démo").json()
    assert (
        "non autorisé : calendar_id" in [m for m in ia.vus[-1] if m["role"] == "tool"][0]["content"]
    )
    assert [(a["outil"], a["niveau"], a["statut"]) for a in r["actions"]] == [
        ("GOOGLECALENDAR_CREATE_EVENT", "petit", "executee")
    ]
    outil, arguments, compte = agenda.appels[-1]
    assert outil == "GOOGLECALENDAR_CREATE_EVENT" and compte == "ca_agenda"
    assert arguments["calendar_id"] == "primary" and arguments["timezone"] == "Africa/Conakry"
    assert "user_id" not in arguments


def test_evenement_avec_invite_attend_l_approbation(api, sb, agenda):  # noqa: F811
    com = membre(sb, "commercial")
    email = _contact(api, com["jeton"])
    _brancher(
        api,
        FauxModele(
            [
                appel(
                    "GOOGLECALENDAR_CREATE_EVENT",
                    summary="Démo TRILLIONX",
                    start_datetime="2026-12-04T15:00:00",
                    event_duration_hour=1,
                    attendees=[email],
                    resume="Démo avec le client",
                ),
                texte("L'invitation attend une approbation."),
            ]
        ),
    )
    nb = len(agenda.appels)
    conv = _conversation(api, com["jeton"])
    action = _ecrire(api, com["jeton"], conv, "Invite ce client à une démo").json()["actions"][0]
    assert action["niveau"] == "grand" and action["statut"] == "en_attente"
    assert len(agenda.appels) == nb  # aucune invitation envoyée
    ligne = sb.system.select("agent_actions", {"select": "recipients", "id": f"eq.{action['id']}"})
    assert ligne[0]["recipients"] == [email]


def test_agenda_non_connecte_rien_n_est_fait(api, sb, agenda):  # noqa: F811
    com = membre(sb, "commercial")
    _etat_connexion(sb, "googlecalendar", "a_reconnecter")
    _brancher(
        api,
        FauxModele(
            [
                appel(
                    "GOOGLECALENDAR_FIND_FREE_SLOTS",
                    time_min="2026-12-03T08:00:00",
                    time_max="2026-12-03T18:00:00",
                    resume="Chercher un créneau",
                ),
                texte("L'agenda doit être reconnecté."),
            ]
        ),
    )
    nb = len(agenda.appels)
    conv = _conversation(api, com["jeton"])
    action = _ecrire(api, com["jeton"], conv, "Quand suis-je libre demain ?").json()["actions"][0]
    assert action["statut"] == "echec" and len(agenda.appels) == nb
