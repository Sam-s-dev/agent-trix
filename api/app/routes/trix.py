"""Actions de TRIX, approbations, notifications, journal, pause et réglages.

Les décisions passent par des fonctions de la base appelées avec le jeton du membre : c'est la
base qui vérifie le droit d'approuver, la règle des quatre yeux, l'expiration et la pause.
"""

import json
from datetime import datetime
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, Header, HTTPException, Query, status
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from app.agent.service import (
    CHAMPS_ACTION,
    ActionRefusee,
    executer_action,
    extraire_destinataires,
    proposer_action,
)
from app.core.auth import MembreConnecte, membre_connecte
from app.core.erreurs import http_depuis_base
from app.core.supabase import ErreurBase, Supabase, get_supabase

router = APIRouter(tags=["TRIX et approbations"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]
Limite = Annotated[int, Query(ge=1, le=200)]
Decalage = Annotated[int, Query(ge=0, le=1_000_000)]

TAILLE_MAX_CONTENU = 100_000  # octets


def _contenu_raisonnable(valeur: dict[str, Any]) -> dict[str, Any]:
    if len(json.dumps(valeur, ensure_ascii=False).encode("utf-8")) > TAILLE_MAX_CONTENU:
        raise ValueError("Contenu trop volumineux.")
    return valeur


# ------------------------------------------------------------------------------- modèles
class ActionProposition(BaseModel):
    """Seuls ces champs viennent du client. Destinataires, texte analysé et niveau sont
    déduits par le serveur."""

    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    outil: str = Field(pattern=r"^[A-Za-z0-9_.]{1,100}$")
    espace: str = Field(pattern=r"^[a-z_]{1,40}$")
    resume: str = Field(min_length=1, max_length=300)
    raison: str = Field(default="", max_length=1000)
    contenu: dict[str, Any]

    @field_validator("contenu")
    @classmethod
    def _taille(cls, valeur: dict[str, Any]) -> dict[str, Any]:
        return _contenu_raisonnable(valeur)


class ActionVue(BaseModel):
    id: UUID
    requested_by: UUID
    tool: str
    space_id: str
    summary: str
    reason: str
    payload: dict[str, Any]
    payload_hash: str
    level: Literal["petit", "moyen", "grand", "interdit"]
    level_reasons: list[str]
    status: str
    recipients: list[str]
    external_trigger: bool
    execute_after: datetime | None
    expires_at: datetime | None
    decided_by: UUID | None
    decided_at: datetime | None
    decision_comment: str | None
    attempts: int
    executed_at: datetime | None
    error: str | None
    created_at: datetime
    updated_at: datetime


class Decision(BaseModel):
    model_config = ConfigDict(extra="forbid")
    commentaire: str | None = Field(default=None, max_length=1000)


class Approbation(Decision):
    # « Modifier » : l'approbateur corrige le contenu ; c'est ce contenu final qui est approuvé.
    contenu_modifie: dict[str, Any] | None = None

    @model_validator(mode="after")
    def _taille(self):
        if self.contenu_modifie is not None:
            _contenu_raisonnable(self.contenu_modifie)
        return self


def _action(sb: Supabase, ident: UUID | str, jeton: str | None = None) -> ActionVue:
    client = sb.as_user(jeton) if jeton else sb.system
    lignes = client.select("agent_actions", {"select": CHAMPS_ACTION, "id": f"eq.{ident}"})
    if not lignes:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Action introuvable.")
    return ActionVue(**lignes[0])


# ------------------------------------------------------------------------------- actions
@router.post("/trix/actions", status_code=status.HTTP_201_CREATED)
def proposer(
    corps: ActionProposition,
    membre: Membre,
    sb: SB,
    idempotency_key: Annotated[str, Header(min_length=8, max_length=200)],
) -> ActionVue:
    """Demander une action à TRIX. Le serveur la classe ; elle part seule, après un délai, ou
    après approbation selon son niveau. Rejouer la même clé d'idempotence ne la rejoue pas."""
    try:
        action, _ = proposer_action(
            sb,
            membre,
            outil=corps.outil,
            espace=corps.espace,
            resume=corps.resume,
            raison=corps.raison,
            payload=corps.contenu,
            idempotency_key=idempotency_key,
        )
    except ActionRefusee as exc:
        raise HTTPException(exc.statut_http, exc.message) from None
    return ActionVue(**action)


@router.get("/trix/actions")
def lister_actions(
    membre: Membre,
    sb: SB,
    statut: str | None = Query(default=None, pattern=r"^[a-z_]{1,20}$"),
    limite: Limite = 50,
    decalage: Decalage = 0,
) -> list[ActionVue]:
    """Mes demandes et celles que je peux approuver (filtré par la base)."""
    params = {
        "select": CHAMPS_ACTION,
        "order": "created_at.desc",
        "limit": str(limite),
        "offset": str(decalage),
    }
    if statut:
        params["status"] = f"eq.{statut}"
    try:
        lignes = sb.as_user(membre.jeton).select("agent_actions", params)
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return [ActionVue(**ligne) for ligne in lignes]


@router.post("/trix/actions/{ident}/annuler")
def annuler(ident: UUID, membre: Membre, sb: SB) -> ActionVue:
    try:
        sb.as_user(membre.jeton).rpc("annuler_action", {"p_action_id": str(ident)})
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return _action(sb, ident, membre.jeton)


# ------------------------------------------------------------------------------- approbations
@router.get("/approbations")
def approbations_en_attente(membre: Membre, sb: SB, limite: Limite = 50) -> list[ActionVue]:
    """Les demandes « grandes » qui attendent une décision, que je peux voir."""
    try:
        lignes = sb.as_user(membre.jeton).select(
            "agent_actions",
            {
                "select": CHAMPS_ACTION,
                "status": "eq.en_attente",
                "order": "created_at",
                "limit": str(limite),
            },
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return [ActionVue(**ligne) for ligne in lignes]


@router.post("/approbations/{ident}/approuver")
def approuver(ident: UUID, corps: Approbation, membre: Membre, sb: SB) -> ActionVue:
    try:
        if corps.contenu_modifie is not None:
            actuelle = _action(sb, ident, membre.jeton)
            if extraire_destinataires(actuelle.tool, corps.contenu_modifie) != actuelle.recipients:
                raise ActionRefusee(
                    "Les destinataires ne peuvent pas être modifiés : refusez et demandez une "
                    "nouvelle action.",
                    422,
                )
        resultat = sb.as_user(membre.jeton).rpc(
            "decider_action",
            {
                "p_action_id": str(ident),
                "p_decision": "approuver",
                "p_commentaire": corps.commentaire,
                "p_payload_modifie": corps.contenu_modifie,
            },
        )
    except ActionRefusee as exc:
        raise HTTPException(exc.statut_http, exc.message) from None
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    if resultat == "expiree":
        raise HTTPException(
            status.HTTP_409_CONFLICT, "Cette demande a expiré après 24 heures. Rien n'a été envoyé."
        )
    executer_action(sb, str(ident))  # la base revérifie tout (pause, empreinte, droits)
    return _action(sb, ident, membre.jeton)


@router.post("/approbations/{ident}/refuser")
def refuser(ident: UUID, corps: Decision, membre: Membre, sb: SB) -> ActionVue:
    try:
        sb.as_user(membre.jeton).rpc(
            "decider_action",
            {
                "p_action_id": str(ident),
                "p_decision": "refuser",
                "p_commentaire": corps.commentaire,
            },
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return _action(sb, ident, membre.jeton)


# ------------------------------------------------------------------------------- notifications
class NotificationVue(BaseModel):
    id: UUID
    level: Literal["info", "a_valider", "urgent", "erreur"]
    title: str
    body: str
    action_id: UUID | None
    created_at: datetime
    read_at: datetime | None


@router.get("/notifications")
def notifications(
    membre: Membre, sb: SB, non_lues: bool = False, limite: Limite = 50
) -> list[NotificationVue]:
    params = {
        "select": ",".join(NotificationVue.model_fields),
        "order": "created_at.desc",
        "limit": str(limite),
    }
    if non_lues:
        params["read_at"] = "is.null"
    try:
        lignes = sb.as_user(membre.jeton).select("notifications", params)
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return [NotificationVue(**ligne) for ligne in lignes]


@router.post("/notifications/tout-lire")
def tout_lire(membre: Membre, sb: SB) -> dict[str, int]:
    """Marque toutes MES notifications non lues comme lues (la base filtre au membre)."""
    try:
        lignes = sb.as_user(membre.jeton).update(
            "notifications",
            {"read_at": "is.null", "select": "id"},
            {"read_at": datetime.now().astimezone().isoformat()},
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return {"marquees": len(lignes)}


@router.post("/notifications/{ident}/lue")
def marquer_lue(ident: UUID, membre: Membre, sb: SB) -> NotificationVue:
    try:
        lignes = sb.as_user(membre.jeton).update(
            "notifications",
            {"id": f"eq.{ident}", "select": ",".join(NotificationVue.model_fields)},
            {"read_at": datetime.now().astimezone().isoformat()},
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    if not lignes:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Notification introuvable.")
    return NotificationVue(**lignes[0])


# ------------------------------------------------------------------------------- journal
class LigneJournal(BaseModel):
    id: int
    occurred_at: datetime
    actor_type: str
    actor_id: UUID | None
    action: str
    table_name: str | None
    record_id: str | None
    details: dict[str, Any]
    hash: str


class VerificationJournal(BaseModel):
    valide: bool
    lignes: int
    premiere_rupture: int | None


@router.get("/journal")
def journal(
    membre: Membre,
    sb: SB,
    table: str | None = Query(default=None, pattern=r"^[a-z_]{1,60}$"),
    element: str | None = Query(default=None, pattern=r"^[A-Za-z0-9_:-]{1,100}$"),
    limite: Limite = 100,
    decalage: Decalage = 0,
) -> list[LigneJournal]:
    params = {
        "select": ",".join(LigneJournal.model_fields),
        "order": "id.desc",
        "limit": str(limite),
        "offset": str(decalage),
    }
    if table:
        params["table_name"] = f"eq.{table}"
    if element:
        params["record_id"] = f"eq.{element}"
    try:
        lignes = sb.as_user(membre.jeton).select("audit_log", params)
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return [LigneJournal(**ligne) for ligne in lignes]


@router.get("/journal/verifier")
def verifier_journal(membre: Membre, sb: SB) -> VerificationJournal:
    """Recalcule toute la chaîne d'empreintes : toute modification du journal est détectée."""
    try:
        resultat = sb.as_user(membre.jeton).rpc("verifier_journal", {})
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return VerificationJournal(**resultat[0])


# ------------------------------------------------------------------------------- pause, réglages
class Reglages(BaseModel):
    paused: bool
    paused_at: datetime | None
    delai_moyen_secondes: int
    plafond_moyen_membre_heure: int
    plafond_moyen_global_heure: int
    max_destinataires_moyen: int
    rappel_approbation_heures: int
    escalade_approbation_heures: int
    expiration_approbation_heures: int
    ia_messages_membre_heure: int
    resume_quotidien_heure: int
    relance_jours: int
    surveillance_mails: bool
    remise_max_pct: float


class ReglagesModification(BaseModel):
    model_config = ConfigDict(extra="forbid")
    delai_moyen_secondes: int | None = Field(default=None, ge=60, le=86_400)
    plafond_moyen_membre_heure: int | None = Field(default=None, ge=0, le=1000)
    plafond_moyen_global_heure: int | None = Field(default=None, ge=0, le=10_000)
    max_destinataires_moyen: int | None = Field(default=None, ge=1, le=100)
    rappel_approbation_heures: int | None = Field(default=None, ge=1, le=23)
    escalade_approbation_heures: int | None = Field(default=None, ge=1, le=23)
    expiration_approbation_heures: int | None = Field(default=None, ge=1, le=24)
    ia_messages_membre_heure: int | None = Field(default=None, ge=0, le=1000)
    # Heure du résumé du matin (heure de Conakry = GMT), jours avant de signaler une relance.
    resume_quotidien_heure: int | None = Field(default=None, ge=0, le=23)
    relance_jours: int | None = Field(default=None, ge=1, le=90)
    surveillance_mails: bool | None = None
    # Plafond des remises qu'un devis peut accorder (en %).
    remise_max_pct: float | None = Field(default=None, ge=0, le=50)


class Pause(BaseModel):
    model_config = ConfigDict(extra="forbid")
    pause: bool


_CHAMPS_REGLAGES = ",".join(Reglages.model_fields)


@router.get("/admin/trix/reglages")
def lire_reglages(membre: Membre, sb: SB) -> Reglages:
    lignes = sb.as_user(membre.jeton).select("agent_settings", {"select": _CHAMPS_REGLAGES})
    if not lignes:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    return Reglages(**lignes[0])


@router.patch("/admin/trix/reglages")
def modifier_reglages(corps: ReglagesModification, membre: Membre, sb: SB) -> Reglages:
    valeurs = corps.model_dump(exclude_none=True)
    if not valeurs:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Aucune modification indiquée.")
    try:
        lignes = sb.as_user(membre.jeton).update(
            "agent_settings", {"id": "eq.1", "select": _CHAMPS_REGLAGES}, valeurs
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    if not lignes:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    return Reglages(**lignes[0])


@router.post("/admin/trix/pause")
def mettre_en_pause(corps: Pause, membre: Membre, sb: SB) -> Reglages:
    """Le bouton pause : effet immédiat, vérifié par la base avant chaque exécution."""
    try:
        sb.as_user(membre.jeton).rpc("definir_pause", {"p_pause": corps.pause})
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return lire_reglages(membre, sb)
