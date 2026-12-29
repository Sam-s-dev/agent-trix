"""Extraction du texte des documents déposés (PDF, Word) : fidèle et prudente."""

import io
import zipfile

from reportlab.pdfgen import canvas

from app.documents_texte import texte_cherchable, texte_docx, texte_pdf

DOCX = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"


def pdf(*lignes: str) -> bytes:
    tampon = io.BytesIO()
    page = canvas.Canvas(tampon)
    for i, ligne in enumerate(lignes):
        page.drawString(72, 760 - 20 * i, ligne)
    page.showPage()
    page.drawString(72, 760, "Deuxième page")
    page.save()
    return tampon.getvalue()


def docx(xml_corps: str, autres: dict[str, bytes] | None = None) -> bytes:
    tampon = io.BytesIO()
    with zipfile.ZipFile(tampon, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr(
            "word/document.xml",
            '<?xml version="1.0"?><w:document xmlns:w="w"><w:body>'
            + xml_corps
            + "</w:body></w:document>",
        )
        for nom, contenu in (autres or {}).items():
            z.writestr(nom, contenu)
    return tampon.getvalue()


def test_pdf_toutes_les_pages():
    texte = texte_pdf(pdf("Contrat de service TRILLIONX", "Montant : 45 000 000 GNF"))
    assert "Contrat de service TRILLIONX" in texte
    assert "45 000 000 GNF" in texte
    assert "Deuxième page" in texte


def test_pdf_abime_donne_vide():
    assert texte_pdf(b"%PDF-1.4 n'importe quoi") == ""


def test_docx_paragraphes_tabulations_entites():
    corps = (
        "<w:p><w:r><w:t>Procédure d'accueil</w:t></w:r></w:p>"
        '<w:p><w:r><w:t xml:space="preserve">Étape 1 </w:t></w:r>'
        "<w:r><w:tab/><w:t>Café &amp; badge</w:t></w:r></w:p>"
    )
    texte = texte_docx(docx(corps))
    assert texte.splitlines() == ["Procédure d'accueil", "Étape 1 Café & badge"]


def test_docx_entite_non_developpee():
    # Une entité déclarée n'est jamais développée (aucun analyseur XML) : pas de « bombe ».
    corps = "<!DOCTYPE x [<!ENTITY a 'AAAA'>]><w:p><w:r><w:t>&a;&a;</w:t></w:r></w:p>"
    assert "AAAA" not in texte_docx(docx(corps))


def test_docx_bombe_refusee():
    gros = b"0" * (31 * 1024 * 1024)
    assert texte_docx(docx("<w:p><w:r><w:t>x</w:t></w:r></w:p>", {"gros.bin": gros})) == ""


def test_docx_faux_zip():
    assert texte_docx(b"PK\x03\x04pas un zip") == ""


def test_selon_le_type():
    assert texte_cherchable("text/plain", b"Bonjour\x00 le  monde") == "Bonjour le monde"
    assert texte_cherchable("image/png", b"\x89PNG") == ""
    assert "Contrat" in texte_cherchable("application/pdf", pdf("Contrat"))
    assert texte_cherchable(DOCX, docx("<w:p><w:r><w:t>Word</w:t></w:r></w:p>")) == "Word"
