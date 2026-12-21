"""Intégration (Supabase local) : objectifs et trajectoire, droits par rôle."""

from datetime import date, timedelta

from tests.supabase_local import (
    SI_SUPABASE_LOCAL,
    api,  # noqa: F401 — fixture
    h,
    membre,
    sb,  # noqa: F401 — fixture
    settings_local,  # noqa: F401 — fixture
)

pytestmark = SI_SUPABASE_LOCAL

AUJOURDHUI = date.today()


def _objectif(**autres):
    return {
        "titre": "Objectif de test",
        "indicateur": "ventes_gagnees",
        "cible": 15_000_000,
        "debut": AUJOURDHUI.replace(day=1).isoformat(),
        "fin": (AUJOURDHUI + timedelta(days=60)).isoformat(),
        **autres,
    }


def test_cycle_complet_par_le_responsable(api, sb):  # noqa: F811
    resp = membre(sb, "resp_commercial", double_verification=True)
    r = api.post("/objectifs", headers=h(resp["jeton"]), json=_objectif())
    assert r.status_code == 201, r.text
    ident = r.json()["id"]

    liste = api.get("/objectifs", headers=h(resp["jeton"])).json()
    obj = next(o for o in liste if o["id"] == ident)
    assert obj["cible"] == 15_000_000 and obj["statut"] in {
        "en_retard",
        "dans_les_temps",
        "en_avance",
        "atteint",
    }
    assert {"realise", "attendu_a_date", "projection", "besoin_par_mois", "serie"} <= set(obj)

    r = api.patch(f"/objectifs/{ident}", headers=h(resp["jeton"]), json={"cible": 20_000_000})
    assert r.status_code == 200 and r.json()["cible"] == 20_000_000

    assert api.post(f"/objectifs/{ident}/archiver", headers=h(resp["jeton"])).status_code == 200
    archives = api.get("/objectifs?archives=true", headers=h(resp["jeton"])).json()
    assert any(o["id"] == ident for o in archives)
    assert api.post(f"/objectifs/{ident}/restaurer", headers=h(resp["jeton"])).status_code == 200


def test_commercial_lit_sans_modifier(api, sb):  # noqa: F811
    resp = membre(sb, "resp_commercial", double_verification=True)
    com = membre(sb, "commercial")
    ident = api.post("/objectifs", headers=h(resp["jeton"]), json=_objectif()).json()["id"]

    assert api.post("/objectifs", headers=h(com["jeton"]), json=_objectif()).status_code == 403
    r = api.patch(f"/objectifs/{ident}", headers=h(com["jeton"]), json={"cible": 1})
    assert r.status_code == 403
    assert api.post(f"/objectifs/{ident}/archiver", headers=h(com["jeton"])).status_code == 403
    assert any(o["id"] == ident for o in api.get("/objectifs", headers=h(com["jeton"])).json())
    assert api.get("/objectifs").status_code == 401


def test_valeurs_incoherentes_refusees(api, sb):  # noqa: F811
    resp = membre(sb, "resp_commercial", double_verification=True)
    inversee = _objectif(fin=(AUJOURDHUI - timedelta(days=40)).isoformat())
    assert api.post("/objectifs", headers=h(resp["jeton"]), json=inversee).status_code == 422
    produit = _objectif(indicateur="encaissements", product_id="un_produit")
    assert api.post("/objectifs", headers=h(resp["jeton"]), json=produit).status_code == 422
    assert (
        api.post("/objectifs", headers=h(resp["jeton"]), json=_objectif(cible=0)).status_code == 422
    )
    extra = {**_objectif(), "created_by": resp["id"]}
    assert api.post("/objectifs", headers=h(resp["jeton"]), json=extra).status_code == 422
