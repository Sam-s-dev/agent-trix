"""Intégration (Supabase local + faux modèle) : Documents › Résumés.

TRIX résume un document de la bibliothèque (brouillon), un chiffre inventé est écarté, le
membre corrige puis valide, le bouton pause bloque tout, un document sans texte est refusé,
l'observateur ne peut que lire."""

import json
import uuid

from app.ia.modele import get_modele
from tests.faux_modele import FauxModele, texte
from tests.supabase_local import (
    SI_SUPABASE_LOCAL,
    api,  # noqa: F401 — fixture
    h,
    membre,
    sb,  # noqa: F401 — fixture
    settings_local,  # noqa: F401 — fixture
)
from tests.test_documents_texte import pdf

pytestmark = SI_SUPABASE_LOCAL


def _reponse(mot: str):
    return texte(
        json.dumps(
            {
                "resume": f"Contrat {mot} de 45 000 000 GNF signé le 15/01/2027.",
                "points_cles": ["Paiement en 3 fois"],
                "dates": [{"date": "15/01/2027", "objet": "signature"}],
                "montants": [
                    {"montant": "45 000 000 GNF", "objet": "total"},
                    {"montant": "99 000 000 GNF", "objet": "inventé"},
                ],
                "actions": ["Préparer la première facture"],
            }
        )
    )


def test_resumes(api, sb):  # noqa: F811
    com = membre(sb, "commercial")["jeton"]
    obs = membre(sb, "observateur")["jeton"]
    admin = membre(sb, "administrateur", double_verification=True)["jeton"]
    mot = "zebre" + uuid.uuid4().hex[:6]
    contenu = f"Contrat {mot} signe le 15/01/2027. Montant total : 45 000 000 GNF, en 3 fois."
    doc = api.post(
        "/archives",
        headers=h(com),
        data={"espace": "documents", "titre": f"Contrat {mot}", "type": "contrat"},
        files={"fichier": ("c.pdf", pdf(contenu), "application/pdf")},
    ).json()
    vide = api.post(
        "/archives",
        headers=h(com),
        data={"espace": "documents", "titre": f"Note {mot}", "type": "autre"},
    ).json()

    modele = FauxModele([_reponse(mot)])
    api.app.dependency_overrides[get_modele] = lambda: modele

    # Pas de texte lisible : refusé sans appeler le modèle.
    r = api.post("/resumes", headers=h(com), json={"document_id": vide["id"]})
    assert r.status_code == 409 and not modele.vus

    # L'observateur ne peut pas en créer.
    r = api.post("/resumes", headers=h(obs), json={"document_id": doc["id"]})
    assert r.status_code == 403, r.text

    r = api.post("/resumes", headers=h(com), json={"document_id": doc["id"]})
    assert r.status_code == 201, r.text
    res = r.json()
    assert res["statut"] == "brouillon" and res["origine"] == "trix"
    assert [m["montant"] for m in res["montants"]] == ["45 000 000 GNF"]
    assert any("99 000 000" in e["contenu"] for e in res["ecartes"])
    assert not res["suspect"] and not res["perime"]
    # Le document est transmis encadré, comme une donnée, sans outil.
    assert "<donnee" in modele.vus[0][1]["content"] and not modele.outils_proposes

    # Visible par l'observateur (lecture), sans droit de modifier.
    liste = api.get("/resumes", headers=h(obs), params={"q": mot}).json()
    assert [e["id"] for e in liste["elements"]] == [res["id"]]
    assert not liste["peut_creer"]
    r = api.post(f"/resumes/{res['id']}/valider", headers=h(obs))
    assert r.status_code == 403

    # Correction puis validation par le membre.
    r = api.patch(
        f"/resumes/{res['id']}",
        headers=h(com),
        json={"resume": f"Contrat {mot} corrigé.", "valider": True},
    )
    assert r.status_code == 200, r.text
    assert r.json()["statut"] == "valide" and r.json()["origine"] == "membre"
    compteurs = api.get("/resumes", headers=h(com), params={"filtre": "valides", "q": mot}).json()
    assert compteurs["total"] == 1

    # Archiver (jamais supprimer) puis désarchiver.
    assert api.post(f"/resumes/{res['id']}/archiver", headers=h(com)).status_code == 200
    arch = api.get("/resumes", headers=h(com), params={"filtre": "archives", "q": mot}).json()
    assert arch["total"] == 1
    assert api.post(f"/resumes/{res['id']}/desarchiver", headers=h(com)).status_code == 200

    # Bouton pause : aucun résumé.
    try:
        assert (
            api.post("/admin/trix/pause", headers=h(admin), json={"pause": True}).status_code == 200
        )
        r = api.post("/resumes", headers=h(com), json={"document_id": doc["id"]})
        assert r.status_code == 423
    finally:
        api.post("/admin/trix/pause", headers=h(admin), json={"pause": False})
