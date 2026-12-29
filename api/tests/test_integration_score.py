"""Intégration (Supabase local) : score des prospects (calcul expliqué, droits, réglages)."""

import uuid

from tests.supabase_local import (
    SI_SUPABASE_LOCAL,
    api,  # noqa: F401 — fixture
    h,
    membre,
    sb,  # noqa: F401 — fixture
    settings_local,  # noqa: F401 — fixture
)

pytestmark = SI_SUPABASE_LOCAL

_REGLAGES = {
    "poids_profil": 25,
    "poids_bant": 35,
    "poids_engagement": 25,
    "poids_fraicheur": 15,
    "seuil_chaud": 70,
    "seuil_tiede": 40,
    "fraicheur_jours": 60,
    "baisse_points": 10,
}


def test_score_des_prospects(api, sb):  # noqa: F811
    com = membre(sb, "commercial")
    autre = membre(sb, "commercial")["jeton"]
    tech = membre(sb, "technique")["jeton"]
    adm = membre(sb, "administrateur", double_verification=True)["jeton"]
    u = uuid.uuid4().hex[:6]

    r = api.post(
        "/prospection/import",
        headers=h(com["jeton"]),
        json={
            "fichier": "score.csv",
            "origine": "collage",
            "lignes": [{"full_name": f"Score {u}", "email": f"score{u}@exemple.gn"}],
            "simulation": False,
        },
    )
    assert r.status_code == 200, r.text

    r = api.get("/prospection/scores", headers=h(com["jeton"]), params={"q": u})
    assert r.status_code == 200, r.text
    corps = r.json()
    assert corps["total"] == 1
    p = corps["elements"][0]
    # E-mail (3,75) + BANT inconnu (10,5) + aucun échange (0) + créé aujourd'hui (15) = 29.
    assert (p["score"], p["temperature"], p["action"]) == (29, "froid", "qualifier")
    assert len(p["faits"]) == 9
    assert corps["reglages"]["peut_regler"] is False

    # Un autre commercial ne voit pas ce prospect.
    assert api.get("/prospection/scores", headers=h(autre), params={"q": u}).json()["total"] == 0
    # Sans accès à la prospection : refusé ; paramètre hors liste : refusé avant la base.
    assert api.get("/prospection/scores", headers=h(tech)).status_code == 403
    r = api.get("/prospection/scores", headers=h(com["jeton"]), params={"temperature": "x"})
    assert r.status_code == 422

    # Réglages : refusés au commercial, total ≠ 100 refusé, sinon enregistrés.
    r = api.put("/prospection/scores/reglages", headers=h(com["jeton"]), json=_REGLAGES)
    assert r.status_code == 403
    r = api.put(
        "/prospection/scores/reglages", headers=h(adm), json={**_REGLAGES, "poids_profil": 30}
    )
    assert r.status_code == 409 and "100" in r.json()["detail"]
    r = api.put(
        "/prospection/scores/reglages", headers=h(adm), json={**_REGLAGES, "seuil_tiede": 25}
    )
    assert r.status_code == 200, r.text
    r = api.get("/prospection/scores", headers=h(adm), params={"q": u})
    assert r.json()["elements"][0]["temperature"] == "tiede"
    assert (
        api.put("/prospection/scores/reglages", headers=h(adm), json=_REGLAGES).status_code == 200
    )
    assert api.get("/prospection/scores", headers=h(adm)).json()["reglages"]["peut_regler"] is True
