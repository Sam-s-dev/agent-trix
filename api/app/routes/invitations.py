"""Pages publiques de l'invitation : vérifier un lien, créer son compte.

Tâche système listée : la personne n'a pas encore de compte, le serveur utilise donc la clé
secrète, mais uniquement pour ces deux opérations, et toutes les vérifications sont refaites
dans la base (fonction accept_invitation, transaction verrouillée).
"""

import logging
from datetime import UTC, datetime
from typing import Annotated, Any

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, ConfigDict, Field

from app.core.limite_debit import LimiteDebit
from app.core.securite import empreinte, problemes_mot_de_passe
from app.core.supabase import ErreurBase, Supabase, SupabaseIndisponible, get_supabase

log = logging.getLogger("trix.invitations")
router = APIRouter(prefix="/invitations", tags=["invitations"])

limite_invitations = LimiteDebit(max_requetes=10, fenetre_secondes=60)
SB = Annotated[Supabase, Depends(get_supabase)]

# Même message dans tous les cas d'échec : on ne révèle jamais pourquoi.
INVALIDE = HTTPException(status.HTTP_400_BAD_REQUEST, "Invitation invalide ou expirée.")


class JetonInvitation(BaseModel):
    model_config = ConfigDict(extra="forbid")
    jeton: str = Field(min_length=20, max_length=200)


class Acceptation(JetonInvitation):
    nom_complet: str = Field(min_length=1, max_length=200)
    mot_de_passe: str = Field(min_length=1, max_length=128)


class InvitationInfo(BaseModel):
    email: str
    role: str
    expire_le: datetime


class CompteCree(BaseModel):
    role: str
    double_verification_requise: bool


def _invitation_valide(sb: Supabase, jeton: str) -> dict[str, Any]:
    lignes = sb.system.select(
        "invitations",
        {
            "select": "email,role_id,expires_at,accepted_at,revoked_at",
            "token_hash": f"eq.{empreinte(jeton)}",
        },
    )
    if not lignes:
        raise INVALIDE
    inv = lignes[0]
    if (
        inv["accepted_at"]
        or inv["revoked_at"]
        or datetime.fromisoformat(inv["expires_at"]) <= datetime.now(UTC)
    ):
        raise INVALIDE
    return inv


def _role(sb: Supabase, role_id: str) -> dict[str, Any]:
    lignes = sb.system.select("roles", {"select": "name,mfa_required", "id": f"eq.{role_id}"})
    return lignes[0] if lignes else {"name": role_id, "mfa_required": True}


@router.post("/verifier", dependencies=[Depends(limite_invitations)])
def verifier(corps: JetonInvitation, sb: SB) -> InvitationInfo:
    inv = _invitation_valide(sb, corps.jeton)
    return InvitationInfo(
        email=inv["email"], role=_role(sb, inv["role_id"])["name"], expire_le=inv["expires_at"]
    )


@router.post(
    "/accepter", status_code=status.HTTP_201_CREATED, dependencies=[Depends(limite_invitations)]
)
def accepter(corps: Acceptation, sb: SB) -> CompteCree:
    manque = problemes_mot_de_passe(corps.mot_de_passe)
    if manque:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            {"message": "Mot de passe trop faible.", "il_manque": manque},
        )
    nom = corps.nom_complet.strip()
    inv = _invitation_valide(sb, corps.jeton)

    try:
        user_id = sb.admin_creer_utilisateur(inv["email"], corps.mot_de_passe, nom)
    except ErreurBase:
        raise INVALIDE from None  # ex. un compte existe déjà pour cette adresse

    try:
        role_id = sb.system.rpc(
            "accept_invitation",
            {"p_token_hash": empreinte(corps.jeton), "p_user_id": user_id, "p_full_name": nom},
        )
    except (ErreurBase, SupabaseIndisponible) as exc:
        # On annule le compte que nous venons de créer : il n'a jamais été utilisable.
        try:
            sb.admin_supprimer_utilisateur(user_id)
        except (ErreurBase, SupabaseIndisponible):
            log.error("Compte %s orphelin à nettoyer (aucun droit : pas de fiche membre)", user_id)
        if isinstance(exc, SupabaseIndisponible):
            raise
        raise INVALIDE from None

    role = _role(sb, role_id)
    return CompteCree(role=role["name"], double_verification_requise=bool(role["mfa_required"]))
