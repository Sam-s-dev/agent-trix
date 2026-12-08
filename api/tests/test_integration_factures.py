"""Intégration (Supabase local, stockage compris) : factures proforma et définitives.

Lignes et prix calculés par la base depuis le catalogue, approbation à quatre yeux liée à
l'empreinte, numérotation, PDF verrouillé dans l'archive, paiements plafonnés au reste à payer.
"""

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


def _formule(api, resp):  # noqa: F811
    nom = "Produit " + "".join(chr(97 + b % 26) for b in uuid.uuid4().bytes[:8])
    produit = api.post("/crm/produits", headers=h(resp), json={"name": nom, "position": 9})
    assert produit.status_code == 201, produit.text
    r = api.post(
        f"/crm/produits/{produit.json()['id']}/formules",
        headers=h(resp),
        json={
            "name": "Licence",
            "prix_gnf": 7_000_000,
            "periodicite": "unique",
            "acompte_type": "pourcentage",
            "acompte_valeur": 45,
            "acompte_moment": "après l'installation",
            "solde_mois": 4,
        },
    )
    assert r.status_code == 201, r.text
    return r.json()["id"]


def test_factures_cycle_complet(api, sb):  # noqa: F811
    resp = membre(sb, "resp_commercial", double_verification=True)
    fin1 = membre(sb, "finance", double_verification=True)  # total sur Facturation
    fin2 = membre(sb, "finance", double_verification=True)
    lecteur = membre(sb, "resp_commercial", double_verification=True)  # lecture seule
    tech = membre(sb, "technique")  # aucun accès
    offre = _formule(api, resp["jeton"])
    client = {
        "client_nom": "Pharmacie Test",
        "client_responsable": "Docteur Test",
        "client_ville_pays": "Coyah, Guinée",
        "client_telephone": "+224 620 00 00 00",
    }

    # Proforma : la base calcule lignes et prix ; un prix fourni par le client est refusé.
    r = api.post(
        "/factures",
        headers=h(fin1["jeton"]),
        json={"nature": "proforma", "offer_id": offre, **client, "net_a_payer": 1},
    )
    assert r.status_code == 422
    r = api.post(
        "/factures",
        headers=h(fin1["jeton"]),
        json={"nature": "proforma", "offer_id": offre, **client},
    )
    assert r.status_code == 201, r.text
    pf = r.json()
    assert pf["statut"] == "brouillon" and pf["numero"] is None
    assert pf["net_a_payer"] == 7_000_000 and pf["lignes"][0]["pu_gnf"] == 7_000_000
    assert pf["montant_lettres"] == "Sept millions de francs guinéens."
    assert "3 150 000 GNF" in pf["conditions"] and "4 mois" in pf["conditions"]

    # Droits : lecture seule ne crée pas ; sans accès, rien n'est visible.
    r = api.post(
        "/factures",
        headers=h(lecteur["jeton"]),
        json={"nature": "proforma", "offer_id": offre, **client},
    )
    assert r.status_code == 403
    assert api.get(f"/factures/{pf['id']}", headers=h(tech["jeton"])).status_code == 404

    # Brouillon : PDF marqué « brouillon », sans cachet.
    r = api.get(f"/factures/{pf['id']}/pdf", headers=h(fin1["jeton"]))
    assert r.status_code == 200 and r.content.startswith(b"%PDF-")

    # Soumission → empreinte ; quatre yeux : l'auteur ne peut pas approuver.
    pf = api.post(f"/factures/{pf['id']}/soumettre", headers=h(fin1["jeton"])).json()
    assert pf["statut"] == "a_approuver" and pf["content_hash"]
    empreinte = pf["content_hash"]
    r = api.post(
        f"/factures/{pf['id']}/approuver", headers=h(fin1["jeton"]), json={"empreinte": empreinte}
    )
    assert r.status_code == 409

    # Un changement après soumission remet en brouillon : l'ancienne empreinte ne vaut plus.
    r = api.patch(
        f"/factures/{pf['id']}", headers=h(fin1["jeton"]), json={"client_adresse": "Coyah"}
    )
    assert r.json()["statut"] == "brouillon"
    api.post(f"/factures/{pf['id']}/soumettre", headers=h(fin1["jeton"]))
    r = api.post(
        f"/factures/{pf['id']}/approuver", headers=h(fin2["jeton"]), json={"empreinte": empreinte}
    )
    assert r.status_code == 409 and "changé" in r.json()["detail"]
    nouvelle = api.get(f"/factures/{pf['id']}", headers=h(fin2["jeton"])).json()
    assert nouvelle["je_peux_approuver"] is True
    r = api.post(
        f"/factures/{pf['id']}/approuver",
        headers=h(fin2["jeton"]),
        json={"empreinte": nouvelle["content_hash"]},
    )
    assert r.status_code == 200, r.text
    pf = r.json()
    assert pf["statut"] == "emise" and pf["numero"].startswith("TX-") and "-PF-" in pf["numero"]
    assert pf["document_id"]  # PDF rangé dans l'archive

    # Émise : plus aucune modification ; le PDF archivé est verrouillé.
    r = api.patch(f"/factures/{pf['id']}", headers=h(fin2["jeton"]), json={"client_nom": "Autre"})
    assert r.status_code == 409
    doc = api.get(f"/archives/{pf['document_id']}", headers=h(fin1["jeton"])).json()
    assert doc["verrouille"] and doc["type"] == "proforma" and doc["reference"] == pf["numero"]
    assert api.post(f"/archives/{doc['id']}/corbeille", headers=h(fin1["jeton"])).status_code == 409
    trouves = api.get("/archives", headers=h(fin1["jeton"]), params={"q": pf["numero"]}).json()
    assert doc["id"] in [d["id"] for d in trouves]

    # Pas de paiement sur une proforma ; transformation en facture définitive.
    r = api.post(
        f"/factures/{pf['id']}/paiements",
        headers=h(fin1["jeton"]),
        json={"montant_gnf": 1000, "mode": "especes"},
    )
    assert r.status_code == 409
    r = api.post(f"/factures/{pf['id']}/definitive", headers=h(fin1["jeton"]))
    assert r.status_code == 201, r.text
    fd = r.json()
    assert fd["nature"] == "definitive" and fd["proforma_id"] == pf["id"]
    assert fd["client_nom"] == "Pharmacie Test" and fd["reste_gnf"] == 7_000_000

    # Paiements : acompte de 45 %, jamais au-delà du reste ; annulation avec motif.
    url = f"/factures/{fd['id']}/paiements"
    fd = api.post(
        url,
        headers=h(fin1["jeton"]),
        json={"montant_gnf": 3_150_000, "mode": "especes", "date_paiement": "2026-11-02"},
    ).json()
    assert fd["paye_gnf"] == 3_150_000 and fd["reste_gnf"] == 3_850_000
    r = api.post(url, headers=h(fin1["jeton"]), json={"montant_gnf": 4_000_000, "mode": "cheque"})
    assert r.status_code == 409 and "reste à payer" in r.json()["detail"]
    fd = api.post(
        url, headers=h(fin1["jeton"]), json={"montant_gnf": 5000, "mode": "cheque"}
    ).json()
    erreur = next(p for p in fd["paiements"] if p["montant_gnf"] == 5000)
    r = api.post(
        f"/factures/paiements/{erreur['id']}/annuler",
        headers=h(fin2["jeton"]),
        json={"motif": "Saisie en double"},
    )
    assert r.status_code == 200 and r.json()["paye_gnf"] == 3_150_000

    # Définitive émise : numéro sans « PF », PDF avec cachet rangé et verrouillé.
    fd = api.post(f"/factures/{fd['id']}/soumettre", headers=h(fin1["jeton"])).json()
    fd = api.post(
        f"/factures/{fd['id']}/approuver",
        headers=h(fin2["jeton"]),
        json={"empreinte": fd["content_hash"]},
    ).json()
    assert fd["statut"] == "emise" and "-PF-" not in fd["numero"] and fd["document_id"]
    doc = api.get(f"/archives/{fd['document_id']}", headers=h(fin1["jeton"])).json()
    assert doc["type"] == "facture" and doc["montant_gnf"] == 7_000_000
    # Un paiement reste possible après émission (solde).
    r = api.post(
        url, headers=h(fin1["jeton"]), json={"montant_gnf": 962_500, "mode": "mobile_money"}
    )
    assert r.status_code == 201 and r.json()["reste_gnf"] == 2_887_500

    # Recherche par client.
    trouvees = api.get("/factures", headers=h(fin1["jeton"]), params={"q": "Pharmacie Test"}).json()
    assert {pf["id"], fd["id"]} <= {f["id"] for f in trouvees}
