"""Intégration (Supabase local, stockage compris) : archive numérique.

Droits par rôle (lecture / limité / total), recherche, favoris, épingles, corbeille sans
suppression définitive, fichiers privés vérifiés, historique des versions, verrou.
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

PDF = b"%PDF-1.4\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF"


def _deposer(api, jeton, espace="ventes_crm", **champs):  # noqa: F811
    donnees = {"espace": espace, "titre": "Contrat test", "type": "contrat", **champs}
    return api.post(
        "/archives",
        headers=h(jeton),
        data=donnees,
        files={"fichier": ("contrat.pdf", PDF, "application/pdf")},
    )


def test_archive_droits_recherche_corbeille(api, sb):  # noqa: F811
    com = membre(sb, "commercial")  # limité sur Ventes et CRM
    com2 = membre(sb, "commercial")
    resp = membre(sb, "resp_commercial", double_verification=True)  # total
    tech = membre(sb, "technique")  # aucun accès à Ventes et CRM
    mot = "zebre" + uuid.uuid4().hex[:6]

    # Dépôt par un commercial, avec fichier PDF vérifié.
    r = _deposer(
        api, com["jeton"], titre=f"Contrat {mot}", reference="TX-2026-ORD-0099", tags="vip,ordivex"
    )
    assert r.status_code == 201, r.text
    doc = r.json()
    assert doc["fichier_hash"] and doc["version"] == 1 and doc["tags"] == ["vip", "ordivex"]

    # Un fichier qui ment sur son type est refusé.
    r = api.post(
        "/archives",
        headers=h(com["jeton"]),
        data={"espace": "ventes_crm", "titre": "Faux", "type": "autre"},
        files={"fichier": ("faux.pdf", b"MZ\x90\x00executable", "application/pdf")},
    )
    assert r.status_code == 415

    # Recherche plein texte et par référence ; invisible pour un rôle sans accès.
    trouves = api.get("/archives", headers=h(resp["jeton"]), params={"q": mot}).json()
    assert [d["id"] for d in trouves] == [doc["id"]]
    par_ref = api.get(
        "/archives",
        headers=h(resp["jeton"]),
        params={"q": "TX-2026-ORD-0099", "espace": "ventes_crm"},
    ).json()
    assert doc["id"] in [d["id"] for d in par_ref]
    assert api.get("/archives", headers=h(tech["jeton"]), params={"q": mot}).json() == []
    assert api.get(f"/archives/{doc['id']}", headers=h(tech["jeton"])).status_code == 404

    # Téléchargement : lien signé pour qui voit le document, rien pour les autres.
    r = api.get(f"/archives/{doc['id']}/telecharger", headers=h(com2["jeton"]))
    assert r.status_code == 200 and "/storage/v1/object/sign/archives/" in r.json()["url"]
    assert (
        api.get(f"/archives/{doc['id']}/telecharger", headers=h(tech["jeton"])).status_code == 404
    )

    # Limité : modifie SES documents, pas ceux des autres ; n'épingle pas, ne jette pas.
    r = api.patch(f"/archives/{doc['id']}", headers=h(com2["jeton"]), json={"titre": "Piraté"})
    assert r.status_code == 403
    r = api.patch(f"/archives/{doc['id']}", headers=h(com["jeton"]), json={"description": "Signé"})
    assert r.status_code == 200 and r.json()["version"] == 2
    assert api.post(f"/archives/{doc['id']}/epingler", headers=h(com["jeton"])).status_code == 403
    assert api.post(f"/archives/{doc['id']}/corbeille", headers=h(com["jeton"])).status_code == 403

    # Favori personnel (lecture suffit) ; épingle pour l'équipe (total).
    r = api.post(f"/archives/{doc['id']}/favori", headers=h(com2["jeton"]))
    assert r.status_code == 200 and r.json()["favori"] is True
    favoris = api.get("/archives", headers=h(com2["jeton"]), params={"vue": "favoris"}).json()
    assert [d["id"] for d in favoris] == [doc["id"]]
    assert api.get(f"/archives/{doc['id']}", headers=h(com["jeton"])).json()["favori"] is False
    r = api.post(f"/archives/{doc['id']}/epingler", headers=h(resp["jeton"]))
    assert r.status_code == 200 and r.json()["epingle"] is True

    # Nouvelle version du fichier : l'ancienne reste dans l'historique.
    r = api.post(
        f"/archives/{doc['id']}/fichier",
        headers=h(com["jeton"]),
        files={"fichier": ("v2.pdf", PDF + b"\n% v2", "application/pdf")},
    )
    assert r.status_code == 200 and r.json()["fichier_hash"] != doc["fichier_hash"]
    versions = api.get(f"/archives/{doc['id']}/versions", headers=h(com["jeton"])).json()
    assert [v["version"] for v in versions] == [2, 1]

    # Corbeille (total) : disparaît pour les autres, restaurable, jamais supprimé.
    assert api.post(f"/archives/{doc['id']}/corbeille", headers=h(resp["jeton"])).status_code == 200
    assert api.get(f"/archives/{doc['id']}", headers=h(com["jeton"])).status_code == 404
    corbeille = api.get("/archives", headers=h(resp["jeton"]), params={"vue": "corbeille"}).json()
    assert doc["id"] in [d["id"] for d in corbeille]
    assert api.post(f"/archives/{doc['id']}/restaurer", headers=h(resp["jeton"])).status_code == 200
    assert api.get(f"/archives/{doc['id']}", headers=h(com["jeton"])).status_code == 200


def test_document_verrouille(api, sb):  # noqa: F811
    resp = membre(sb, "resp_commercial", double_verification=True)
    doc = _deposer(api, resp["jeton"], titre="Facture définitive", type="facture").json()
    # Le verrou n'est posé que par le serveur (facture définitive émise).
    sb.system.update("documents", {"id": f"eq.{doc['id']}"}, {"verrouille": True})
    r = api.patch(f"/archives/{doc['id']}", headers=h(resp["jeton"]), json={"montant_gnf": 1})
    assert r.status_code == 409
    assert api.post(f"/archives/{doc['id']}/corbeille", headers=h(resp["jeton"])).status_code == 409
    assert api.post(f"/archives/{doc['id']}/epingler", headers=h(resp["jeton"])).status_code == 200
