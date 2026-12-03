"""Conversations avec TRIX. Chaque membre ne voit que les siennes (filtré par la base)."""

from datetime import datetime
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, ConfigDict, Field

from app.agent.service import ActionRefusee
from app.agent.trix import CHAMPS_CONVERSATION, TITRE_PAR_DEFAUT, discuter
from app.core.auth import MembreConnecte, membre_connecte
from app.core.erreurs import ROLE_INSUFFISANT, http_depuis_base
from app.core.supabase import ErreurBase, Supabase, get_supabase
from app.ia.modele import ModeleIA, get_modele

router = APIRouter(prefix="/trix/conversations", tags=["TRIX : conversations"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]


class NouvelleConversation(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    espace: str = Field(pattern=r"^[a-z_]{1,40}$")
    titre: str = Field(default=TITRE_PAR_DEFAUT, min_length=1, max_length=120)


class NouveauMessage(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    texte: str = Field(min_length=1, max_length=4000)


class ConversationVue(BaseModel):
    id: UUID
    space_id: str
    title: str
    external_content_read: bool
    archived_at: datetime | None
    created_at: datetime
    updated_at: datetime


class MessageVue(BaseModel):
    id: int
    role: Literal["membre", "trix", "outil"]
    content: str
    tool_name: str | None
    action_id: UUID | None
    external: bool
    suspicious: bool
    created_at: datetime


class ActionResume(BaseModel):
    id: UUID
    outil: str
    niveau: str
    statut: str
    resume: str


class ReponseTrix(BaseModel):
    reponse: str
    actions: list[ActionResume]
    alerte_manipulation: bool
    souvenirs: list[str]


def _http(exc: ActionRefusee) -> HTTPException:
    return HTTPException(exc.statut_http, exc.message)


@router.post("", status_code=status.HTTP_201_CREATED)
def creer(corps: NouvelleConversation, membre: Membre, sb: SB) -> ConversationVue:
    """TRIX travaille dans un espace : le membre doit au moins pouvoir le consulter."""
    try:
        acces = sb.as_user(membre.jeton).rpc("mon_acces", {"p_espace": corps.espace})
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    if acces not in ("lecture", "limite", "total"):
        raise HTTPException(status.HTTP_403_FORBIDDEN, ROLE_INSUFFISANT)
    ligne = sb.system.insert(
        "conversations",
        {"member_id": membre.id, "space_id": corps.espace, "title": corps.titre},
    )[0]
    return ConversationVue(**ligne)


@router.get("")
def lister(membre: Membre, sb: SB, archivees: bool = False) -> list[ConversationVue]:
    params = {"select": CHAMPS_CONVERSATION, "order": "updated_at.desc", "limit": "100"}
    params["archived_at"] = "not.is.null" if archivees else "is.null"
    try:
        lignes = sb.as_user(membre.jeton).select("conversations", params)
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return [ConversationVue(**ligne) for ligne in lignes]


@router.get("/{ident}/messages")
def messages(ident: UUID, membre: Membre, sb: SB) -> list[MessageVue]:
    try:
        lignes = sb.as_user(membre.jeton).select(
            "conversation_messages",
            {
                "select": ",".join(MessageVue.model_fields),
                "conversation_id": f"eq.{ident}",
                "order": "id",
                "limit": "500",
            },
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    return [MessageVue(**ligne) for ligne in lignes]


@router.post("/{ident}/messages")
def envoyer(
    ident: UUID,
    corps: NouveauMessage,
    membre: Membre,
    sb: SB,
    modele: Annotated[ModeleIA, Depends(get_modele)],
) -> ReponseTrix:
    """Écrire à TRIX. Il répond, et propose des actions qui suivent toutes les règles."""
    try:
        resultat = discuter(sb, modele, membre, str(ident), corps.texte)
    except ActionRefusee as exc:
        raise _http(exc) from None
    return ReponseTrix(
        reponse=resultat.reponse,
        actions=[ActionResume(**a) for a in resultat.actions],
        alerte_manipulation=resultat.alerte_manipulation,
        souvenirs=resultat.souvenirs,
    )


@router.post("/{ident}/archiver")
def archiver(ident: UUID, membre: Membre, sb: SB) -> ConversationVue:
    """Archiver (jamais supprimer). Seul le propriétaire peut le faire."""
    lignes = sb.as_user(membre.jeton).select("conversations", {"select": "id", "id": f"eq.{ident}"})
    if not lignes:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Conversation introuvable.")
    maj: list[dict[str, Any]] = sb.system.update(
        "conversations",
        {"id": f"eq.{ident}", "select": CHAMPS_CONVERSATION},
        {"archived_at": datetime.now().astimezone().isoformat()},
    )
    return ConversationVue(**maj[0])
