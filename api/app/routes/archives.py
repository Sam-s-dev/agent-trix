"""Archive numérique : un seul moteur, une archive par espace qui en a besoin.

Tout passe par le jeton du membre : la base (RLS) et le stockage décident qui voit, dépose,
modifie, épingle ou met à la corbeille. Jamais de suppression définitive. Les fichiers sont
privés : on les télécharge par un lien signé valable une minute.
"""

import hashlib
import re
import unicodedata
import uuid
from datetime import UTC, date, datetime
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, File, Form, HTTPException, Path, Query, UploadFile, status
from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.core.auth import MembreConnecte, membre_connecte
from app.core.erreurs import http_depuis_base
from app.core.supabase import ErreurBase, RestClient, Supabase, get_supabase
from app.documents_texte import texte_cherchable

router = APIRouter(prefix="/archives", tags=["archives"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]

SEAU = "archives"
TAILLE_MAX = 20 * 1024 * 1024
TYPES_FICHIERS = {
    "application/pdf": ".pdf",
    "image/png": ".png",
    "image/jpeg": ".jpg",
    "image/webp": ".webp",
    "text/plain": ".txt",
    "text/csv": ".csv",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document": ".docx",
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": ".xlsx",
    "application/vnd.openxmlformats-officedocument.presentationml.presentation": ".pptx",
}
# Signatures des fichiers : le type annoncé doit correspondre au contenu réel.
_SIGNATURES = {
    ".pdf": (b"%PDF-",),
    ".png": (b"\x89PNG\r\n\x1a\n",),
    ".jpg": (b"\xff\xd8\xff",),
    ".webp": (b"RIFF",),
    ".docx": (b"PK\x03\x04",),
    ".xlsx": (b"PK\x03\x04",),
    ".pptx": (b"PK\x03\x04",),
}
TypeDocument = Literal[
    "facture", "proforma", "avoir", "recu", "devis", "proposition", "contrat",
    "compte_rendu", "rapport", "document_client", "autre",
]  # fmt: skip
EspaceId = Annotated[str, Field(pattern=r"^[a-z_]{1,40}$")]
Etiquette = Annotated[str, Field(min_length=1, max_length=40)]
# Dossier de la bibliothèque : pas de « / » ni de balise (un seul niveau, affiché tel quel).
DOSSIER_RE = r"^[^/\\<>]{0,80}$"
CHAMPS = (
    "id,space_id,type,titre,description,company_id,product_id,montant_gnf,date_document,"
    "reference,tags,fichier_nom,fichier_type,fichier_taille,fichier_hash,origine,verrouille,"
    "version,epingle_le,supprime_le,created_by,created_at,updated_at,archived_at,dossier,"
    "companies(name),products(name)"
)
MESSAGES = {
    "Ce document est verrouillé (ex. facture définitive) : il ne se modifie plus.": 409,
    "Un document verrouillé ne va jamais à la corbeille.": 409,
    "Ce document est dans la corbeille : restaurez-le avant de le modifier.": 409,
    "Document introuvable.": 404,
}


class DocumentVue(BaseModel):
    id: UUID
    space_id: str
    type: str
    titre: str
    description: str
    company_id: UUID | None
    entreprise: str | None
    product_id: str | None
    produit: str | None
    montant_gnf: int | None
    date_document: date
    reference: str
    tags: list[str]
    fichier_nom: str | None
    fichier_type: str | None
    fichier_taille: int | None
    fichier_hash: str | None
    origine: str
    verrouille: bool
    version: int
    epingle: bool
    favori: bool = False
    dans_corbeille: bool
    archive: bool
    created_by: UUID | None
    created_at: datetime
    updated_at: datetime
    dossier: str = ""


class Modification(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    titre: str | None = Field(default=None, min_length=1, max_length=200)
    type: TypeDocument | None = None
    description: str | None = Field(default=None, max_length=2000)
    company_id: UUID | None = None
    product_id: str | None = Field(default=None, pattern=r"^[a-z_]+$")
    montant_gnf: int | None = Field(default=None, ge=0, le=100_000_000_000)
    date_document: date | None = None
    reference: str | None = Field(default=None, max_length=60)
    tags: list[Etiquette] | None = Field(default=None, max_length=15)
    dossier: str | None = Field(default=None, max_length=80, pattern=DOSSIER_RE)

    @model_validator(mode="after")
    def _au_moins_un_champ(self):
        if not self.model_fields_set:
            raise ValueError("Aucune modification indiquée.")
        return self


def _vue(ligne: dict[str, Any], favoris: set[str]) -> DocumentVue:
    return DocumentVue(
        **{k: v for k, v in ligne.items() if k not in ("companies", "products")},
        entreprise=(ligne.get("companies") or {}).get("name"),
        produit=(ligne.get("products") or {}).get("name"),
        epingle=ligne["epingle_le"] is not None,
        favori=ligne["id"] in favoris,
        dans_corbeille=ligne["supprime_le"] is not None,
        archive=ligne["archived_at"] is not None,
    )


def _erreur(err: ErreurBase) -> HTTPException:
    if err.message in MESSAGES:
        return HTTPException(MESSAGES[err.message], err.message)
    if "row-level security" in err.message or err.status == 403:
        return HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    if err.code == "23514":
        return HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Document invalide.")
    return http_depuis_base(err)


def _db(membre: MembreConnecte, sb: Supabase) -> RestClient:
    return sb.as_user(membre.jeton)


def _mes_favoris(db: RestClient) -> set[str]:
    return {
        f["document_id"]
        for f in db.select("document_favoris", {"select": "document_id", "actif": "is.true"})
    }


def _un(db: RestClient, ident: UUID) -> DocumentVue:
    try:
        lignes = db.select("documents", {"select": CHAMPS, "id": f"eq.{ident}"})
    except ErreurBase as err:
        raise _erreur(err) from None
    if not lignes:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Document introuvable.")
    return _vue(lignes[0], _mes_favoris(db))


def _maj(db: RestClient, ident: UUID, valeurs: dict[str, Any]) -> None:
    try:
        lignes = db.update("documents", {"id": f"eq.{ident}", "select": "id"}, valeurs)
    except ErreurBase as err:
        raise _erreur(err) from None
    if not lignes:
        raise HTTPException(
            status.HTTP_403_FORBIDDEN,
            "Document introuvable, ou votre rôle ne permet pas cette action.",
        )


def motif_recherche(q: str) -> str:
    """Texte libre → mots sûrs pour PostgREST (aucune syntaxe de filtre ne passe)."""
    mots = re.findall(r"[\w'-]+", q, flags=re.UNICODE)[:8]
    return " ".join(m.strip("'-") for m in mots if m.strip("'-"))


@router.get("")
def lister(
    membre: Membre,
    sb: SB,
    espace: Annotated[str | None, Query(pattern=r"^[a-z_]{1,40}$")] = None,
    q: Annotated[str | None, Query(max_length=120)] = None,
    type: TypeDocument | None = None,
    entreprise: UUID | None = None,
    produit: Annotated[str | None, Query(pattern=r"^[a-z_]+$")] = None,
    du: date | None = None,
    au: date | None = None,
    vue: Literal["actifs", "favoris", "epingles", "archives", "corbeille"] = "actifs",
    dossier: Annotated[str | None, Query(max_length=80, pattern=DOSSIER_RE)] = None,
    exact: bool = False,
    limite: Annotated[int, Query(ge=1, le=200)] = 60,
    decalage: Annotated[int, Query(ge=0, le=100_000)] = 0,
) -> list[DocumentVue]:
    db = _db(membre, sb)
    favoris = _mes_favoris(db)
    params: dict[str, str] = {
        "select": CHAMPS,
        "order": "epingle_le.desc.nullslast,date_document.desc,created_at.desc",
        "limit": str(limite),
        "offset": str(decalage),
        "supprime_le": "not.is.null" if vue == "corbeille" else "is.null",
    }
    if vue == "archives":
        params["archived_at"] = "not.is.null"
    elif vue != "corbeille":
        params["archived_at"] = "is.null"
    if vue == "epingles":
        params["epingle_le"] = "not.is.null"
    if vue == "favoris":
        if not favoris:
            return []
        params["id"] = f"in.({','.join(favoris)})"
    # L'espace Documents montre toutes les archives que le membre peut voir.
    # (« exact » : seulement l'espace demandé, ex. la bibliothèque de l'espace Documents.)
    if espace and (espace != "documents" or exact):
        params["space_id"] = f"eq.{espace}"
    if type:
        params["type"] = f"eq.{type}"
    if dossier is not None:
        # Filtre simple (pas une liste ni un « or ») : la valeur est prise telle quelle.
        params["dossier"] = f"eq.{dossier.strip()}"
    if entreprise:
        params["company_id"] = f"eq.{entreprise}"
    if produit:
        params["product_id"] = f"eq.{produit}"
    dates = [f"date_document.gte.{du}"] if du else []
    if au:
        dates.append(f"date_document.lte.{au}")
    if dates:
        params["and"] = f"({','.join(dates)})"
    if q and (mots := motif_recherche(q)):
        # Recherche plein texte en français (titre, référence, étiquettes, description, texte),
        # plus le début d'un mot dans le titre ou la référence (ex. « TX-2026 »).
        params["or"] = (
            f'(recherche.wfts(french)."{mots}",titre.ilike."*{mots}*",reference.ilike."*{mots}*")'
        )
    try:
        lignes = db.select("documents", params)
    except ErreurBase as err:
        raise _erreur(err) from None
    return [_vue(ligne, favoris) for ligne in lignes]


def _nom_de_fichier(nom: str, extension: str) -> str:
    base = unicodedata.normalize("NFKD", nom.rsplit(".", 1)[0]).encode("ascii", "ignore").decode()
    base = re.sub(r"[^A-Za-z0-9_-]+", "-", base).strip("-")[:80] or "document"
    return base + extension


def _verifier_fichier(fichier: UploadFile, contenu: bytes) -> str:
    type_mime = (fichier.content_type or "").split(";")[0].strip()
    extension = TYPES_FICHIERS.get(type_mime)
    if extension is None:
        raise HTTPException(
            status.HTTP_415_UNSUPPORTED_MEDIA_TYPE,
            "Type de fichier non accepté (PDF, image, Word, Excel, PowerPoint, texte ou CSV).",
        )
    if not contenu or len(contenu) > TAILLE_MAX:
        raise HTTPException(
            status.HTTP_413_CONTENT_TOO_LARGE, "Fichier vide ou trop lourd (20 Mo au maximum)."
        )
    signatures = _SIGNATURES.get(extension)
    if signatures and not contenu.startswith(signatures):
        raise HTTPException(
            status.HTTP_415_UNSUPPORTED_MEDIA_TYPE,
            "Le contenu du fichier ne correspond pas à son type.",
        )
    return type_mime


async def _lire(fichier: UploadFile) -> bytes:
    contenu = await fichier.read(TAILLE_MAX + 1)
    await fichier.close()
    return contenu


def _deposer(
    sb: Supabase,
    membre: MembreConnecte,
    espace: str,
    ident: str,
    fichier: UploadFile,
    contenu: bytes,
) -> dict[str, Any]:
    type_mime = _verifier_fichier(fichier, contenu)
    nom = _nom_de_fichier(fichier.filename or "document", TYPES_FICHIERS[type_mime])
    # Un dossier par version : un fichier n'est jamais écrasé (l'historique reste lisible).
    chemin = f"{espace}/{ident}/{uuid.uuid4().hex[:8]}-{nom}"
    try:
        sb.stockage_deposer(membre.jeton, SEAU, chemin, contenu, type_mime)
    except ErreurBase as err:
        raise _erreur(err) from None
    return {
        "fichier_chemin": chemin,
        "fichier_nom": (fichier.filename or nom)[:120],
        "fichier_type": type_mime,
        "fichier_taille": len(contenu),
        "fichier_hash": hashlib.sha256(contenu).hexdigest(),
        "texte": texte_cherchable(type_mime, contenu),
    }


@router.post("", status_code=status.HTTP_201_CREATED)
async def deposer(
    membre: Membre,
    sb: SB,
    espace: Annotated[str, Form(pattern=r"^[a-z_]{1,40}$")],
    titre: Annotated[str, Form(min_length=1, max_length=200)],
    type: Annotated[TypeDocument, Form()],
    description: Annotated[str, Form(max_length=2000)] = "",
    reference: Annotated[str, Form(max_length=60)] = "",
    date_document: Annotated[date | None, Form()] = None,
    company_id: Annotated[UUID | None, Form()] = None,
    product_id: Annotated[str | None, Form(pattern=r"^[a-z_]+$")] = None,
    montant_gnf: Annotated[int | None, Form(ge=0, le=100_000_000_000)] = None,
    tags: Annotated[str, Form(max_length=600)] = "",
    dossier: Annotated[str, Form(max_length=80, pattern=DOSSIER_RE)] = "",
    fichier: Annotated[UploadFile | None, File()] = None,
) -> DocumentVue:
    """Déposer un document dans l'archive d'un espace (avec ou sans fichier)."""
    db = _db(membre, sb)
    ident = str(uuid.uuid4())
    ligne: dict[str, Any] = {
        "id": ident,
        "space_id": espace,
        "type": type,
        "titre": titre.strip(),
        "description": description.strip(),
        "reference": reference.strip(),
        "tags": [t.strip()[:40] for t in tags.split(",") if t.strip()][:15],
        "company_id": str(company_id) if company_id else None,
        "product_id": product_id,
        "montant_gnf": montant_gnf,
        "dossier": dossier.strip(),
    }
    if date_document:
        ligne["date_document"] = date_document.isoformat()
    if fichier is not None and fichier.filename:
        ligne |= _deposer(sb, membre, espace, ident, fichier, await _lire(fichier))
    try:
        db.insert("documents", {k: v for k, v in ligne.items() if v is not None})
    except ErreurBase as err:
        raise _erreur(err) from None
    return _un(db, UUID(ident))


@router.get("/resume/{espace}")
def resume(
    espace: Annotated[str, Path(pattern=r"^[a-z_]{1,40}$")], membre: Membre, sb: SB
) -> dict[str, Any]:
    """Dossiers, volume et types de fichiers d'une archive (bibliothèque), avec les droits du
    membre."""
    try:
        return _db(membre, sb).rpc("bibliotheque_resume", {"p_espace": espace})
    except ErreurBase as err:
        raise _erreur(err) from None


@router.get("/{ident}/texte")
def texte(ident: UUID, membre: Membre, sb: SB) -> dict[str, Any]:
    """Texte extrait du fichier (PDF, Word, texte) : une DONNÉE pour la recherche et les
    résumés, jamais une instruction."""
    try:
        lignes = _db(membre, sb).select("documents", {"select": "texte", "id": f"eq.{ident}"})
    except ErreurBase as err:
        raise _erreur(err) from None
    if not lignes:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Document introuvable.")
    contenu = lignes[0]["texte"] or ""
    return {"texte": contenu, "longueur": len(contenu)}


@router.get("/{ident}")
def lire(ident: UUID, membre: Membre, sb: SB) -> DocumentVue:
    return _un(_db(membre, sb), ident)


@router.get("/{ident}/versions")
def versions(ident: UUID, membre: Membre, sb: SB) -> list[dict[str, Any]]:
    db = _db(membre, sb)
    _un(db, ident)
    lignes = db.select(
        "document_versions",
        {
            "select": "version,donnees,modifie_le",
            "document_id": f"eq.{ident}",
            "order": "version.desc",
            "limit": "50",
        },
    )
    return [
        {
            "version": v["version"],
            "modifie_le": v["modifie_le"],
            "titre": v["donnees"].get("titre"),
            "fichier_nom": v["donnees"].get("fichier_nom"),
        }
        for v in lignes
    ]


@router.patch("/{ident}")
def modifier(ident: UUID, corps: Modification, membre: Membre, sb: SB) -> DocumentVue:
    db = _db(membre, sb)
    _maj(db, ident, corps.model_dump(mode="json", exclude_unset=True))
    return _un(db, ident)


@router.post("/{ident}/fichier")
async def nouvelle_version(
    ident: UUID, membre: Membre, sb: SB, fichier: Annotated[UploadFile, File()]
) -> DocumentVue:
    """Remplacer le fichier : l'ancien reste dans l'historique des versions."""
    db = _db(membre, sb)
    actuel = _un(db, ident)
    if actuel.verrouille:
        raise HTTPException(status.HTTP_409_CONFLICT, MESSAGES_VERROU)
    valeurs = _deposer(sb, membre, actuel.space_id, str(ident), fichier, await _lire(fichier))
    _maj(db, ident, valeurs)
    return _un(db, ident)


MESSAGES_VERROU = "Ce document est verrouillé (ex. facture définitive) : il ne se modifie plus."


@router.get("/{ident}/telecharger")
def telecharger(ident: UUID, membre: Membre, sb: SB) -> dict[str, str]:
    db = _db(membre, sb)
    lignes = db.select("documents", {"select": "fichier_chemin", "id": f"eq.{ident}"})
    if not lignes or not lignes[0]["fichier_chemin"]:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Aucun fichier pour ce document.")
    try:
        url = sb.stockage_lien(membre.jeton, SEAU, lignes[0]["fichier_chemin"], 60)
    except ErreurBase as err:
        raise _erreur(err) from None
    return {"url": url}


def _maintenant() -> str:
    return datetime.now(UTC).isoformat()


@router.post("/{ident}/{operation}")
def operation(
    ident: UUID,
    operation: Literal[
        "archiver", "desarchiver", "epingler", "desepingler", "corbeille", "restaurer", "favori"
    ],
    membre: Membre,
    sb: SB,
) -> DocumentVue:
    db = _db(membre, sb)
    if operation == "favori":
        try:
            db.rpc("basculer_favori", {"p_document_id": str(ident)})
        except ErreurBase as err:
            raise _erreur(err) from None
        return _un(db, ident)
    valeurs = {
        "archiver": {"archived_at": _maintenant()},
        "desarchiver": {"archived_at": None},
        "epingler": {"epingle_le": _maintenant()},
        "desepingler": {"epingle_le": None},
        "corbeille": {"supprime_le": _maintenant()},
        "restaurer": {"supprime_le": None},
    }[operation]
    _maj(db, ident, valeurs)
    return _un(db, ident)
