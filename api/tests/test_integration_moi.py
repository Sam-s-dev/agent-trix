"""Intégration (Supabase local) : profil, menu (barre latérale) et tableau de bord."""

import uuid

from app.agent.service import proposer_action
from app.core.auth import MembreConnecte
from tests.supabase_local import (
    SI_SUPABASE_LOCAL,
    api,  # noqa: F401 — fixture
    connexion,
    h,
    membre,
    sb,  # noqa: F401 — fixture
    settings_local,  # noqa: F401 — fixture
)

pytestmark = SI_SUPABASE_LOCAL


def _ids(menu: list[dict]) -> list[str]:
    return [e["id"] for e in menu]


def test_profil(api, sb):  # noqa: F811
    com = membre(sb, "commercial")
    r = api.get("/moi", headers=h(com["jeton"]))
    assert r.status_code == 200, r.text
    assert r.json()["email"] == com["email"] and r.json()["role"]["id"] == "commercial"
    assert api.get("/moi").status_code == 401


def test_menu_selon_le_role(api, sb):  # noqa: F811
    admin = membre(sb, "administrateur", double_verification=True)
    com = membre(sb, "commercial")
    menu_admin = api.get("/moi/navigation", headers=h(admin["jeton"])).json()
    menu_com = api.get("/moi/navigation", headers=h(com["jeton"])).json()

    espaces = sb.system.select(
        "spaces", {"select": "id", "archived_at": "is.null", "order": "position"}
    )
    assert _ids(menu_admin) == [e["id"] for e in espaces]  # tous, dans l'ordre des données
    assert all(e["sous_espaces"] for e in menu_admin)
    assert "administration" not in _ids(menu_com) and len(menu_com) < len(menu_admin)

    # Chaque sous-espace affiché au commercial lui est vraiment ouvert (vérifié par la base).
    db = sb.as_user(com["jeton"])
    for espace in menu_com:
        for sous in espace["sous_espaces"]:
            assert sous["acces"] != "aucun"
            assert db.rpc("mon_acces_sous_espace", {"p_sous_espace": sous["id"]}) == sous["acces"]


def test_administrateur_sans_double_verification_menu_vide(api, sb):  # noqa: F811
    admin = membre(sb, "administrateur", double_verification=True)
    jeton_simple = connexion(admin["email"]).json()["access_token"]
    assert api.get("/moi/navigation", headers=h(jeton_simple)).json() == []


def test_tableau_de_bord(api, sb):  # noqa: F811
    admin = membre(sb, "administrateur", double_verification=True)
    com = membre(sb, "commercial")
    proposer_action(
        sb,
        MembreConnecte(id=com["id"], email=com["email"], jeton=com["jeton"]),
        outil="trix.test_envoi",
        espace="prospection",
        resume="Envoi à un inconnu",
        payload={"destinataires": [f"inconnu.{uuid.uuid4().hex[:6]}@exemple.gn"]},
        idempotency_key=uuid.uuid4().hex,
    )

    tb_com = api.get("/moi/tableau-de-bord", headers=h(com["jeton"])).json()
    assert tb_com["mes_actions_7_jours"].get("en_attente") == 1
    assert "administration" not in tb_com["badges"]

    r = api.get("/moi/tableau-de-bord", headers=h(admin["jeton"]))
    assert r.status_code == 200, r.text
    tb_admin = r.json()
    assert tb_admin["approbations_a_decider"] >= 1
    assert tb_admin["badges"]["approbations"] == tb_admin["approbations_a_decider"]
    assert isinstance(tb_admin["pipeline"], list)

    # Notifications : « tout lire » remet le compteur à zéro, pour ce membre seulement.
    assert tb_admin["notifications_non_lues"] >= 1
    assert api.post("/notifications/tout-lire", headers=h(admin["jeton"])).json()["marquees"] >= 1
    apres = api.get("/moi/tableau-de-bord", headers=h(admin["jeton"])).json()
    assert apres["notifications_non_lues"] == 0 and "notifications_journal" not in apres["badges"]


