"""Lecture des listes de prospects : fichier CSV, Excel (.xlsx) ou lignes collées d'un tableur.

Le contenu d'un fichier est une DONNÉE, jamais une instruction (règle 7). On ne fait que lire des
cellules en texte, avec des limites strictes (taille, lignes, colonnes, longueur des cellules,
taille décompressée d'un .xlsx) pour se protéger des fichiers piégés.
"""

import csv
import io
import re
import unicodedata
import zipfile
from datetime import date, datetime

TAILLE_MAX = 2 * 1024 * 1024  # 2 Mo
LIGNES_MAX = 2000
COLONNES_MAX = 30
CELLULE_MAX = 500
_DECOMPRESSE_MAX = 30 * 1024 * 1024
_ENTREES_ZIP_MAX = 300

CHAMPS = (
    "full_name",
    "first_name",
    "last_name",
    "company",
    "job_title",
    "email",
    "phone",
    "whatsapp",
    "city",
    "sector",
    "source",
    "notes",
)

# En-têtes reconnus (sans accents, minuscules, espaces simples).
_SYNONYMES = {
    "full_name": (
        "nom complet",
        "nom et prenom",
        "nom prenom",
        "prenom nom",
        "contact",
        "name",
        "full name",
        "nom du contact",
        "interlocuteur",
    ),
    "first_name": ("prenom", "first name", "firstname"),
    "last_name": ("nom", "nom de famille", "last name", "lastname"),
    "company": (
        "entreprise",
        "societe",
        "organisation",
        "structure",
        "etablissement",
        "company",
        "raison sociale",
        "client",
    ),
    "job_title": ("poste", "fonction", "titre", "job title", "role"),
    "email": ("email", "e-mail", "mail", "courriel", "adresse email", "adresse e-mail"),
    "phone": ("telephone", "tel", "tel.", "phone", "portable", "mobile", "numero", "contact tel"),
    "whatsapp": ("whatsapp", "numero whatsapp"),
    "city": ("ville", "city", "localite", "commune", "quartier"),
    "sector": ("secteur", "activite", "secteur d'activite", "industrie"),
    "source": ("source", "origine", "provenance"),
    "notes": ("notes", "note", "commentaire", "commentaires", "remarque", "remarques"),
}


class FichierInvalide(ValueError):
    """Message sûr à montrer au membre."""


def _sans_accents(texte: str) -> str:
    texte = unicodedata.normalize("NFKD", texte).encode("ascii", "ignore").decode()
    return re.sub(r"\s+", " ", texte).strip().lower()


def _cellule(valeur: object) -> str:
    if valeur is None:
        return ""
    if isinstance(valeur, float) and valeur.is_integer():
        valeur = int(valeur)  # 622112233.0 → 622112233
    if isinstance(valeur, datetime | date):
        valeur = valeur.isoformat()
    return str(valeur).strip()[:CELLULE_MAX]


def _nettoyer(lignes: list[list[str]]) -> tuple[list[str], list[list[str]]]:
    lignes = [[_cellule(c) for c in ligne[:COLONNES_MAX]] for ligne in lignes]
    lignes = [ligne for ligne in lignes if any(ligne)]
    if len(lignes) < 2:
        raise FichierInvalide("Il faut une ligne d'en-têtes puis au moins une ligne de prospect.")
    entetes, donnees = lignes[0], lignes[1:]
    if len(donnees) > LIGNES_MAX:
        raise FichierInvalide(f"Au plus {LIGNES_MAX} prospects par import : découpez le fichier.")
    largeur = max(len(entetes), *(len(ligne) for ligne in donnees))
    entetes = [
        e or f"Colonne {i + 1}" for i, e in enumerate(entetes + [""] * (largeur - len(entetes)))
    ]
    donnees = [ligne + [""] * (largeur - len(ligne)) for ligne in donnees]
    return entetes, donnees


