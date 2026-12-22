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
    produits = {p["id"] for p in api.get("/crm/produits", headers=h(com1)).json()}
    assert {"ordivex", "smartschool", "boutikflow", "nma_restaurant", "nobilis_x"} <= produits
    etapes = {e["id"]: e for e in api.get("/crm/etapes", headers=h(com1)).json()}
    assert etapes["demo"]["default_probability"] == 40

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


def _lettres() -> str:
    """Nom aléatoire fait uniquement de lettres (les identifiants sont dérivés du nom)."""
    return "".join(chr(ord("a") + int(c, 16) % 26) for c in uuid.uuid4().hex[:10])


def test_gestion_produits_et_etapes(api, equipe):  # noqa: F811
    com1, resp = equipe["com1"]["jeton"], equipe["resp"]["jeton"]
    nom = f"Produit {_lettres()}"

    # Le commercial n'a pas le droit ; le responsable commercial, si.
    assert api.post("/crm/produits", headers=h(com1), json={"name": nom}).status_code == 403
    r = api.post("/crm/produits", headers=h(resp), json={"name": nom, "position": 6})
    assert r.status_code == 201, r.text
    ident = r.json()["id"]
    assert ident == nom.lower().replace(" ", "_")
    assert api.post("/crm/produits", headers=h(resp), json={"name": nom}).status_code == 409

    r = api.patch(f"/crm/produits/{ident}", headers=h(resp), json={"name": nom + " Plus"})
    assert r.status_code == 200 and r.json()["name"] == nom + " Plus"

    # Supprimer (archiver) : il n'est plus proposé ; restaurer : il revient.
    assert api.post(f"/crm/produits/{ident}/archiver", headers=h(resp)).status_code == 200
    assert ident not in {p["id"] for p in api.get("/crm/produits", headers=h(com1)).json()}
    r = api.post(
        "/crm/opportunites",
        headers=h(com1),
        json={"title": "X", "product_id": ident, "company_id": _entreprise(api, com1)},
    )
    assert r.status_code == 409  # produit supprimé : impossible de vendre
    assert api.post(f"/crm/produits/{ident}/restaurer", headers=h(resp)).status_code == 200

    # Étapes : ajout, modification ; la seule étape gagnée ne peut pas être supprimée.
    etape = f"Etape {_lettres()}"
    r = api.post(
        "/crm/etapes",
        headers=h(resp),
        json={"name": etape, "position": 5, "default_probability": 75},
    )
    assert r.status_code == 201, r.text
    r = api.patch(
        f"/crm/etapes/{r.json()['id']}", headers=h(resp), json={"default_probability": 80}
    )
    assert r.status_code == 200 and r.json()["default_probability"] == 80
    r = api.post("/crm/etapes/gagne/archiver", headers=h(resp))
    # Refusé : soit elle contient des opportunités gagnées, soit c'est la seule étape gagnée.
    assert r.status_code == 409