def test_liste_des_roles(api, sb):  # noqa: F811
    com = membre(sb, "commercial")
    roles = api.get("/moi/roles", headers=h(com["jeton"])).json()
    assert {"administrateur", "commercial"} <= {r["id"] for r in roles}
    assert api.get("/moi/roles").status_code == 401


def test_analyses_ventes_et_activite(api, sb):  # noqa: F811
    com = membre(sb, "commercial")
    r = api.get("/moi/analyses-ventes", headers=h(com["jeton"]))
    assert r.status_code == 200, r.text
    analyses = r.json()
    assert {"kpis", "entonnoir", "gagne_par_mois", "previsions", "top", "a_relancer"} <= set(
        analyses
    )
    assert len(analyses["gagne_par_mois"]) == 12 and analyses["equipe"] is None
    activite = api.get("/moi/activite-trix", headers=h(com["jeton"])).json()
    assert len(activite) == 30 and {"executees", "en_attente", "refusees"} <= set(activite[0])


def test_synthese_facturation_selon_le_role(api, sb):  # noqa: F811
    fin = membre(sb, "finance", double_verification=True)
    com = membre(sb, "commercial")
    r = api.get("/moi/synthese-facturation", headers=h(fin["jeton"]))
    assert r.status_code == 200, r.text
    s = r.json()
    assert {"facture_mois", "encaisse_mois", "reste_a_encaisser", "a_approuver"} <= set(s)
    assert len(s["encaisse_par_mois"]) == 6
    # Sans accès à la facturation : rien (null), jamais d'erreur ni de chiffre.
    r = api.get("/moi/synthese-facturation", headers=h(com["jeton"]))
    assert r.status_code == 200 and r.json() is None
    assert api.get("/moi/synthese-facturation").status_code == 401


def test_alertes_selon_le_role(api, sb):  # noqa: F811
    com = membre(sb, "commercial")
    r = api.get("/moi/alertes", headers=h(com["jeton"]))
    assert r.status_code == 200, r.text
    for alerte in r.json():
        assert {"cle", "niveau", "titre", "espace"} <= set(alerte)
        assert alerte["espace"] != "facturation"  # un commercial n'a pas accès à la facturation
    assert api.get("/moi/alertes").status_code == 401


def test_comparaison_de_periodes(api, sb):  # noqa: F811
    com = membre(sb, "commercial")
    periodes = "a_debut=2026-03-01&a_fin=2026-03-31&b_debut=2026-02-01&b_fin=2026-02-28"
    r = api.get(f"/moi/comparaison?{periodes}", headers=h(com["jeton"]))
    assert r.status_code == 200, r.text
    corps = r.json()
    assert {"gagne_montant", "taux_transformation", "activites"} <= set(corps["ventes"]["a"])
    assert corps["facturation"] is None  # un commercial n'a pas accès à la facturation
    assert corps["courbe"]["points"][-1]["jour"] == 30
    inverse = "a_debut=2026-03-31&a_fin=2026-03-01&b_debut=2026-02-01&b_fin=2026-02-28"
    assert api.get(f"/moi/comparaison?{inverse}", headers=h(com["jeton"])).status_code == 400
    assert api.get(f"/moi/comparaison?{periodes}").status_code == 401


def test_projection(api, sb):  # noqa: F811
    com = membre(sb, "commercial")
    r = api.get("/moi/projection", headers=h(com["jeton"]))
    assert r.status_code == 200, r.text
    corps = r.json()
    assert [x["id"] for x in corps["horizons"]] == ["mois", "trimestre", "annee"]
    assert {"realise", "pipeline_pondere", "jours_restants"} <= set(corps["horizons"][0])
    assert "nouvelles_par_mois" in corps["historique"]
    assert corps["reste_a_encaisser"] is None  # un commercial n'a pas accès à la facturation
    assert api.get("/moi/projection").status_code == 401
