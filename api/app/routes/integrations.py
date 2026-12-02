"""Connexions aux outils (Administration › Connexions aux outils).

L'administrateur (droit « total » sur ce sous-espace, double vérification) lance la connexion :
Composio renvoie un lien Google ; après autorisation, « actualiser » relève l'état réel.
Les jetons OAuth restent chez Composio ; nous ne gardons qu'un identifiant et un état.
"""

import logging
from datetime import datetime
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Path, status
from pydantic import BaseModel

from app.core.auth import MembreConnecte, membre_connecte
from app.core.config import Settings, get_settings
from app.core.erreurs import ROLE_INSUFFISANT, http_depuis_base
from app.core.supabase import ErreurBase, Supabase, get_supabase
from app.integrations.composio_client import Connecteur, ErreurOutil, get_composio

log = logging.getLogger("trix.integrations")
router = APIRouter(tags=["connexions aux outils"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]
Composio = Annotated[Connecteur, Depends(get_composio)]
# Outils de la phase 1 (les autres arriveront par phases). Chacun a sa connexion d'entreprise.
Toolkit = Annotated[
    Literal["gmail", "googlecalendar", "googledrive", "googledocs", "googlesheets"], Path()
]

CHAMPS = "id,toolkit,kind,member_id,account_email,status,last_error,last_activity_at,updated_at"


class ConnexionVue(BaseModel):
    id: UUID
    toolkit: str
    kind: Literal["entreprise", "personnelle"]
    member_id: UUID | None
    account_email: str | None
    status: str
    last_error: str | None
    last_activity_at: datetime | None
    updated_at: datetime


class LienConnexion(BaseModel):
    lien: str
    message: str


def _exiger_gestionnaire(sb: Supabase, membre: MembreConnecte) -> None:
    try:
        acces = sb.as_user(membre.jeton).rpc(
            "mon_acces_sous_espace", {"p_sous_espace": "adm_connexions"}
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    if acces != "total":
        raise HTTPException(status.HTTP_403_FORBIDDEN, ROLE_INSUFFISANT)


def _connexion_entreprise(sb: Supabase, toolkit: str) -> dict | None:
    lignes = sb.system.select(
        "integrations", {"select": "id", "toolkit": f"eq.{toolkit}", "kind": "eq.entreprise"}
    )
    return lignes[0] if lignes else None


@router.get("/integrations")
def lister(membre: Membre, sb: SB) -> list[ConnexionVue]:
    """État des connexions visibles par le membre (entreprise, et les siennes)."""
    try:
        lignes = sb.as_user(membre.jeton).select(
            "integrations", {"select": CHAMPS, "order": "toolkit"}
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return [ConnexionVue(**ligne) for ligne in lignes]


@router.post("/admin/integrations/{toolkit}/connecter")
def connecter(
    toolkit: Toolkit,
    membre: Membre,
    sb: SB,
    composio: Composio,
    settings: Annotated[Settings, Depends(get_settings)],
) -> LienConnexion:
    _exiger_gestionnaire(sb, membre)
    try:
        auth_config = composio.auth_config(toolkit)
        _, lien = composio.lien_connexion(
            settings.composio_utilisateur_entreprise,
            auth_config,
            f"{settings.web_app_url.rstrip('/')}/administration/connexions",
        )
    except ErreurOutil as exc:
        raise HTTPException(status.HTTP_502_BAD_GATEWAY, str(exc)) from None
    valeurs = {
        "status": "connexion_en_cours",
        "composio_auth_config_id": auth_config,
        "connected_by": membre.id,
        "last_error": None,
    }
    existante = _connexion_entreprise(sb, toolkit)
    if existante:
        sb.system.update("integrations", {"id": f"eq.{existante['id']}"}, valeurs)
    else:
        sb.system.insert(
            "integrations",
            {
                "toolkit": toolkit,
                "kind": "entreprise",
                "composio_user_id": settings.composio_utilisateur_entreprise,
                **valeurs,
            },
        )
    return LienConnexion(
        lien=lien,
        message="Ouvrez ce lien, connectez le compte de l'entreprise et acceptez, puis cliquez "
        "sur « Actualiser ».",
    )


@router.post("/admin/integrations/{toolkit}/actualiser")
def actualiser(
    toolkit: Toolkit,
    membre: Membre,
    sb: SB,
    composio: Composio,
    settings: Annotated[Settings, Depends(get_settings)],
) -> ConnexionVue:
    """Relève l'état réel chez Composio (actif, à reconnecter, erreur…)."""
    _exiger_gestionnaire(sb, membre)
    existante = _connexion_entreprise(sb, toolkit)
    if not existante:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Aucune connexion lancée pour cet outil.")
    try:
        comptes = composio.comptes(settings.composio_utilisateur_entreprise, toolkit)
    except ErreurOutil as exc:
        raise HTTPException(status.HTTP_502_BAD_GATEWAY, str(exc)) from None
    actif = next((c for c in comptes if c.etat == "actif"), None)
    compte = actif or (comptes[0] if comptes else None)
    valeurs = {
        "status": compte.etat if compte else "non_connecte",
        "composio_connected_account_id": compte.id if compte else None,
    }
    if actif and toolkit == "gmail":
        try:  # lecture du profil : simple vérification que la connexion répond
            profil = composio.executer(
                "GMAIL_GET_PROFILE",
                {"user_id": "me"},
                actif.id,
                settings.composio_utilisateur_entreprise,
            )
            valeurs["account_email"] = str(profil.get("emailAddress") or "")[:254] or None
        except ErreurOutil as exc:
            log.warning("Profil Gmail illisible : %s", exc)
    lignes = sb.system.update(
        "integrations", {"id": f"eq.{existante['id']}", "select": CHAMPS}, valeurs
    )
    return ConnexionVue(**lignes[0])
