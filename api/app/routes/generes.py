"""Documents › Documents générés par TRIX : rédiger, relire, enregistrer (Word et PDF).

Rédiger : le serveur lit les données du CRM AVEC LE JETON DU MEMBRE (la RLS décide de ce que
TRIX peut voir : jamais plus que le membre), vérifie le bouton pause et la limite horaire,
fait passer les données au détecteur de manipulation, demande le texte au modèle SANS AUCUN
OUTIL, puis signale les nombres introuvables dans les données. Rien n'est envoyé.
Enregistrer : le serveur produit le Word et le PDF, les dépose dans le stockage privé avec
les droits du membre, et la base les range verrouillés dans la bibliothèque.
"""

import hashlib
import uuid
from datetime import UTC, datetime, timedelta
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query, status
from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.core.auth import MembreConnecte, membre_connecte
from app.core.config import get_settings
from app.core.erreurs import http_depuis_base
from app.core.supabase import ErreurBase, RestClient, Supabase, get_supabase
from app.documents_generes import (
    ReponseInvalide,
    TypeGenere,
    assembler,
    nom_de_fichier,
    rediger,
    rendre_docx,
    rendre_pdf,
    texte_brut,
)
from app.ia.modele import ModeleIA, ModeleIndisponible, get_modele
from app.routes.archives import DOSSIER_RE, SEAU
from app.routes.crm import lire_catalogue
from app.routes.factures import dossier_images

router = APIRouter(prefix="/generes", tags=["documents générés"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]
Modele = Annotated[ModeleIA, Depends(get_modele)]

PAR_HEURE = 20
WORD = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"


def _db(membre: MembreConnecte, sb: Supabase) -> RestClient:
    return sb.as_user(membre.jeton)


def _erreur(err: ErreurBase) -> HTTPException:
    if err.code == "22023":
        return HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, err.message or "Paramètre invalide."
        )
    if err.code == "P0002":
        return HTTPException(status.HTTP_404_NOT_FOUND, "Document généré introuvable.")
    if err.code == "P0001":
        return HTTPException(status.HTTP_409_CONFLICT, err.message)
    if "row-level security" in err.message:
        return HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    return http_depuis_base(err)


def _liste(db: RestClient, **params: Any) -> dict[str, Any]:
    try:
        return db.rpc("documents_generes_liste", {f"p_{k}": v for k, v in params.items()})
    except ErreurBase as err:
        raise _erreur(err) from None


def _un(db: RestClient, ident: UUID) -> dict[str, Any]:
    lignes = db.select("documents_generes", {"select": "archived_at", "id": f"eq.{ident}"})
    if not lignes:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Document généré introuvable.")
    filtre = "archives" if lignes[0]["archived_at"] else "tous"
    for e in _liste(db, filtre=filtre, id=str(ident), limite=1)["elements"]:
        return e
    raise HTTPException(status.HTTP_404_NOT_FOUND, "Document généré introuvable.")


def _auteur(db: RestClient, membre: MembreConnecte) -> str:
    lignes = db.select("members", {"select": "full_name", "id": f"eq.{membre.id}"})
    return (lignes[0]["full_name"] if lignes else "") or "un membre de TRILLIONX"


@router.get("")
def lister(
    membre: Membre,
    sb: SB,
    filtre: Literal["tous", "brouillons", "enregistres", "archives"] = "tous",
    q: Annotated[str | None, Query(max_length=80)] = None,
    limite: Annotated[int, Query(ge=1, le=200)] = 50,
    decalage: Annotated[int, Query(ge=0, le=100_000)] = 0,
) -> dict[str, Any]:
    """Documents générés visibles, compteurs et droits."""
    return _liste(_db(membre, sb), filtre=filtre, recherche=q, limite=limite, decalage=decalage)


