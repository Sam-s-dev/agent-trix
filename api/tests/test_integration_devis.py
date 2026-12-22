"""Intégration (Supabase local) : devis préparé par un commercial depuis son opportunité,
remise plafonnée, approbation par la Finance, suivi client, opportunité gagnée."""

import uuid

from tests.supabase_local import (
    SI_SUPABASE_LOCAL,
    api,  # noqa: F401 — fixture
    h,
    membre,
    sb,  # noqa: F401 — fixture
    settings_local,  # noqa: F401 — fixture
)
from tests.test_integration_factures import _formule

pytestmark = SI_SUPABASE_LOCAL


def test_devis_du_commercial_au_client(api, sb):  # noqa: F811
    resp = membre(sb, "resp_commercial", double_verification=True)
    com = membre(sb, "commercial")
    autre = membre(sb, "commercial")
    fin = membre(sb, "finance", double_verification=True)
    offre = _formule(api, resp["jeton"])  # 7 000 000 GNF
    nom = f"Clinique Devis {uuid.uuid4().hex[:6]}"
    entreprise = api.post(
        "/crm/entreprises", headers=h(com["jeton"]), json={"name": nom, "city": "Kindia"}
    ).json()
    produit = api.get("/crm/catalogue", headers=h(com["jeton"])).json()
    produit_id = next(p["id"] for p in produit if any(f["id"] == offre for f in p["formules"]))
    affaire = api.post(
        "/crm/opportunites",
        headers=h(com["jeton"]),
        json={
            "title": "Logiciel clinique",
            "company_id": entreprise["id"],
            "product_id": produit_id,
        },
    ).json()

    # Remise au-delà du plafond : refusée par la base.
    corps = {"deal_id": affaire["id"], "offer_id": offre, "quantite": 1}
    r = api.post("/devis", headers=h(com["jeton"]), json={**corps, "remise_pct": 30})
    assert r.status_code == 409, r.text
    # Un prix fourni est refusé : seule la base calcule.
    r = api.post("/devis", headers=h(com["jeton"]), json={**corps, "net_a_payer": 1})
    assert r.status_code == 422

    r = api.post("/devis", headers=h(com["jeton"]), json={**corps, "remise_pct": 10})
    assert r.status_code == 201, r.text
    devis = r.json()
    assert devis["client_nom"] == nom and devis["client_ville_pays"] == "Kindia"
    assert devis["net_a_payer"] == 6_300_000 and devis["etat"] == "brouillon"

    # Un autre commercial ne voit rien ; la liste du commercial contient son devis.
    assert api.get("/devis", headers=h(autre["jeton"])).json()["devis"] == []
    liste = api.get("/devis", headers=h(com["jeton"])).json()
    assert [d["id"] for d in liste["devis"]] == [devis["id"]]
    assert liste["remise_max_pct"] == 10.0 and liste["devis"][0]["affaire"] == "Logiciel clinique"

    r = api.post(f"/factures/{devis['id']}/soumettre", headers=h(com["jeton"]))
    assert r.status_code == 200, r.text
    r = api.post(
        f"/factures/{devis['id']}/approuver",
        headers=h(fin["jeton"]),
        json={"empreinte": r.json()["content_hash"]},
    )
    assert r.status_code == 200, r.text
    assert "PF-" in r.json()["numero"]

    pdf = api.get(f"/factures/{devis['id']}/pdf", headers=h(com["jeton"]))
    assert pdf.status_code == 200 and pdf.content.startswith(b"%PDF")

    r = api.post(f"/devis/{devis['id']}/suivi", headers=h(com["jeton"]), json={"suivi": "envoye"})
    assert r.status_code == 200 and r.json()["etat"] == "envoye"
    r = api.post(f"/devis/{devis['id']}/suivi", headers=h(com["jeton"]), json={"suivi": "accepte"})
    assert r.status_code == 200 and r.json()["etat"] == "accepte"
    gagnee = api.get(f"/crm/opportunites?entreprise={entreprise['id']}", headers=h(com["jeton"]))
    assert gagnee.json()[0]["amount_gnf"] == 6_300_000
    assert api.get("/devis").status_code == 401
