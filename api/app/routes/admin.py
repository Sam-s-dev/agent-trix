"""Espace Administration : invitations et membres.

Toutes les opérations passent par le jeton du membre connecté : c'est la base (RLS) qui décide
s'il est administrateur, actif et doublement vérifié. Le serveur ne contourne jamais ces règles.
"""

import logging
from datetime import UTC, datetime, timedelta
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from app import emails
from app.core.auth import MembreConnecte, membre_connecte
from app.core.config import Settings, get_settings
from app.core.erreurs import ROLE_INSUFFISANT, http_depuis_base
from app.core.mailer import EnvoiImpossible, Mailer, get_mailer
from app.core.securite import normaliser_email, nouveau_jeton
from app.core.supabase import ErreurBase, Supabase, SupabaseIndisponible, get_supabase

DUREE_INVITATION = timedelta(hours=24)  # décision D10

log = logging.getLogger("trix.admin")
router = APIRouter(prefix="/admin", tags=["administration"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]


# ------------------------------------------------------------------------------- modèles
class InvitationCreation(BaseModel):
    model_config = ConfigDict(extra="forbid")
    email: str = Field(max_length=254)
    role_id: str = Field(pattern=r"^[a-z_]{1,40}$")

    @field_validator("email")
    @classmethod
    def _email(cls, valeur: str) -> str:
        return normaliser_email(valeur)


StatutInvitation = Literal["en_attente", "acceptee", "revoquee", "expiree"]


class InvitationVue(BaseModel):
    id: UUID
    email: str
    role_id: str
    expires_at: datetime
    created_at: datetime
    statut: StatutInvitation


class MembreVue(BaseModel):
    id: UUID
    email: str
    full_name: str
    role_id: str
    status: Literal["invite", "actif", "suspendu", "retire"]
    created_at: datetime


class MembreModification(BaseModel):
    model_config = ConfigDict(extra="forbid")
    role_id: str | None = Field(default=None, pattern=r"^[a-z_]{1,40}$")
    status: Literal["actif", "suspendu", "retire"] | None = None

    @model_validator(mode="after")
    def _au_moins_un_champ(self) -> "MembreModification":
        if self.role_id is None and self.status is None:
            raise ValueError("Indiquez un rôle ou un statut.")
        return self


CHAMPS_INVITATION = "id,email,role_id,expires_at,created_at,accepted_at,revoked_at"
CHAMPS_MEMBRE = "id,email,full_name,role_id,status,created_at"


def _maintenant() -> datetime:
    return datetime.now(UTC)


def _vue_invitation(ligne: dict[str, Any]) -> InvitationVue:
    if ligne.get("accepted_at"):
        statut: StatutInvitation = "acceptee"
    elif ligne.get("revoked_at"):
        statut = "revoquee"
    elif datetime.fromisoformat(ligne["expires_at"]) <= _maintenant():
        statut = "expiree"
    else:
        statut = "en_attente"
    return InvitationVue(
        statut=statut,
        **{k: ligne[k] for k in ("id", "email", "role_id", "expires_at", "created_at")},
    )


# ------------------------------------------------------------------------------- invitations
@router.post("/invitations", status_code=status.HTTP_201_CREATED)
def creer_invitation(
    corps: InvitationCreation,
    membre: Membre,
    sb: SB,
    mailer: Annotated[Mailer, Depends(get_mailer)],
    settings: Annotated[Settings, Depends(get_settings)],
) -> InvitationVue:
    db = sb.as_user(membre.jeton)
    maintenant = _maintenant()
    try:
        if db.select("members", {"select": "id", "email": f"eq.{corps.email}"}):
            raise HTTPException(
                status.HTTP_409_CONFLICT,
                "Cette adresse appartient déjà à un membre : modifiez son statut "
                "au lieu de l'inviter.",
            )
        # Une seule invitation valable à la fois : l'ancienne est révoquée.
        db.update(
            "invitations",
            {"email": f"eq.{corps.email}", "accepted_at": "is.null", "revoked_at": "is.null"},
            {"revoked_at": maintenant.isoformat()},
        )
        jeton, empreinte_jeton = nouveau_jeton()
        lignes = db.insert(
            "invitations",
            {
                "email": corps.email,
                "role_id": corps.role_id,
                "invited_by": membre.id,
                "token_hash": empreinte_jeton,
                "expires_at": (maintenant + DUREE_INVITATION).isoformat(),
            },
        )
        if not lignes:
            raise HTTPException(status.HTTP_403_FORBIDDEN, ROLE_INSUFFISANT)
        invitation = lignes[0]
        roles = db.select("roles", {"select": "name", "id": f"eq.{corps.role_id}"})
    except ErreurBase as err:
        raise http_depuis_base(err) from None

    nom_role = roles[0]["name"] if roles else corps.role_id
    # Le jeton est dans le fragment (#) : il n'est jamais envoyé aux serveurs ni dans les journaux.
    lien = f"{settings.web_app_url.rstrip('/')}/invitation#jeton={jeton}"
    try:
        mailer.envoyer(
            emails.invitation(
                corps.email, nom_role, lien, datetime.fromisoformat(invitation["expires_at"])
            )
        )
    except EnvoiImpossible as exc:
        log.warning("Envoi de l'invitation %s impossible : %s", invitation["id"], exc)
        try:
            db.update(
                "invitations",
                {"id": f"eq.{invitation['id']}"},
                {"revoked_at": _maintenant().isoformat()},
            )
        except (ErreurBase, SupabaseIndisponible):
            log.error("Invitation %s non révoquée après échec d'envoi", invitation["id"])
        raise HTTPException(
            status.HTTP_502_BAD_GATEWAY,
            "L'e-mail d'invitation n'a pas pu être envoyé. L'invitation a été annulée : réessayez.",
        ) from None
    return _vue_invitation(invitation)


@router.get("/invitations")
def lister_invitations(membre: Membre, sb: SB) -> list[InvitationVue]:
    try:
        lignes = sb.as_user(membre.jeton).select(
            "invitations",
            {"select": CHAMPS_INVITATION, "order": "created_at.desc", "limit": "200"},
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return [_vue_invitation(ligne) for ligne in lignes]


@router.post("/invitations/{invitation_id}/revoquer")
def revoquer_invitation(invitation_id: UUID, membre: Membre, sb: SB) -> InvitationVue:
    try:
        lignes = sb.as_user(membre.jeton).update(
            "invitations",
            {"id": f"eq.{invitation_id}", "accepted_at": "is.null", "revoked_at": "is.null"},
            {"revoked_at": _maintenant().isoformat()},
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    if not lignes:
        raise HTTPException(
            status.HTTP_404_NOT_FOUND,
            "Invitation introuvable ou déjà traitée, ou votre rôle ne permet pas cette action.",
        )
    return _vue_invitation(lignes[0])


# ------------------------------------------------------------------------------- membres
@router.get("/membres")
def lister_membres(membre: Membre, sb: SB) -> list[MembreVue]:
    try:
        lignes = sb.as_user(membre.jeton).select(
            "members", {"select": CHAMPS_MEMBRE, "order": "created_at.asc", "limit": "500"}
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return [MembreVue(**ligne) for ligne in lignes]


@router.patch("/membres/{membre_id}")
def modifier_membre(
    membre_id: UUID, corps: MembreModification, membre: Membre, sb: SB
) -> MembreVue:
    try:
        lignes = sb.as_user(membre.jeton).update(
            "members",
            {"id": f"eq.{membre_id}", "select": CHAMPS_MEMBRE},
            corps.model_dump(exclude_none=True),
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    if not lignes:
        raise HTTPException(
            status.HTTP_404_NOT_FOUND,
            "Membre introuvable, ou votre rôle ne permet pas cette action.",
        )

    # La base a accepté (donc l'appelant est bien administrateur) : on coupe ou rétablit
    # la connexion. L'accès aux données est, lui, déjà coupé par la RLS (statut non actif).
    if corps.status is not None:
        try:
            sb.admin_bloquer(str(membre_id), bloque=corps.status != "actif")
        except (ErreurBase, SupabaseIndisponible) as exc:
            log.error("Blocage de connexion impossible pour %s : %s", membre_id, exc)
            raise HTTPException(
                status.HTTP_502_BAD_GATEWAY,
                "Statut enregistré et accès aux données coupé, mais la fermeture des sessions a "
                "échoué. Réessayez la même action.",
            ) from None
    return MembreVue(**lignes[0])