class Demande(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    type: TypeGenere
    consigne: str = Field(min_length=5, max_length=2000)
    company_id: UUID | None = None
    deal_id: UUID | None = None


def _donnees(db: RestClient, membre: MembreConnecte, corps: Demande):
    """Les données du CRM que le MEMBRE peut voir (RLS), pour cette demande."""
    opportunite = None
    company_id = corps.company_id
    if corps.deal_id:
        lignes = db.select(
            "deals",
            {
                "select": "id,title,company_id,product_id,stage_id,amount_gnf,"
                "expected_close_date,notes",
                "id": f"eq.{corps.deal_id}",
            },
        )
        if not lignes:
            raise HTTPException(status.HTTP_404_NOT_FOUND, "Opportunité introuvable.")
        opportunite = lignes[0]
        if (
            company_id
            and opportunite["company_id"]
            and str(company_id) != opportunite["company_id"]
        ):
            raise HTTPException(
                status.HTTP_422_UNPROCESSABLE_CONTENT,
                "Cette opportunité n'appartient pas à l'entreprise choisie.",
            )
        company_id = company_id or (
            UUID(opportunite["company_id"]) if opportunite["company_id"] else None
        )
        etapes = db.select(
            "pipeline_stages", {"select": "name", "id": f"eq.{opportunite['stage_id']}"}
        )
        opportunite["etape"] = etapes[0]["name"] if etapes else ""
    entreprise = None
    contacts: list[dict[str, Any]] = []
    if company_id:
        lignes = db.select(
            "companies",
            {"select": "id,name,sector,city,website,notes", "id": f"eq.{company_id}"},
        )
        if not lignes:
            raise HTTPException(status.HTTP_404_NOT_FOUND, "Entreprise introuvable.")
        entreprise = lignes[0]
        contacts = db.select(
            "contacts",
            {
                "select": "full_name,job_title",
                "company_id": f"eq.{company_id}",
                "archived_at": "is.null",
                "order": "created_at",
                "limit": "8",
            },
        )
    # Catalogue : les formules du produit de l'opportunité, ou tout le catalogue pour une
    # proposition sans opportunité (prix officiels, échéancier calculé par le serveur).
    offres: list[dict[str, Any]] = []
    if opportunite or corps.type == "proposition":
        for produit in lire_catalogue(db):
            if opportunite and produit.id != opportunite["product_id"]:
                continue
            if opportunite:
                opportunite["produit"] = produit.name
            for f in produit.formules:
                offres.append({**f.model_dump(mode="json"), "produit": produit.name})
        offres = offres[:20]
    activites: list[dict[str, Any]] = []
    if opportunite or company_id:
        filtre = (
            {"deal_id": f"eq.{opportunite['id']}"}
            if opportunite
            else {"company_id": f"eq.{company_id}"}
        )
        activites = db.select(
            "activities",
            {
                "select": "occurred_at,type,subject,body",
                **filtre,
                "order": "occurred_at.desc",
                "limit": "10",
            },
        )
    donnees = assembler(
        auteur=_auteur(db, membre),
        entreprise=entreprise,
        contacts=contacts,
        opportunite=opportunite,
        offres=offres,
        activites=activites,
    )
    return donnees, company_id


@router.post("", status_code=status.HTTP_201_CREATED)
def creer(corps: Demande, membre: Membre, sb: SB, modele: Modele) -> dict[str, Any]:
    """TRIX rédige un document (brouillon à relire ; rien n'est envoyé)."""
    db = _db(membre, sb)
    reglages = db.select("agent_settings", {"select": "paused"})
    if not reglages:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    if reglages[0]["paused"]:
        raise HTTPException(
            status.HTTP_423_LOCKED, "TRIX est en pause : aucun document n'est rédigé."
        )
    droits = _liste(db, filtre="tous", limite=1)
    if not droits["peut_creer"]:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    depuis = (datetime.now(UTC) - timedelta(hours=1)).isoformat()
    recents = db.select(
        "documents_generes",
        {
            "select": "id",
            "created_by": f"eq.{membre.id}",
            "created_at": f"gte.{depuis}",
            "limit": str(PAR_HEURE),
        },
    )
    if len(recents) >= PAR_HEURE:
        raise HTTPException(
            status.HTTP_429_TOO_MANY_REQUESTS,
            f"Limite atteinte : {PAR_HEURE} documents par heure. Réessayez plus tard.",
        )
    try:
        donnees, company_id = _donnees(db, membre, corps)
    except ErreurBase as err:
        raise _erreur(err) from None

    # Détecteur de manipulation sur les données transmises (notes et échanges peuvent venir
    # de l'extérieur).
    score = modele.score_manipulation(donnees.texte)
    suspect = score is not None and score >= get_settings().seuil_manipulation
    try:
        resultat = rediger(modele, corps.type, corps.consigne, donnees)
    except ModeleIndisponible:
        raise HTTPException(
            status.HTTP_503_SERVICE_UNAVAILABLE,
            "TRIX est momentanément indisponible. Réessayez dans un instant.",
        ) from None
    except ReponseInvalide:
        raise HTTPException(
            status.HTTP_502_BAD_GATEWAY, "TRIX n'a pas rendu un document exploitable. Réessayez."
        ) from None
    sources = donnees.sources + (
        [{"genre": "Attention", "libelle": "données longues : seul le début a été transmis"}]
        if donnees.tronque
        else []
    )
    try:
        lignes = db.insert(
            "documents_generes",
            {
                "type": corps.type,
                "titre": resultat["titre"],
                "consigne": corps.consigne,
                "company_id": str(company_id) if company_id else None,
                "deal_id": str(corps.deal_id) if corps.deal_id else None,
                "corps": resultat["corps"],
                "sources": sources,
                "ecartes": resultat["ecartes"],
                "modele": resultat["modele"],
                "suspect": suspect,
            },
        )
    except ErreurBase as err:
        raise _erreur(err) from None
    return _un(db, UUID(lignes[0]["id"]))


class Correction(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    titre: str | None = Field(default=None, min_length=1, max_length=200)
    corps: str | None = Field(default=None, min_length=1, max_length=30000)

    @model_validator(mode="after")
    def _quelque_chose(self):
        if not self.model_fields_set:
            raise ValueError("Aucune modification indiquée.")
        return self


def _maj(db: RestClient, ident: UUID, valeurs: dict[str, Any]) -> dict[str, Any]:
    try:
        lignes = db.update("documents_generes", {"id": f"eq.{ident}", "select": "id"}, valeurs)
    except ErreurBase as err:
        raise _erreur(err) from None
    if not lignes:
        raise HTTPException(
            status.HTTP_403_FORBIDDEN,
            "Document introuvable, ou votre rôle ne permet pas cette action.",
        )
    return _un(db, ident)


@router.patch("/{ident}")
def corriger(ident: UUID, corps: Correction, membre: Membre, sb: SB) -> dict[str, Any]:
    return _maj(_db(membre, sb), ident, corps.model_dump(exclude_unset=True))


class Enregistrement(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    dossier: str = Field(default="Générés par TRIX", max_length=80, pattern=DOSSIER_RE)


@router.post("/{ident}/enregistrer")
def enregistrer(ident: UUID, corps: Enregistrement, membre: Membre, sb: SB) -> dict[str, Any]:
    """Produit le Word et le PDF et les range, verrouillés, dans la bibliothèque."""
    db = _db(membre, sb)
    doc = _un(db, ident)
    if doc["statut"] != "brouillon" or doc["archive"]:
        raise HTTPException(status.HTTP_409_CONFLICT, "Seul un brouillon actif s'enregistre.")
    auteur = _auteur(db, membre)
    nom = nom_de_fichier(doc["titre"])
    fichiers: dict[str, dict[str, Any]] = {}
    texte = f"{doc['titre']}\n{texte_brut(doc['corps'])}"
    try:
        logo = dossier_images(sb, None) / "logo_trillionx.png"
    except (ErreurBase, OSError):  # le logo est facultatif
        logo = None
    for genre, extension, mime, contenu in (
        ("pdf", "pdf", "application/pdf", rendre_pdf(doc["titre"], doc["corps"], auteur, logo)),
        ("word", "docx", WORD, rendre_docx(doc["titre"], doc["corps"], auteur)),
    ):
        ident_doc = str(uuid.uuid4())
        chemin = f"documents/{ident_doc}/{nom}.{extension}"
        try:
            sb.stockage_deposer(membre.jeton, SEAU, chemin, contenu, mime)
        except ErreurBase as err:
            raise _erreur(err) from None
        fichiers[genre] = {
            "id": ident_doc,
            "chemin": chemin,
            "nom": f"{nom}.{extension}",
            "taille": len(contenu),
            "hash": hashlib.sha256(contenu).hexdigest(),
            "texte": texte,
        }
    try:
        db.rpc(
            "enregistrer_document_genere",
            {
                "p_id": str(ident),
                "p_dossier": corps.dossier,
                "p_pdf": fichiers["pdf"],
                "p_word": fichiers["word"],
            },
        )
    except ErreurBase as err:
        raise _erreur(err) from None
    return _un(db, ident)


@router.post("/{ident}/{operation}")
def operation(
    ident: UUID,
    operation: Literal["archiver", "desarchiver"],
    membre: Membre,
    sb: SB,
) -> dict[str, Any]:
    valeurs = {"archived_at": datetime.now(UTC).isoformat() if operation == "archiver" else None}
    return _maj(_db(membre, sb), ident, valeurs)
