"""Intégration (Supabase local, stockage compris, faux modèle) : documents générés par TRIX.

TRIX rédige avec les données du CRM que le membre voit, un nombre inventé est signalé, le
membre corrige puis enregistre : un Word et un PDF verrouillés arrivent dans la bibliothèque.
Pause, droits (observateur, autre commercial) vérifiés."""

import json
import uuid

from app.documents_texte import texte_pdf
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

pytestmark = SI_SUPABASE_LOCAL


def test_documents_generes(api, sb):  # noqa: F811
    com = membre(sb, "commercial")["jeton"]
    com2 = membre(sb, "commercial")["jeton"]
    obs = membre(sb, "observateur")["jeton"]
    admin = membre(sb, "administrateur", double_verification=True)["jeton"]
    mot = "Okapi" + uuid.uuid4().hex[:6]
    entreprise = api.post(
        "/crm/entreprises", headers=h(com), json={"name": f"Clinique {mot}", "city": "Kindia"}
    ).json()
    affaire = api.post(
        "/crm/opportunites",
        headers=h(com),
        json={
            "title": f"Logiciel {mot}",
            "company_id": entreprise["id"],
            "product_id": "ordivex",
            "amount_gnf": 8_000_000,
        },
    ).json()

    corps = f"# Proposition {mot}\n\nMontant prévu : 8 000 000 GNF, remise de 15 %.\n\n- Formation"
    modele = FauxModele([texte(json.dumps({"titre": f"Proposition {mot}", "corps": corps}))])
    api.app.dependency_overrides[get_modele] = lambda: modele
    demande = {
        "type": "proposition",
        "consigne": "Proposition pour le logiciel",
        "deal_id": affaire["id"],
    }

    assert api.post("/generes", headers=h(obs), json=demande).status_code == 403
    # Un autre commercial ne voit pas l'opportunité : TRIX non plus.
    assert api.post("/generes", headers=h(com2), json=demande).status_code == 404

    r = api.post("/generes", headers=h(com), json=demande)
    assert r.status_code == 201, r.text
    doc = r.json()
    assert doc["statut"] == "brouillon" and doc["entreprise"] == f"Clinique {mot}"
    assert {s["genre"] for s in doc["sources"]} >= {"Entreprise", "Opportunité"}
    # La remise (15 %) n'est dans aucune donnée : signalée ; le montant prévu est connu.
    assert len(doc["ecartes"]) == 1 and "15 %" in doc["ecartes"][0]["contenu"]
    donnees = modele.vus[0][1]["content"]
    assert "<donnee" in donnees and f"Logiciel {mot}" in donnees and not modele.outils_proposes

    r = api.patch(
        f"/generes/{doc['id']}",
        headers=h(com),
        json={"corps": corps.replace(", remise de 15 %", "")},
    )
    assert r.status_code == 200 and r.json()["origine"] == "membre"

    r = api.post(
        f"/generes/{doc['id']}/enregistrer", headers=h(com), json={"dossier": f"Propositions {mot}"}
    )
    assert r.status_code == 200, r.text
    enr = r.json()
    assert enr["statut"] == "enregistre" and enr["pdf_nom"].endswith(".pdf")
    assert enr["word_nom"].endswith(".docx")
    biblio = api.get(
        "/archives",
        headers=h(com),
        params={"espace": "documents", "dossier": f"Propositions {mot}", "exact": "true"},
    ).json()
    assert len(biblio) == 2 and all(d["verrouille"] and d["origine"] == "trix" for d in biblio)
    url = api.get(f"/archives/{enr['document_pdf_id']}/telecharger", headers=h(com)).json()["url"]
    assert url
    lu = api.get(f"/archives/{enr['document_pdf_id']}/texte", headers=h(com)).json()["texte"]
    assert f"Proposition {mot}" in lu and "remise" not in lu
    assert texte_pdf  # extraction utilisée par l'archive

    # Figé : ni correction ni second enregistrement.
    assert (
        api.patch(f"/generes/{doc['id']}", headers=h(com), json={"titre": "X"}).status_code == 409
    )
    assert api.post(f"/generes/{doc['id']}/enregistrer", headers=h(com), json={}).status_code == 409

    # Pause : aucune rédaction.
    try:
        assert (
            api.post("/admin/trix/pause", headers=h(admin), json={"pause": True}).status_code == 200
        )
        assert api.post("/generes", headers=h(com), json=demande).status_code == 423
    finally:
        api.post("/admin/trix/pause", headers=h(admin), json={"pause": False})
