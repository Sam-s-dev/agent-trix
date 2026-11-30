"""Identification du membre qui appelle l'API."""

from dataclasses import dataclass
from typing import Annotated

from fastapi import Depends, HTTPException, status
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from app.core.supabase import Supabase, get_supabase

_bearer = HTTPBearer(auto_error=False)

NON_CONNECTE = HTTPException(
    status_code=status.HTTP_401_UNAUTHORIZED,
    detail="Connexion requise.",
    headers={"WWW-Authenticate": "Bearer"},
)


@dataclass(frozen=True)
class MembreConnecte:
    id: str
    email: str
    jeton: str  # transmis tel quel à Supabase pour que la RLS s'applique


def membre_connecte(
    identifiants: Annotated[HTTPAuthorizationCredentials | None, Depends(_bearer)],
    sb: Annotated[Supabase, Depends(get_supabase)],
) -> MembreConnecte:
    if identifiants is None or not identifiants.credentials or len(identifiants.credentials) > 4096:
        raise NON_CONNECTE
    # Validation par Supabase Auth : signature, expiration et session encore active.
    utilisateur = sb.utilisateur(identifiants.credentials)
    if not utilisateur or "id" not in utilisateur:
        raise NON_CONNECTE
    return MembreConnecte(
        id=utilisateur["id"],
        email=str(utilisateur.get("email", "")),
        jeton=identifiants.credentials,
    )
