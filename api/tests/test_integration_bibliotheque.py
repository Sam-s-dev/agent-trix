"""Intégration (Supabase local, stockage compris) : bibliothèque de documents.

Dépôt d'un PDF et d'un Word réels dans des dossiers, texte extrait et cherchable, résumé par
dossier, changement de dossier, droits (lecture seule pour l'observateur)."""

import uuid

from tests.supabase_local import (
    SI_SUPABASE_LOCAL,
    api,  # noqa: F401 — fixture
    h,
    membre,
    sb,  # noqa: F401 — fixture
    settings_local,  # noqa: F401 — fixture
)
from tests.test_documents_texte import DOCX, docx, pdf

pytestmark = SI_SUPABASE_LOCAL


def test_bibliotheque(api, sb):  # noqa: F811
    com = membre(sb, "commercial")["jeton"]
    obs = membre(sb, "observateur")["jeton"]
    mot = "girafe" + uuid.uuid4().hex[:6]
    dossier = f"Contrats {mot}"

    r = api.post(
        "/archives",
        headers=h(com),
        data={
            "espace": "documents",
            "titre": "Contrat cadre",
            "type": "contrat",
            "dossier": dossier,
        },
        files={
            "fichier": ("contrat.pdf", pdf(f"Clause {mot} de confidentialite"), "application/pdf")
        },
    )
    assert r.status_code == 201, r.text
    doc_pdf = r.json()
    assert doc_pdf["dossier"] == dossier

    r = api.post(
        "/archives",
        headers=h(com),
        data={"espace": "documents", "titre": "Procédure", "type": "autre", "dossier": dossier},
        files={
            "fichier": (
                "procedure.docx",
                docx(f"<w:p><w:r><w:t>Accueil {mot}</w:t></w:r></w:p>"),
                DOCX,
            )
        },
    )
    assert r.status_code == 201, r.text
    doc_word = r.json()

    # Le texte extrait est cherchable et lisible (une donnée).
    trouves = api.get("/archives", headers=h(com), params={"espace": "documents", "q": mot}).json()
    assert {d["id"] for d in trouves} == {doc_pdf["id"], doc_word["id"]}
    t = api.get(f"/archives/{doc_word['id']}/texte", headers=h(com)).json()
    assert t["texte"] == f"Accueil {mot}"

    # Par dossier et résumé.
    dans = api.get(
        "/archives",
        headers=h(com),
        params={"espace": "documents", "dossier": dossier, "exact": "true"},
    ).json()
    assert len(dans) == 2
    # « exact » : un document déposé dans Ventes et CRM n'est pas dans la bibliothèque.
    autre = api.post(
        "/archives",
        headers=h(com),
        data={"espace": "ventes_crm", "titre": f"Hors {mot}", "type": "autre"},
    ).json()
    biblio = api.get(
        "/archives", headers=h(com), params={"espace": "documents", "q": mot, "exact": "true"}
    ).json()
    assert autre["id"] not in {d["id"] for d in biblio}
    resume = api.get("/archives/resume/documents", headers=h(com)).json()
    assert {"nom": dossier, "nombre": 2} == {
        k: v
        for e in resume["dossiers"]
        if e["nom"] == dossier
        for k, v in e.items()
        if k != "dernier"
    }
    assert resume["types"]["pdf"] >= 1 and resume["types"]["word"] >= 1

    # Changer de dossier ; un dossier avec « / » est refusé.
    r = api.patch(f"/archives/{doc_word['id']}", headers=h(com), json={"dossier": "Procédures"})
    assert r.status_code == 200 and r.json()["dossier"] == "Procédures"
    r = api.patch(f"/archives/{doc_word['id']}", headers=h(com), json={"dossier": "a/b"})
    assert r.status_code == 422

    # Lien de lecture du fichier original (affichage fidèle) ; l'observateur lit sans déposer.
    assert api.get(f"/archives/{doc_pdf['id']}/telecharger", headers=h(obs)).json()["url"]
    assert api.get("/archives/resume/documents", headers=h(obs)).json()["peut_deposer"] is False
    r = api.post(
        "/archives",
        headers=h(obs),
        data={"espace": "documents", "titre": "Interdit", "type": "autre"},
    )
    assert r.status_code == 403
    assert api.get("/archives/resume/zzz", headers=h(com)).status_code == 403
