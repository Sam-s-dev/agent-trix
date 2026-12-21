"""Ce que l'application affiche pour le membre connecté : profil, menu, tableau de bord.

Tout est calculé par la base avec le jeton du membre : le menu ne contient que les espaces et
sous-espaces autorisés pour son rôle, et chaque chiffre du tableau de bord est filtré par la RLS.
"""

from datetime import date
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query, status
from pydantic import BaseModel

from app.core.auth import MembreConnecte, membre_connecte
from app.core.erreurs import ROLE_INSUFFISANT, http_depuis_base
from app.core.supabase import ErreurBase, Supabase, get_supabase

router = APIRouter(prefix="/moi", tags=["moi : profil, menu, tableau de bord"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]
Acces = Literal["lecture", "limite", "total", "aucun"]
PERIODES_INVALIDES = "Chaque période dure deux ans au plus, et sa fin suit son début."


class Role(BaseModel):
    id: str
    name: str
    mfa_required: bool


class Profil(BaseModel):
    id: UUID
    email: str
    full_name: str
    role: Role


class SousEspace(BaseModel):
    id: str
    nom: str
    acces: Acces


class Espace(BaseModel):
    id: str
    nom: str
    icone: str  # nom d'une icône Hugeicons, défini dans les données
    acces: Acces  # « aucun » possible si seul un sous-espace est ouvert à ce rôle
    sous_espaces: list[SousEspace]


class EtapePipeline(BaseModel):
    etape: str
    nom: str
    nombre: int
    montant_gnf: int
    montant_pondere_gnf: int


class TableauDeBord(BaseModel):
    approbations_a_decider: int
    notifications_non_lues: int
    connexions_a_reparer: int
    trix_en_pause: bool
    mes_actions_7_jours: dict[str, int]
    pipeline: list[EtapePipeline] | None  # absent si le rôle n'a pas accès aux ventes
    badges: dict[str, int]  # compteurs à afficher à côté des espaces du menu


def _rpc(
    sb: Supabase, membre: MembreConnecte, fonction: str, params: dict[str, Any] | None = None
) -> Any:
    try:
        return sb.as_user(membre.jeton).rpc(fonction, params or {})
    except ErreurBase as err:
        raise http_depuis_base(err) from None


@router.get("")
def profil(membre: Membre, sb: SB) -> Profil:
    try:
        lignes = sb.as_user(membre.jeton).select(
            "members",
            {
                "select": "id,email,full_name,role:roles(id,name,mfa_required)",
                "id": f"eq.{membre.id}",
            },
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    if not lignes or not lignes[0].get("role"):
        raise HTTPException(status.HTTP_403_FORBIDDEN, ROLE_INSUFFISANT)
    return Profil(**lignes[0])


class RoleVue(BaseModel):
    id: str
    name: str
    description: str
    mfa_required: bool


@router.get("/roles")
def roles(membre: Membre, sb: SB) -> list[RoleVue]:
    """Les rôles de l'équipe (lecture pour tout membre actif ; la base filtre)."""
    try:
        lignes = sb.as_user(membre.jeton).select(
            "roles", {"select": "id,name,description,mfa_required", "order": "position"}
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return [RoleVue(**ligne) for ligne in lignes]


@router.get("/navigation")
def navigation(membre: Membre, sb: SB) -> list[Espace]:
    """La barre latérale : grands espaces et sous-espaces autorisés, dans l'ordre."""
    return [Espace(**e) for e in _rpc(sb, membre, "ma_navigation")]


@router.get("/analyses-ventes")
def analyses_ventes(membre: Membre, sb: SB) -> dict[str, Any]:
    """Indicateurs, entonnoir, tendances et prévisions des ventes, calculés par la base avec les
    droits du membre (un commercial ne voit que ses opportunités)."""
    return _rpc(sb, membre, "analyses_ventes")


@router.get("/activite-trix")
def activite_trix(membre: Membre, sb: SB) -> list[dict[str, Any]]:
    """Activité de TRIX sur 30 jours (exécutées, en attente, refusées ou en échec)."""
    return _rpc(sb, membre, "activite_trix_30j") or []


@router.get("/synthese-facturation")
def synthese_facturation(membre: Membre, sb: SB) -> dict[str, Any] | None:
    """Trésorerie : facturé, encaissé, reste à encaisser (null si le rôle n'a pas accès à la
    facturation). Calculée par la base avec les droits du membre."""
    return _rpc(sb, membre, "synthese_facturation")


@router.get("/alertes")
def alertes(membre: Membre, sb: SB) -> list[dict[str, Any]]:
    """Ce qui demande l'attention du membre, calculé en direct avec ses droits (critique
    d'abord)."""
    return _rpc(sb, membre, "mes_alertes") or []


@router.get("/comparaison")
def comparaison(
    membre: Membre,
    sb: SB,
    a_debut: Annotated[date, Query()],
    a_fin: Annotated[date, Query()],
    b_debut: Annotated[date, Query()],
    b_fin: Annotated[date, Query()],
) -> dict[str, Any]:
    """Les mêmes indicateurs sur deux périodes (A étudiée, B de référence), calculés par la base
    avec les droits du membre. Deux ans au plus par période, la fin après le début."""
    for debut, fin in ((a_debut, a_fin), (b_debut, b_fin)):
        if fin < debut or (fin - debut).days > 730:
            raise HTTPException(status.HTTP_400_BAD_REQUEST, PERIODES_INVALIDES)
    return _rpc(
        sb,
        membre,
        "comparer_periodes",
        {
            "a_debut": a_debut.isoformat(),
            "a_fin": a_fin.isoformat(),
            "b_debut": b_debut.isoformat(),
            "b_fin": b_fin.isoformat(),
        },
    )


@router.get("/projection")
def projection(membre: Membre, sb: SB) -> dict[str, Any]:
    """Projection du mois, du trimestre et de l'année (réalisé, rythme, pipeline pondéré) et
    références historiques pour les simulations, calculées par la base avec les droits du membre."""
    return _rpc(sb, membre, "projection_ventes")


@router.get("/tableau-de-bord")
def tableau_de_bord(membre: Membre, sb: SB) -> TableauDeBord:
    return TableauDeBord(**_rpc(sb, membre, "mon_tableau_de_bord"))
