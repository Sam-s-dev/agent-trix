"""Modèles de messages : écrire, approuver (quatre yeux), archiver, utiliser.

Les droits sont appliqués par la base avec le jeton du membre : écrire demande un accès
« limité » ou « total » à l'espace ; approuver demande le droit d'approuver dans l'espace, et
jamais son propre modèle. Modifier le texte d'un modèle approuvé le remet en brouillon.
"""

from datetime import datetime
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, Header, HTTPException, Query, status
from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.agent.modeles import CHAMPS_MODELE, VARIABLES, envoyer_modele, variables_inconnues
from app.agent.service import ActionRefusee
from app.core.auth import MembreConnecte, membre_connecte
from app.core.erreurs import http_depuis_base
from app.core.supabase import ErreurBase, Supabase, get_supabase
from app.routes.trix import ActionVue

router = APIRouter(prefix="/modeles", tags=["modèles de messages"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]

MESSAGES = {
    "Vous ne pouvez pas approuver votre propre modèle.": status.HTTP_403_FORBIDDEN,
    "Ce modèle est archivé.": status.HTTP_409_CONFLICT,
    "Modèle introuvable.": status.HTTP_404_NOT_FOUND,
}


def _texte_valide(*textes: str | None) -> None:
    inconnues = variables_inconnues(*(t for t in textes if t))
    if inconnues:
        raise ValueError(
            f"Variables non permises : {', '.join(inconnues)}. Permises : "
            + ", ".join("{{" + v + "}}" for v in VARIABLES)
        )


class ModeleCreation(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    espace: str = Field(pattern=r"^[a-z_]{1,40}$")
    nom: str = Field(min_length=1, max_length=120)
    type: Literal["nouveau", "reponse"] = "nouveau"
    objet: str = Field(default="", max_length=200)
    corps: str = Field(min_length=1, max_length=10000)

    @model_validator(mode="after")
    def _verifier(self):
        _texte_valide(self.objet, self.corps)
        if self.type == "nouveau" and not self.objet:
            raise ValueError("Un nouveau message demande un objet.")
        return self


class ModeleModification(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    nom: str | None = Field(default=None, min_length=1, max_length=120)
    objet: str | None = Field(default=None, max_length=200)
    corps: str | None = Field(default=None, min_length=1, max_length=10000)

    @model_validator(mode="after")
    def _verifier(self):
        _texte_valide(self.objet, self.corps)
        return self


class ModeleVue(BaseModel):
    id: UUID
    space_id: str
    name: str
    kind: Literal["nouveau", "reponse"]
    subject: str
    body: str
    status: Literal["brouillon", "approuve"]
    created_by: UUID
    approved_by: UUID | None
    approved_at: datetime | None
    archived_at: datetime | None
    created_at: datetime
    updated_at: datetime


class Utilisation(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    destinataire: str = Field(min_length=3, max_length=254)
    thread_id: str | None = Field(default=None, pattern=r"^[0-9a-fA-F]{6,40}$")


def _erreur(err: ErreurBase) -> HTTPException:
    if err.message in MESSAGES:
        return HTTPException(MESSAGES[err.message], err.message)
    if err.code == "23514":
        return HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Modèle invalide.")
    return http_depuis_base(err)


def _un(sb: Supabase, membre: MembreConnecte, ident: UUID) -> ModeleVue:
    lignes = sb.as_user(membre.jeton).select(
        "message_templates", {"select": CHAMPS_MODELE, "id": f"eq.{ident}"}
    )
    if not lignes:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Modèle introuvable.")
    return ModeleVue(**lignes[0])


def _maj(sb: Supabase, membre: MembreConnecte, ident: UUID, valeurs: dict) -> ModeleVue:
    try:
        lignes = sb.as_user(membre.jeton).update(
            "message_templates", {"id": f"eq.{ident}", "select": CHAMPS_MODELE}, valeurs
        )
    except ErreurBase as err:
        raise _erreur(err) from None
    if not lignes:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Modèle introuvable.")
    return ModeleVue(**lignes[0])


@router.get("")
def lister(
    membre: Membre,
    sb: SB,
    espace: str | None = Query(default=None, pattern=r"^[a-z_]{1,40}$"),
    statut: Literal["brouillon", "approuve"] | None = None,
    archives: bool = False,
) -> list[ModeleVue]:
    params = {
        "select": CHAMPS_MODELE,
        "order": "name",
        "archived_at": "not.is.null" if archives else "is.null",
    }
    if espace:
        params["space_id"] = f"eq.{espace}"
    if statut:
        params["status"] = f"eq.{statut}"
    try:
        lignes = sb.as_user(membre.jeton).select("message_templates", params)
    except ErreurBase as err:
        raise _erreur(err) from None
    return [ModeleVue(**ligne) for ligne in lignes]


@router.post("", status_code=status.HTTP_201_CREATED)
def creer(corps: ModeleCreation, membre: Membre, sb: SB) -> ModeleVue:
    try:
        ligne = sb.as_user(membre.jeton).insert(
            "message_templates",
            {
                "space_id": corps.espace,
                "name": corps.nom,
                "kind": corps.type,
                "subject": corps.objet,
                "body": corps.corps,
            },
        )
    except ErreurBase as err:
        raise _erreur(err) from None
    return ModeleVue(**ligne[0])


@router.patch("/{ident}")
def modifier(ident: UUID, corps: ModeleModification, membre: Membre, sb: SB) -> ModeleVue:
    """Modifier le texte d'un modèle approuvé le remet en brouillon (à réapprouver)."""
    valeurs = {
        cle: valeur
        for cle, valeur in (("name", corps.nom), ("subject", corps.objet), ("body", corps.corps))
        if valeur is not None
    }
    if not valeurs:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Aucune modification indiquée.")
    return _maj(sb, membre, ident, valeurs)


@router.post("/{ident}/approuver")
def approuver(ident: UUID, membre: Membre, sb: SB) -> ModeleVue:
    try:
        sb.as_user(membre.jeton).rpc("approuver_modele", {"p_modele_id": str(ident)})
    except ErreurBase as err:
        raise _erreur(err) from None
    return _un(sb, membre, ident)


@router.post("/{ident}/archiver")
def archiver(ident: UUID, membre: Membre, sb: SB) -> ModeleVue:
    return _maj(sb, membre, ident, {"archived_at": datetime.now().astimezone().isoformat()})


@router.post("/{ident}/restaurer")
def restaurer(ident: UUID, membre: Membre, sb: SB) -> ModeleVue:
    return _maj(sb, membre, ident, {"archived_at": None})


@router.post("/{ident}/envoyer", status_code=status.HTTP_201_CREATED)
def envoyer(
    ident: UUID,
    corps: Utilisation,
    membre: Membre,
    sb: SB,
    idempotency_key: Annotated[str, Header(min_length=8, max_length=200)],
) -> ActionVue:
    """Envoyer un modèle approuvé à un contact du CRM. Le serveur remplit les variables et
    classe l'envoi (moyen si tout est en règle : part après le délai d'annulation)."""
    try:
        action, _ = envoyer_modele(
            sb,
            membre,
            modele_id=str(ident),
            destinataire=corps.destinataire,
            thread_id=corps.thread_id,
            idempotency_key=idempotency_key,
        )
    except ActionRefusee as exc:
        raise HTTPException(exc.statut_http, exc.message) from None
    return ActionVue(**action)