def correspondance(entetes: list[str]) -> dict[str, int]:
    """Devine quelle colonne correspond à quel champ (le membre peut corriger)."""
    trouve: dict[str, int] = {}
    normalises = [_sans_accents(e) for e in entetes]
    for champ, synonymes in _SYNONYMES.items():
        for i, entete in enumerate(normalises):
            if i in trouve.values():
                continue
            if entete in synonymes:
                trouve[champ] = i
                break
    # « Nom » seul, sans prénom : c'est le nom complet.
    if "last_name" in trouve and "first_name" not in trouve and "full_name" not in trouve:
        trouve["full_name"] = trouve.pop("last_name")
    return trouve


def lire_texte(texte: str) -> tuple[list[str], list[list[str]]]:
    if len(texte.encode()) > TAILLE_MAX:
        raise FichierInvalide("Texte trop long (2 Mo au maximum).")
    premiere = texte.lstrip("\ufeff").split("\n", 1)[0]
    separateur = max(("\t", ";", ","), key=premiere.count)
    if premiere.count(separateur) == 0:
        separateur = ","
    try:
        lecteur = csv.reader(io.StringIO(texte.lstrip("\ufeff")), delimiter=separateur)
        lignes = []
        for i, ligne in enumerate(lecteur):
            if i > LIGNES_MAX + 1:
                raise FichierInvalide(
                    f"Au plus {LIGNES_MAX} prospects par import : découpez le fichier."
                )
            lignes.append(ligne)
    except csv.Error:
        raise FichierInvalide("Lecture impossible : vérifiez le format du fichier.") from None
    return _nettoyer(lignes)


def _lire_csv(contenu: bytes) -> tuple[list[str], list[list[str]]]:
    for encodage in ("utf-8-sig", "cp1252"):
        try:
            return lire_texte(contenu.decode(encodage))
        except UnicodeDecodeError:
            continue
    raise FichierInvalide("Encodage du fichier non reconnu : enregistrez-le en CSV UTF-8.")


def _lire_xlsx(contenu: bytes) -> tuple[list[str], list[list[str]]]:
    from openpyxl import load_workbook  # chargé seulement pour un fichier Excel

    try:
        with zipfile.ZipFile(io.BytesIO(contenu)) as archive:
            infos = archive.infolist()
            if len(infos) > _ENTREES_ZIP_MAX or sum(i.file_size for i in infos) > _DECOMPRESSE_MAX:
                raise FichierInvalide("Fichier Excel trop volumineux une fois décompressé.")
        classeur = load_workbook(io.BytesIO(contenu), read_only=True, data_only=True)
    except FichierInvalide:
        raise
    except Exception:  # fichier abîmé ou qui n'est pas un vrai .xlsx
        raise FichierInvalide("Fichier Excel illisible : enregistrez-le au format .xlsx.") from None
    try:
        feuille = classeur.worksheets[0]
        lignes = []
        for i, ligne in enumerate(feuille.iter_rows(values_only=True, max_col=COLONNES_MAX)):
            if i > LIGNES_MAX + 1:
                raise FichierInvalide(
                    f"Au plus {LIGNES_MAX} prospects par import : découpez le fichier."
                )
            lignes.append(list(ligne))
    finally:
        classeur.close()
    return _nettoyer(lignes)


def lire_fichier(nom: str, contenu: bytes) -> tuple[list[str], list[list[str]]]:
    if not contenu:
        raise FichierInvalide("Fichier vide.")
    if len(contenu) > TAILLE_MAX:
        raise FichierInvalide("Fichier trop lourd (2 Mo au maximum).")
    extension = nom.lower().rsplit(".", 1)[-1] if "." in nom else ""
    if extension == "xlsx":
        if not contenu.startswith(b"PK\x03\x04"):
            raise FichierInvalide("Le contenu du fichier ne correspond pas à un fichier Excel.")
        return _lire_xlsx(contenu)
    if extension in ("csv", "txt", "tsv"):
        if b"\x00" in contenu[:4096]:
            raise FichierInvalide("Le contenu du fichier ne correspond pas à un fichier texte.")
        return _lire_csv(contenu)
    raise FichierInvalide("Format non accepté : fichier .csv ou .xlsx (ou collez les lignes).")
