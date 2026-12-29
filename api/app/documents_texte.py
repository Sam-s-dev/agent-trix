"""Texte cherchable d'un document déposé (PDF, Word, texte).

Le texte sert à la recherche et aux résumés de TRIX : c'est une DONNÉE, jamais une
instruction. Lecture prudente : nombre de pages, taille décompressée et longueur limités ; un
fichier illisible ou piégé donne simplement un texte vide (le dépôt n'échoue pas pour autant).
"""

import html
import io
import logging
import re
import zipfile

from pypdf import PdfReader

TEXTE_MAX = 200_000
PAGES_MAX = 300
_DOCX_DECOMPRESSE_MAX = 30 * 1024 * 1024
_DOCX_ENTREES_MAX = 2_000
_DOCX = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"

journal = logging.getLogger(__name__)


def _propre(texte: str) -> str:
    texte = texte.replace("\x00", "")
    texte = re.sub(r"[ \t\r\f\v]+", " ", texte)
    texte = re.sub(r"\n\s*\n\s*\n+", "\n\n", texte)
    return texte.strip()[:TEXTE_MAX]


def texte_pdf(contenu: bytes) -> str:
    try:
        lecteur = PdfReader(io.BytesIO(contenu), strict=False)
        if lecteur.is_encrypted and not lecteur.decrypt(""):
            return ""
        morceaux: list[str] = []
        total = 0
        for page in lecteur.pages[:PAGES_MAX]:
            morceau = page.extract_text() or ""
            morceaux.append(morceau)
            total += len(morceau)
            if total >= TEXTE_MAX:
                break
        return _propre("\n\n".join(morceaux))
    except Exception:  # fichier abîmé ou piégé : pas de texte, jamais d'erreur au membre
        journal.info("texte PDF illisible")
        return ""


def texte_docx(contenu: bytes) -> str:
    try:
        with zipfile.ZipFile(io.BytesIO(contenu)) as archive:
            entrees = archive.infolist()
            if len(entrees) > _DOCX_ENTREES_MAX:
                return ""
            if sum(e.file_size for e in entrees) > _DOCX_DECOMPRESSE_MAX:
                return ""
            xml = archive.read("word/document.xml").decode("utf-8", errors="ignore")
    except (zipfile.BadZipFile, KeyError, OSError, ValueError, RuntimeError):
        return ""
    # Pas d'analyseur XML (aucune entité n'est développée) : on garde le texte des balises
    # <w:t>, une ligne par paragraphe, une tabulation pour <w:tab/>.
    xml = re.sub(r"</w:p>", "\n", xml)
    xml = re.sub(r"<w:(tab|br|cr)\b[^>]*/>", lambda m: "\t" if m.group(1) == "tab" else "\n", xml)
    texte = "".join(
        html.unescape(m.group(1)) if m.group(1) is not None else m.group(2)
        for m in re.finditer(r"<w:t(?:\s[^>]*)?>([^<]*)</w:t>|([\n\t])", xml)
    )
    return _propre(texte)


def texte_cherchable(type_mime: str, contenu: bytes) -> str:
    if type_mime in ("text/plain", "text/csv"):
        return _propre(contenu[:TEXTE_MAX].decode("utf-8", errors="ignore"))
    if type_mime == "application/pdf":
        return texte_pdf(contenu)
    if type_mime == _DOCX:
        return texte_docx(contenu)
    return ""
