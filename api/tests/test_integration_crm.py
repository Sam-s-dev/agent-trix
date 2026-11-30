"""Intégration (Supabase local) : CRM de bout en bout, avec les vrais droits de chaque rôle."""

import uuid

import pytest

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
        "com1": membre(sb, "commercial"),
        "com2": membre(sb, "commercial"),
        "resp": membre(sb, "resp_commercial", double_verification=True),
        "tech": membre(sb, "technique"),
    }


def _unique() -> str:
    return uuid.uuid4().hex[:8]


def _tel() -> str:
    return "+224" + str(uuid.uuid4().int)[:9]


def test_parcours_crm(api, equipe):  # noqa: F811
    com1, com2, resp, tech = (equipe[k]["jeton"] for k in ("com1", "com2", "resp", "tech"))

    # Référentiels
    assert [p["id"] for p in api.get("/crm/produits", headers=h(com1)).json()] == [
        "ordivex",
        "smartschool",
        "boutikflow",
        "nma_restaurant",
        "nobilis_x",
    ]
    assert api.get("/crm/etapes", headers=h(com1)).json()[2]["default_probability"] == 40

    # Le commercial 1 crée entreprise, contact (avec consentement), opportunité, activité.
    nom = f"Pharmacie {_unique()}"
    r = api.post("/crm/entreprises", headers=h(com1), json={"name": nom, "city": "Conakry"})
    assert r.status_code == 201, r.text
    entreprise = r.json()
    assert entreprise["owner_id"] == equipe["com1"]["id"]

    r = api.post(
        "/crm/contacts",
        headers=h(com1),
        json={
            "full_name": "Mamadou Diallo",
            "company_id": entreprise["id"],
            "phone": _tel()[:4] + " " + _tel()[4:],  # espaces retirés par l'API
            "email": f"Mamadou.{_unique()}@Exemple.GN",
            "consent": "oui",
            "consent_source": "Formulaire salon",
        },
    )
    assert r.status_code == 201, r.text
    contact = r.json()
    assert contact["consent_at"] is not None and " " not in contact["phone"]
    assert contact["email"] == contact["email"].lower()

    r = api.post(
        "/crm/opportunites",
        headers=h(com1),
        json={
            "title": "Logiciel de gestion",
            "contact_id": contact["id"],
            "company_id": entreprise["id"],
            "product_id": "ordivex",
            "amount_gnf": 8_000_000,
        },
    )
    assert r.status_code == 201, r.text
    opportunite = r.json()
    assert opportunite["stage_id"] == "prospect"

    r = api.post(
        "/crm/activites",
        headers=h(com1),
        json={"type": "appel", "subject": "Premier appel", "deal_id": opportunite["id"]},
    )
    assert r.status_code == 201 and r.json()["actor"] == "membre"

    # Passage en Démo puis Gagné : date de clôture posée par la base.
    r = api.patch(
        f"/crm/opportunites/{opportunite['id']}", headers=h(com1), json={"stage_id": "gagne"}
    )
    assert r.status_code == 200 and r.json()["closed_at"] is not None

    # Le commercial 2 voit l'entreprise (anti-doublon) mais pas le contact ni l'opportunité.
    assert any(
        e["id"] == entreprise["id"]
        for e in api.get("/crm/entreprises", headers=h(com2), params={"q": nom}).json()
    )
    r = api.post("/crm/entreprises", headers=h(com2), json={"name": nom, "city": "conakry"})
    assert r.status_code == 409  # même entreprise, même ville
    assert (
        api.get("/crm/contacts", headers=h(com2), params={"entreprise": entreprise["id"]}).json()
        == []
    )
    r = api.patch(f"/crm/contacts/{contact['id']}", headers=h(com2), json={"notes": "intrus"})
    assert r.status_code == 404
    r = api.post(
        "/crm/contacts", headers=h(com2), json={"full_name": "Doublon", "email": contact["email"]}
    )
    assert r.status_code == 409

    # Le commercial 1 ne peut pas donner son contact à un collègue ; le responsable, si.
    r = api.patch(
        f"/crm/contacts/{contact['id']}", headers=h(com1), json={"owner_id": equipe["com2"]["id"]}
    )
    assert r.status_code == 403
    r = api.patch(
        f"/crm/contacts/{contact['id']}", headers=h(resp), json={"owner_id": equipe["com2"]["id"]}
    )
    assert r.status_code == 200 and r.json()["owner_id"] == equipe["com2"]["id"]

    # Archivage (pas de suppression) : le contact disparaît des listes, pas de l'historique.
    r = api.post(f"/crm/contacts/{contact['id']}/archiver", headers=h(resp))
    assert r.status_code == 200 and r.json()["archived_at"] is not None
    actifs = api.get("/crm/contacts", headers=h(resp), params={"entreprise": entreprise["id"]})
    assert actifs.json() == []
    archives = api.get(
        "/crm/contacts", headers=h(resp), params={"entreprise": entreprise["id"], "archives": True}
    )
    assert [c["id"] for c in archives.json()] == [contact["id"]]

    # Pipeline : le responsable voit l'opportunité gagnée ; la technique n'a pas accès au CRM.
    pipeline = api.get("/crm/pipeline", headers=h(resp), params={"produit": "ordivex"}).json()
    assert pipeline["total_gnf"] >= 8_000_000
    assert api.get("/crm/entreprises", headers=h(tech)).json() == []
    r = api.post("/crm/entreprises", headers=h(tech), json={"name": f"Tech {_unique()}"})
    assert r.status_code == 403


def test_validations_crm(api, equipe):  # noqa: F811
    com1 = equipe["com1"]["jeton"]
    cas = [
        ("/crm/contacts", {"full_name": "X", "consent": "oui"}),  # consentement sans source
        ("/crm/contacts", {"full_name": "X", "phone": "123"}),  # numéro invalide
        ("/crm/contacts", {"full_name": "X", "email": "pas-un-email"}),
        ("/crm/opportunites", {"title": "X", "product_id": "ordivex"}),  # non rattachée
        (
            "/crm/opportunites",
            {
                "title": "X",
                "product_id": "ordivex",
                "amount_gnf": -5,
                "company_id": str(uuid.uuid4()),
            },
        ),
        ("/crm/entreprises", {"name": "X", "champ_inconnu": 1}),
    ]
    for route, corps in cas:
        assert api.post(route, headers=h(com1), json=corps).status_code == 422, corps
    assert api.get("/crm/contacts", headers=h(com1), params={"q": "a%' or 1=1"}).status_code == 422
