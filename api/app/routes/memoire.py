"""Mémoire de TRIX : ce que TRIX retient de chaque membre, visible et modifiable par lui seul.

Les droits sont appliqués par la base (RLS) avec le jeton du membre : personne d'autre, pas même
l'administrateur, ne lit la mémoire d'un membre. Oublier = archiver (jamais de suppression)."""

from datetime import datetime
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, ConfigDict, Field

from app.core.auth import MembreConnecte, membre_connecte
from app.core.erreurs import http_depuis_base
from app.core.supabase import ErreurBase, Supabase, get_supabase

router = APIRouter(prefix="/trix/memoire", tags=["TRIX : mémoire"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]
CHAMPS = "id,contenu,origine,conversation_id,created_at,updated_at"


class Souvenir(BaseModel):
    id: UUID
    contenu: str
    origine: Literal["membre", "trix"]
    conversation_id: UUID | None
    created_at: datetime
    updated_at: datetime


class SouvenirSaisie(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    contenu: str = Field(min_length=3, max_length=300)


def _erreur(err: ErreurBase) -> HTTPException:
    if err.code == "P0001":
        return HTTPException(status.HTTP_409_CONFLICT, err.message)
    return http_depuis_base(err)


@router.get("")
def lister(membre: Membre, sb: SB) -> list[Souvenir]:
    lignes = sb.as_user(membre.jeton).select(
        "trix_memoires", {"select": CHAMPS, "archived_at": "is.null", "order": "created_at.desc"}
    )
    return [Souvenir(**ligne) for ligne in lignes]


@router.post("", status_code=status.HTTP_201_CREATED)
def ajouter(corps: SouvenirSaisie, membre: Membre, sb: SB) -> Souvenir:
    try:
        ligne = sb.as_user(membre.jeton).insert("trix_memoires", {"contenu": corps.contenu})
    except ErreurBase as err:
        raise _erreur(err) from None
    return Souvenir(**ligne[0])


@router.patch("/{ident}")
def corriger(ident: UUID, corps: SouvenirSaisie, membre: Membre, sb: SB) -> Souvenir:
    return _maj(sb, membre, ident, {"contenu": corps.contenu})


@router.post("/{ident}/oublier")
def oublier(ident: UUID, membre: Membre, sb: SB) -> Souvenir:
    return _maj(sb, membre, ident, {"archived_at": datetime.now().astimezone().isoformat()})


def _maj(sb: Supabase, membre: MembreConnecte, ident: UUID, valeurs: dict) -> Souvenir:
    try:
        lignes = sb.as_user(membre.jeton).update(
            "trix_memoires",
            {"id": f"eq.{ident}", "archived_at": "is.null", "select": CHAMPS},
            valeurs,
        )
    except ErreurBase as err:
        raise _erreur(err) from None
    if not lignes:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Souvenir introuvable.")
    return Souvenir(**lignes[0])
