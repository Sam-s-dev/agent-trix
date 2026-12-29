"""Documents › Résumés : résumés des documents produits par TRIX puis relus par un membre.

Le serveur lit le texte du document avec le jeton du membre (la RLS décide), vérifie le bouton
pause et la limite horaire, fait passer le texte au détecteur de manipulation, demande le
résumé au modèle SANS AUCUN OUTIL, puis vérifie chaque chiffre contre le document. Le résumé est
enregistré comme brouillon, avec les droits du membre ; tout est journalisé par la base.
"""

from datetime import UTC, datetime, timedelta
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query, status
from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.core.auth import MembreConnecte, membre_connecte
from app.core.config import get_settings
from app.core.erreurs import http_depuis_base
from app.core.supabase import ErreurBase, RestClient, Supabase, get_supabase
from app.ia.modele import ModeleIA, ModeleIndisponible, get_modele
from app.resumes_ia import LIMITE_TEXTE, ReponseInvalide, resumer

router = APIRouter(prefix="/resumes", tags=["résumés"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]
Modele = Annotated[ModeleIA, Depends(get_modele)]

RESUMES_PAR_HEURE = 20


def _db(membre: MembreConnecte, sb: Supabase) -> RestClient:
    return sb.as_user(membre.jeton)


def _erreur(err: ErreurBase) -> HTTPException:
    if err.code == "22023":
        return HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Paramètre invalide.")
    if "row-level security" in err.message:
        return HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    return http_depuis_base(err)


def _liste(db: RestClient, **params: Any) -> dict[str, Any]:
    try:
        return db.rpc("resumes_documents", {f"p_{k}": v for k, v in params.items()})
    except ErreurBase as err:
        raise _erreur(err) from None


def _un(db: RestClient, ident: UUID) -> dict[str, Any]:
    lignes = db.select(
        "document_resumes", {"select": "document_id,archived_at", "id": f"eq.{ident}"}
    )
    if not lignes:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Résumé introuvable.")
    filtre = "archives" if lignes[0]["archived_at"] else "tous"
    for e in _liste(db, filtre=filtre, document=lignes[0]["document_id"], limite=200)["elements"]:
        if e["id"] == str(ident):
            return e
    raise HTTPException(status.HTTP_404_NOT_FOUND, "Résumé introuvable.")


@router.get("")
def lister(
    membre: Membre,
    sb: SB,
    filtre: Literal["tous", "a_relire", "valides", "perimes", "archives"] = "tous",
    q: Annotated[str | None, Query(max_length=80)] = None,
    document: UUID | None = None,
    limite: Annotated[int, Query(ge=1, le=200)] = 50,
    decalage: Annotated[int, Query(ge=0, le=100_000)] = 0,
) -> dict[str, Any]:
    """Résumés visibles (ceux des documents que le membre voit), compteurs et droits."""
    return _liste(
        _db(membre, sb),
        filtre=filtre,
        recherche=q,
        document=str(document) if document else None,
        limite=limite,
        decalage=decalage,
    )


class Demande(BaseModel):
    model_config = ConfigDict(extra="forbid")
    document_id: UUID


@router.post("", status_code=status.HTTP_201_CREATED)
def creer(corps: Demande, membre: Membre, sb: SB, modele: Modele) -> dict[str, Any]:
    """TRIX résume un document (brouillon à relire)."""
    db = _db(membre, sb)
    # Bouton pause : vérifié avant chaque action de TRIX.
    reglages = db.select("agent_settings", {"select": "paused"})
    if not reglages:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    if reglages[0]["paused"]:
        raise HTTPException(
            status.HTTP_423_LOCKED, "TRIX est en pause : aucun résumé n'est produit."
        )
    depuis = (datetime.now(UTC) - timedelta(hours=1)).isoformat()
    recents = db.select(
        "document_resumes",
        {
            "select": "id",
            "created_by": f"eq.{membre.id}",
            "created_at": f"gte.{depuis}",
            "limit": str(RESUMES_PAR_HEURE),
        },
    )
    if len(recents) >= RESUMES_PAR_HEURE:
        raise HTTPException(
            status.HTTP_429_TOO_MANY_REQUESTS,
            f"Limite atteinte : {RESUMES_PAR_HEURE} résumés par heure. Réessayez plus tard.",
        )
    docs = db.select(
        "documents",
        {
            "select": "id,titre,texte,fichier_hash,supprime_le",
            "id": f"eq.{corps.document_id}",
        },
    )
    if not docs or docs[0]["supprime_le"]:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Document introuvable.")
    doc = docs[0]
    texte = (doc["texte"] or "").strip()
    if len(texte) < 40:
        raise HTTPException(
            status.HTTP_409_CONFLICT,
            "Ce document n'a pas de texte lisible (document scanné ou image) :"
            " TRIX ne peut pas le résumer.",
        )

    # Détecteur de manipulation sur le texte transmis (un document est un contenu externe).
    score = modele.score_manipulation(texte[:LIMITE_TEXTE])
    suspect = score is not None and score >= get_settings().seuil_manipulation
    try:
        resultat = resumer(modele, doc["titre"], texte)
    except ModeleIndisponible:
        raise HTTPException(
            status.HTTP_503_SERVICE_UNAVAILABLE,
            "TRIX est momentanément indisponible. Réessayez dans un instant.",
        ) from None
    except ReponseInvalide:
        raise HTTPException(
            status.HTTP_502_BAD_GATEWAY,
            "TRIX n'a pas rendu un résumé exploitable. Réessayez.",
        ) from None
    try:
        lignes = db.insert(
            "document_resumes",
            {
                "document_id": doc["id"],
                "fichier_hash": doc["fichier_hash"],
                "suspect": suspect,
                **resultat,
            },
        )
    except ErreurBase as err:
        raise _erreur(err) from None
    return _un(db, UUID(lignes[0]["id"]))


class Correction(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    resume: str | None = Field(default=None, min_length=1, max_length=8000)
    points_cles: list[Annotated[str, Field(min_length=1, max_length=300)]] | None = Field(
        default=None, max_length=12
    )
    actions: list[Annotated[str, Field(min_length=1, max_length=300)]] | None = Field(
        default=None, max_length=12
    )
    valider: bool = False

    @model_validator(mode="after")
    def _quelque_chose(self):
        if not (self.model_fields_set - {"valider"}) and not self.valider:
            raise ValueError("Aucune modification indiquée.")
        return self


def _maj(db: RestClient, ident: UUID, valeurs: dict[str, Any]) -> dict[str, Any]:
    try:
        lignes = db.update("document_resumes", {"id": f"eq.{ident}", "select": "id"}, valeurs)
    except ErreurBase as err:
        raise _erreur(err) from None
    if not lignes:
        raise HTTPException(
            status.HTTP_403_FORBIDDEN,
            "Résumé introuvable, ou votre rôle ne permet pas cette action.",
        )
    return _un(db, ident)


@router.patch("/{ident}")
def corriger(ident: UUID, corps: Correction, membre: Membre, sb: SB) -> dict[str, Any]:
    """Corriger le résumé (il redevient « à relire », sauf si on le valide en même temps)."""
    valeurs = corps.model_dump(exclude_unset=True, exclude={"valider"})
    if corps.valider:
        valeurs["statut"] = "valide"
    return _maj(_db(membre, sb), ident, valeurs)


@router.post("/{ident}/{operation}")
def operation(
    ident: UUID,
    operation: Literal["valider", "a_relire", "archiver", "desarchiver"],
    membre: Membre,
    sb: SB,
) -> dict[str, Any]:
    valeurs = {
        "valider": {"statut": "valide"},
        "a_relire": {"statut": "brouillon"},
        "archiver": {"archived_at": datetime.now(UTC).isoformat()},
        "desarchiver": {"archived_at": None},
    }[operation]
    return _maj(_db(membre, sb), ident, valeurs)
