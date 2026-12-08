"""Skills de TRIX : écrire une procédure et ses fichiers, l'approuver (quatre yeux), archiver.

Tout passe par le jeton du membre : la base décide (droit « total » sur « Skills de TRIX »).
Un skill est du texte : aucun code n'est exécuté. Toute modification de la procédure ou d'un
fichier remet le skill en brouillon ; TRIX n'utilise qu'un skill approuvé et intact.
TRIX lui-même n'a aucun moyen de créer ou de modifier un skill.
"""

from datetime import UTC, datetime
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.core.auth import MembreConnecte, membre_connecte
from app.core.erreurs import http_depuis_base
from app.core.supabase import ErreurBase, RestClient, Supabase, get_supabase

router = APIRouter(prefix="/skills", tags=["skills de TRIX"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]

CHAMPS_SKILL = (
    "id,slug,name,description,procedure,espaces,status,created_by,approved_by,approved_at,"
    "created_at,updated_at,archived_at"
)
CHAMPS_FICHIER = "id,skill_id,nom,genre,contenu,updated_at,archived_at"
MESSAGES = {
    "Vous ne pouvez pas approuver votre propre skill : une autre personne doit le relire.": (
        status.HTTP_403_FORBIDDEN
    ),
    "Ce skill est archivé.": status.HTTP_409_CONFLICT,
    "Skill introuvable.": status.HTTP_404_NOT_FOUND,
}
EspaceId = Annotated[str, Field(pattern=r"^[a-z_]{1,40}$")]
Genre = Literal["reference", "gabarit", "exemple"]


class _Base(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class _Modification(_Base):
    @model_validator(mode="after")
    def _au_moins_un_champ(self):
        if not self.model_fields_set:
            raise ValueError("Aucune modification indiquée.")
        return self


class SkillCreation(_Base):
    slug: str = Field(pattern=r"^[a-z][a-z0-9_]{2,59}$")
    name: str = Field(min_length=1, max_length=120)
    description: str = Field(min_length=1, max_length=500)
    procedure: str = Field(min_length=1, max_length=20000)
    espaces: list[EspaceId] = Field(default_factory=list, max_length=13)


class SkillModification(_Modification):
    name: str | None = Field(default=None, min_length=1, max_length=120)
    description: str | None = Field(default=None, min_length=1, max_length=500)
    procedure: str | None = Field(default=None, min_length=1, max_length=20000)
    espaces: list[EspaceId] | None = Field(default=None, max_length=13)


class FichierCreation(_Base):
    nom: str = Field(pattern=r"^[\w][\w .'-]{0,79}$")
    genre: Genre
    contenu: str = Field(min_length=1, max_length=30000)


class FichierModification(_Modification):
    nom: str | None = Field(default=None, pattern=r"^[\w][\w .'-]{0,79}$")
    genre: Genre | None = None
    contenu: str | None = Field(default=None, min_length=1, max_length=30000)


class FichierVue(BaseModel):
    id: UUID
    skill_id: UUID
    nom: str
    genre: Genre
    contenu: str
    updated_at: datetime
    archived_at: datetime | None


class SkillVue(BaseModel):
    id: UUID
    slug: str
    name: str
    description: str
    procedure: str
    espaces: list[str]
    status: Literal["brouillon", "approuve"]
    created_by: UUID | None
    approved_by: UUID | None
    approved_at: datetime | None
    created_at: datetime
    updated_at: datetime
    archived_at: datetime | None
    fichiers: list[FichierVue] = []


def _erreur(err: ErreurBase) -> HTTPException:
    if err.message in MESSAGES:
        return HTTPException(MESSAGES[err.message], err.message)
    if err.code == "23514":
        return HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Skill invalide.")
    return http_depuis_base(err, "Ce nom est déjà utilisé.")


def _db(membre: MembreConnecte, sb: Supabase) -> RestClient:
    return sb.as_user(membre.jeton)


def _skills(db: RestClient, params: dict[str, str]) -> list[SkillVue]:
    try:
        skills = db.select("trix_skills", {"select": CHAMPS_SKILL, "order": "name", **params})
        if not skills:
            return []
        fichiers = db.select(
            "trix_skill_fichiers",
            {
                "select": CHAMPS_FICHIER,
                "skill_id": f"in.({','.join(s['id'] for s in skills)})",
                "archived_at": "is.null",
                "order": "nom",
            },
        )
    except ErreurBase as err:
        raise _erreur(err) from None
    par_skill: dict[str, list[FichierVue]] = {}
    for f in fichiers:
        par_skill.setdefault(f["skill_id"], []).append(FichierVue(**f))
    return [SkillVue(**s, fichiers=par_skill.get(s["id"], [])) for s in skills]


def _un(db: RestClient, ident: UUID) -> SkillVue:
    trouves = _skills(db, {"id": f"eq.{ident}"})
    if not trouves:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Skill introuvable.")
    return trouves[0]


def _maj(db: RestClient, table: str, ident: UUID, valeurs: dict) -> dict:
    try:
        lignes = db.update(table, {"id": f"eq.{ident}", "select": "id"}, valeurs)
    except ErreurBase as err:
        raise _erreur(err) from None
    if not lignes:
        raise HTTPException(
            status.HTTP_404_NOT_FOUND,
            "Élément introuvable, ou votre rôle ne permet pas cette action.",
        )
    return lignes[0]


@router.get("")
def lister(membre: Membre, sb: SB, archives: bool = False) -> list[SkillVue]:
    return _skills(_db(membre, sb), {"archived_at": "not.is.null" if archives else "is.null"})


@router.post("", status_code=status.HTTP_201_CREATED)
def creer(corps: SkillCreation, membre: Membre, sb: SB) -> SkillVue:
    db = _db(membre, sb)
    try:
        lignes = db.insert("trix_skills", corps.model_dump())
    except ErreurBase as err:
        raise _erreur(err) from None
    return _un(db, lignes[0]["id"])


@router.patch("/{ident}")
def modifier(ident: UUID, corps: SkillModification, membre: Membre, sb: SB) -> SkillVue:
    """Modifier un skill approuvé le remet en brouillon (à faire relire)."""
    db = _db(membre, sb)
    _maj(db, "trix_skills", ident, corps.model_dump(exclude_unset=True))
    return _un(db, ident)


@router.post("/{ident}/approuver")
def approuver(ident: UUID, membre: Membre, sb: SB) -> SkillVue:
    db = _db(membre, sb)
    try:
        db.rpc("approuver_skill", {"p_skill_id": str(ident)})
    except ErreurBase as err:
        raise _erreur(err) from None
    return _un(db, ident)


@router.post("/{ident}/archiver")
def archiver(ident: UUID, membre: Membre, sb: SB) -> SkillVue:
    db = _db(membre, sb)
    _maj(db, "trix_skills", ident, {"archived_at": datetime.now(UTC).isoformat()})
    return _un(db, ident)


@router.post("/{ident}/restaurer")
def restaurer(ident: UUID, membre: Membre, sb: SB) -> SkillVue:
    """Un skill restauré revient en brouillon : il doit être réapprouvé."""
    db = _db(membre, sb)
    _maj(db, "trix_skills", ident, {"archived_at": None})
    return _un(db, ident)


@router.post("/{ident}/fichiers", status_code=status.HTTP_201_CREATED)
def ajouter_fichier(ident: UUID, corps: FichierCreation, membre: Membre, sb: SB) -> SkillVue:
    db = _db(membre, sb)
    try:
        db.insert("trix_skill_fichiers", {"skill_id": str(ident), **corps.model_dump()})
    except ErreurBase as err:
        raise _erreur(err) from None
    return _un(db, ident)


@router.patch("/fichiers/{ident}")
def modifier_fichier(ident: UUID, corps: FichierModification, membre: Membre, sb: SB) -> SkillVue:
    db = _db(membre, sb)
    _maj(db, "trix_skill_fichiers", ident, corps.model_dump(exclude_unset=True))
    return _un(db, _skill_du_fichier(db, ident))


@router.post("/fichiers/{ident}/archiver")
def archiver_fichier(ident: UUID, membre: Membre, sb: SB) -> SkillVue:
    db = _db(membre, sb)
    _maj(db, "trix_skill_fichiers", ident, {"archived_at": datetime.now(UTC).isoformat()})
    return _un(db, _skill_du_fichier(db, ident))


def _skill_du_fichier(db: RestClient, ident: UUID) -> UUID:
    lignes = db.select("trix_skill_fichiers", {"select": "skill_id", "id": f"eq.{ident}"})
    return lignes[0]["skill_id"]
