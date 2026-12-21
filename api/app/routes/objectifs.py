"""Tableau de bord › Objectifs et trajectoire.

Tout passe par le jeton du membre : la base (RLS) décide qui lit et qui modifie. Créer et
modifier un objectif demande l'accès « total » au sous-espace (administration, responsable
commercial). Aucune suppression : archivage. La trajectoire est calculée par la base avec les
droits du membre (un commercial voit le réalisé de ses propres ventes).
"""

from datetime import UTC, date, datetime
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.core.auth import MembreConnecte, membre_connecte
from app.core.erreurs import ROLE_INSUFFISANT, http_depuis_base
from app.core.supabase import ErreurBase, RestClient, Supabase, get_supabase

router = APIRouter(prefix="/objectifs", tags=["Objectifs"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]

Indicateur = Literal["ventes_gagnees", "affaires_gagnees", "encaissements"]
PERIODE_INVALIDE = "La date de fin doit suivre la date de début (deux ans au plus)."
PRODUIT_ENCAISSEMENT = "Un objectif d'encaissement porte sur toute l'entreprise, sans produit."
CHAMPS = "id,titre,indicateur,cible,debut,fin,product_id,note,archived_at"


class _Base(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


def _verifier(debut: date | None, fin: date | None, indicateur: str | None, produit: str | None):
    if debut and fin and (fin < debut or (fin - debut).days > 731):
        raise ValueError(PERIODE_INVALIDE)
    if indicateur == "encaissements" and produit:
        raise ValueError(PRODUIT_ENCAISSEMENT)


class ObjectifCreation(_Base):
    titre: str = Field(min_length=3, max_length=120)
    indicateur: Indicateur
    cible: int = Field(ge=1, le=1_000_000_000_000)
    debut: date
    fin: date
    product_id: str | None = Field(default=None, max_length=80)
    note: str = Field(default="", max_length=500)

    @model_validator(mode="after")
    def _coherent(self):
        _verifier(self.debut, self.fin, self.indicateur, self.product_id)
        return self


class ObjectifModification(_Base):
    titre: str | None = Field(default=None, min_length=3, max_length=120)
    indicateur: Indicateur | None = None
    cible: int | None = Field(default=None, ge=1, le=1_000_000_000_000)
    debut: date | None = None
    fin: date | None = None
    product_id: str | None = Field(default=None, max_length=80)
    note: str | None = Field(default=None, max_length=500)

    @model_validator(mode="after")
    def _coherent(self):
        if not self.model_fields_set:
            raise ValueError("Aucune modification indiquée.")
        _verifier(self.debut, self.fin, self.indicateur, self.product_id)
        return self


def _db(membre: MembreConnecte, sb: Supabase) -> RestClient:
    return sb.as_user(membre.jeton)


def _erreur(err: ErreurBase) -> HTTPException:
    if err.code == "23514":
        return HTTPException(status.HTTP_400_BAD_REQUEST, PERIODE_INVALIDE)
    return http_depuis_base(err)


def _ecrire(db: RestClient, ident: UUID, valeurs: dict[str, Any], filtres: dict[str, str]):
    try:
        lignes = db.update("objectifs", {"id": f"eq.{ident}", "select": CHAMPS, **filtres}, valeurs)
    except ErreurBase as err:
        raise _erreur(err) from None
    if not lignes:
        # Introuvable, déjà dans cet état, ou rôle sans droit de modification (la RLS filtre).
        raise HTTPException(status.HTTP_403_FORBIDDEN, ROLE_INSUFFISANT)
    return lignes[0]


@router.get("")
def trajectoires(membre: Membre, sb: SB, archives: bool = False) -> list[dict[str, Any]]:
    """Objectifs avec leur trajectoire : réalisé, attendu à date, projection, besoin par mois."""
    try:
        return _db(membre, sb).rpc("trajectoire_objectifs", {"p_archives": archives}) or []
    except ErreurBase as err:
        raise http_depuis_base(err) from None


@router.post("", status_code=status.HTTP_201_CREATED)
def creer(corps: ObjectifCreation, membre: Membre, sb: SB) -> dict[str, Any]:
    try:
        lignes = _db(membre, sb).insert("objectifs", corps.model_dump(mode="json"))
    except ErreurBase as err:
        raise _erreur(err) from None
    return {k: lignes[0].get(k) for k in CHAMPS.split(",")}


@router.patch("/{ident}")
def modifier(ident: UUID, corps: ObjectifModification, membre: Membre, sb: SB) -> dict[str, Any]:
    valeurs = corps.model_dump(mode="json", exclude_unset=True)
    return _ecrire(_db(membre, sb), ident, valeurs, {"archived_at": "is.null"})


@router.post("/{ident}/archiver")
def archiver(ident: UUID, membre: Membre, sb: SB) -> dict[str, Any]:
    valeurs = {"archived_at": datetime.now(UTC).isoformat()}
    return _ecrire(_db(membre, sb), ident, valeurs, {"archived_at": "is.null"})


@router.post("/{ident}/restaurer")
def restaurer(ident: UUID, membre: Membre, sb: SB) -> dict[str, Any]:
    return _ecrire(_db(membre, sb), ident, {"archived_at": None}, {"archived_at": "not.is.null"})