def test_catalogue_fiches_formules_et_echeanciers(api, equipe):  # noqa: F811
    com1, resp = equipe["com1"]["jeton"], equipe["resp"]["jeton"]
    ident = api.post(
        "/crm/produits", headers=h(resp), json={"name": f"Produit {_lettres()}", "position": 7}
    ).json()["id"]

    # Fiche : seul le responsable la modifie ; listes et objections validées.
    fiche = {
        "resume": "Logiciel de test.",
        "avantages": ["Rapide", "Hors ligne"],
        "objections": [{"objection": "Trop cher ?", "reponse": "Paiement échelonné."}],
        "hors_ligne": "total",
        "a_venir": ["Boutique en ligne"],
    }
    url = f"/crm/produits/{ident}/fiche"
    assert api.patch(url, headers=h(com1), json=fiche).status_code == 404
    r = api.patch(url, headers=h(resp), json=fiche)
    assert r.status_code == 200, r.text
    assert r.json()["objections"][0]["reponse"] == "Paiement échelonné."
    mauvaise = {"objections": [{"objection": "x", "reponse": "y", "intrus": "z"}]}
    assert api.patch(url, headers=h(resp), json=mauvaise).status_code == 422

    # Formule : prix et échéancier calculé par le serveur.
    formule = {
        "name": "Licence",
        "prix_gnf": 7_000_000,
        "periodicite": "unique",
        "acompte_type": "pourcentage",
        "acompte_valeur": 45,
        "acompte_moment": "après l'installation",
        "solde_mois": 4,
    }
    url = f"/crm/produits/{ident}/formules"
    assert api.post(url, headers=h(com1), json=formule).status_code in (403, 404)
    r = api.post(url, headers=h(resp), json=formule)
    assert r.status_code == 201, r.text
    f = r.json()
    assert [e["montant_gnf"] for e in f["echeancier"]] == [3_150_000] + [962_500] * 4
    assert api.post(url, headers=h(resp), json=formule).status_code == 409  # doublon

    # Incohérences refusées, par l'API comme par la base.
    for mauvais in (
        {"acompte_type": "pourcentage", "acompte_valeur": 120},
        {"acompte_type": "montant", "acompte_valeur": 9_000_000},
        {"acompte_type": "aucun", "acompte_valeur": 0, "solde_mois": 3},
    ):
        r = api.patch(f"/crm/formules/{f['id']}", headers=h(resp), json=mauvais)
        assert r.status_code == 422, mauvais

    # Le commercial ne change pas un prix ; le responsable, si (journalisé par la base).
    r = api.patch(f"/crm/formules/{f['id']}", headers=h(com1), json={"prix_gnf": 1})
    assert r.status_code == 404
    r = api.patch(f"/crm/formules/{f['id']}", headers=h(resp), json={"prix_gnf": 8_000_000})
    assert r.status_code == 200 and r.json()["echeancier"][0]["montant_gnf"] == 3_600_000

    # Tout membre lit le catalogue ; une formule archivée disparaît, puis revient.
    produit = next(p for p in api.get("/crm/catalogue", headers=h(com1)).json() if p["id"] == ident)
    assert produit["formules"][0]["prix_gnf"] == 8_000_000
    assert api.post(f"/crm/formules/{f['id']}/archiver", headers=h(resp)).status_code == 200
    produit = next(p for p in api.get("/crm/catalogue", headers=h(com1)).json() if p["id"] == ident)
    assert produit["formules"] == []
    assert api.post(f"/crm/formules/{f['id']}/restaurer", headers=h(resp)).status_code == 200


def _entreprise(api, jeton: str) -> str:  # noqa: F811
    r = api.post(
        "/crm/entreprises",
        headers=h(jeton),
        json={"name": f"Societe {_lettres()}", "city": "Mamou"},
    )
    return r.json()["id"]


def test_historique_des_activites(api, equipe):  # noqa: F811
    com1, com2, tech = (equipe[k]["jeton"] for k in ("com1", "com2", "tech"))
    nom = f"Histo {_unique()}"
    entreprise = api.post("/crm/entreprises", headers=h(com1), json={"name": nom}).json()
    r = api.post(
        "/crm/activites",
        headers=h(com1),
        json={"type": "appel", "subject": f"Appel {nom}", "company_id": entreprise["id"]},
    )
    assert r.status_code == 201, r.text
    r = api.get("/crm/historique", headers=h(com1), params={"q": nom})
    assert r.status_code == 200, r.text
    corps = r.json()
    assert corps["total"] == 1 and corps["elements"][0]["entreprise"] == nom
    assert corps["stats"]["par_type"] == {"appel": 1}
    assert api.get("/crm/historique", headers=h(com2), params={"q": nom}).json()["total"] == 0
    assert api.get("/crm/historique", headers=h(tech)).status_code == 403
    assert api.get("/crm/historique", headers=h(com1), params={"type": "fax"}).status_code == 422
    assert api.get("/crm/historique").status_code == 401


def test_previsions(api, equipe):  # noqa: F811
    com1, com2, tech = (equipe[k]["jeton"] for k in ("com1", "com2", "tech"))
    nom = f"Prev {_unique()}"
    entreprise = api.post("/crm/entreprises", headers=h(com1), json={"name": nom}).json()
    produit = api.get("/crm/produits", headers=h(com1)).json()[0]["id"]
    r = api.post(
        "/crm/opportunites",
        headers=h(com1),
        json={
            "title": nom,
            "company_id": entreprise["id"],
            "product_id": produit,
            "amount_gnf": 1_000_000,
            "probability": 75,
        },
    )
    assert r.status_code == 201, r.text
    r = api.get("/crm/previsions", headers=h(com1), params={"mois": 3})
    assert r.status_code == 200, r.text
    corps = r.json()
    affaire = next(a for a in corps["affaires"] if a["titre"] == nom)
    assert affaire["pondere"] == 750_000 and affaire["categorie"] == "engage"
    assert affaire["tranche"] == "sans_date" and affaire["a_fiabiliser"] is True
    autres = api.get("/crm/previsions", headers=h(com2)).json()["affaires"]
    assert all(a["titre"] != nom for a in autres)
    assert api.get("/crm/previsions", headers=h(tech)).status_code == 403
    assert api.get("/crm/previsions", headers=h(com1), params={"mois": 24}).status_code == 422
    assert api.get("/crm/previsions").status_code == 401
