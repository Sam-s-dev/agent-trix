"""Prospection › Import et qualification, Score des prospects.

Import d'une liste de prospects (fichier CSV/Excel ou lignes collées) : le serveur lit le fichier,
propose la correspondance des colonnes, puis la base vérifie chaque ligne (nom, e-mail, téléphone
normalisé, doublons) en simulation avant l'import réel. Chaque import est tracé et peut être
annulé (archivage, jamais de suppression). Qualification BANT des prospects ensuite.
Tout passe par le jeton du membre : la RLS décide (un commercial : ses propres prospects).
"""

from datetime import date
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, UploadFile, status
from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.core.auth import MembreConnecte, membre_connecte
from app.core.erreurs import http_depuis_base
from app.core.supabase import ErreurBase, Supabase, get_supabase
from app.prospection_fichiers import (
    LIGNES_MAX,
    TAILLE_MAX,
    FichierInvalide,
    correspondance,
    lire_fichier,
    lire_texte,
)

router = APIRouter(prefix="/prospection", tags=["prospection"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]
Bant = Literal["oui", "non", "inconnu"]

# Messages écrits par nos fonctions (paramètres refusés) : sûrs à montrer.
_MESSAGES_PARAMETRES = {
    "Aucune ligne à importer.",
    "Au plus 2 000 lignes par import.",
    "Indiquez comment le consentement a été obtenu.",
}


def _erreur(err: ErreurBase) -> HTTPException:
    if err.code == "P0001":
        return HTTPException(status.HTTP_409_CONFLICT, err.message)
    if err.code == "22023":
        message = err.message if err.message in _MESSAGES_PARAMETRES else "Paramètre invalide."
        return HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, message)
    return http_depuis_base(err)


def _rpc(membre: MembreConnecte, sb: Supabase, fonction: str, arguments: dict[str, Any]) -> Any:
    try:
        return sb.as_user(membre.jeton).rpc(fonction, arguments)
    except ErreurBase as err:
        raise _erreur(err) from None


# ------------------------------------------------------------------------------- import
@router.post("/import/analyser")
async def analyser(
    membre: Membre,
    fichier: Annotated[UploadFile | None, File()] = None,
    texte: Annotated[str | None, Form(max_length=TAILLE_MAX)] = None,
) -> dict[str, Any]:
    """Lit le fichier (ou le texte collé) et propose la correspondance des colonnes. Rien n'est
    enregistré. Le membre doit pouvoir importer (vérifié ensuite par la base à l'import)."""
    del membre  # authentification exigée ; les droits d'écriture sont vérifiés par la base
    try:
        if fichier is not None:
            contenu = await fichier.read(TAILLE_MAX + 1)
            await fichier.close()
            entetes, lignes = lire_fichier(fichier.filename or "", contenu)
        elif texte:
            entetes, lignes = lire_texte(texte)
        else:
            raise FichierInvalide("Déposez un fichier ou collez des lignes.")
    except FichierInvalide as err:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, str(err)) from None
    return {"colonnes": entetes, "lignes": lignes, "correspondance": correspondance(entetes)}


class LigneProspect(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    full_name: str = Field(default="", max_length=500)
    company: str = Field(default="", max_length=500)
    job_title: str = Field(default="", max_length=500)
    email: str = Field(default="", max_length=500)
    phone: str = Field(default="", max_length=500)
    whatsapp: str = Field(default="", max_length=500)
    city: str = Field(default="", max_length=500)
    sector: str = Field(default="", max_length=500)
    source: str = Field(default="", max_length=500)
    notes: str = Field(default="", max_length=5000)


class Import(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    fichier: str = Field(min_length=1, max_length=200)
    origine: Literal["fichier", "collage"]
    lignes: list[LigneProspect] = Field(min_length=1, max_length=LIGNES_MAX)
    consentement: Literal["inconnu", "oui", "non"] = "inconnu"
    consent_source: str | None = Field(default=None, max_length=200)
    simulation: bool = True

    @model_validator(mode="after")
    def _consentement_justifie(self):
        if self.consentement == "oui" and not self.consent_source:
            raise ValueError("Indiquez comment le consentement a été obtenu.")
        return self


@router.post("/import")
def importer(corps: Import, membre: Membre, sb: SB) -> dict[str, Any]:
    """Vérifie (simulation) ou importe les prospects ; la base contrôle chaque ligne."""
    return _rpc(
        membre,
        sb,
        "importer_prospects",
        {
            "p_fichier": corps.fichier,
            "p_origine": corps.origine,
            "p_lignes": [ligne.model_dump() for ligne in corps.lignes],
            "p_consentement": corps.consentement,
            "p_consent_source": corps.consent_source,
            "p_simulation": corps.simulation,
        },
    )


@router.post("/imports/{ident}/annuler")
def annuler(ident: UUID, membre: Membre, sb: SB) -> dict[str, Any]:
    """Annule un import : ses prospects pas encore qualifiés sont archivés (jamais supprimés)."""
    return _rpc(membre, sb, "annuler_import", {"p_id": str(ident)})


# ------------------------------------------------------------------------------- qualification
@router.get("/qualification")
def qualification(
    membre: Membre,
    sb: SB,
    filtre: Literal[
        "a_qualifier", "a_recontacter", "qualifie", "non_qualifie", "tous"
    ] = "a_qualifier",
    import_id: Annotated[UUID | None, Query(alias="import")] = None,
    q: Annotated[str | None, Query(max_length=80)] = None,
    limite: Annotated[int, Query(ge=1, le=200)] = 50,
    decalage: Annotated[int, Query(ge=0, le=100_000)] = 0,
) -> dict[str, Any]:
    """File des prospects à qualifier (RLS), compteurs et derniers imports."""
    return _rpc(
        membre,
        sb,
        "qualification_prospects",
        {
            "p_filtre": filtre,
            "p_import": str(import_id) if import_id else None,
            "p_recherche": q,
            "p_limite": limite,
            "p_decalage": decalage,
        },
    )


class Qualification(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    resultat: Literal["qualifie", "a_recontacter", "non_qualifie"]
    budget: Bant
    decideur: Bant
    besoin: Bant
    delai: Bant
    produit_vise: str | None = Field(default=None, pattern=r"^[a-z_]{1,40}$")
    recontacter_le: date | None = None
    motif: str | None = Field(default=None, max_length=300)
    creer_opportunite: bool = False
    montant_gnf: int = Field(default=0, ge=0, le=1_000_000_000_000)


@router.post("/prospects/{ident}/qualifier")
def qualifier(ident: UUID, corps: Qualification, membre: Membre, sb: SB) -> dict[str, Any]:
    """Enregistre la grille BANT et le résultat ; la base écrit l'activité et crée
    l'opportunité si on le demande."""
    return _rpc(
        membre,
        sb,
        "qualifier_prospect",
        {
            "p_contact": str(ident),
            "p_resultat": corps.resultat,
            "p_budget": corps.budget,
            "p_decideur": corps.decideur,
            "p_besoin": corps.besoin,
            "p_delai": corps.delai,
            "p_produit": corps.produit_vise,
            "p_recontacter_le": corps.recontacter_le.isoformat() if corps.recontacter_le else None,
            "p_motif": corps.motif,
            "p_creer_opportunite": corps.creer_opportunite,
            "p_montant": corps.montant_gnf,
        },
    )


# ------------------------------------------------------------------------------- score
@router.get("/scores")
def scores(
    membre: Membre,
    sb: SB,
    temperature: Literal["tous", "chaud", "tiede", "froid", "en_baisse"] = "tous",
    responsable: UUID | None = None,
    q: Annotated[str | None, Query(max_length=80)] = None,
    tri: Literal["score", "variation", "nom", "fraicheur"] = "score",
    limite: Annotated[int, Query(ge=1, le=200)] = 50,
    decalage: Annotated[int, Query(ge=0, le=100_000)] = 0,
) -> dict[str, Any]:
    """Score sur 100 de chaque prospect visible, calculé et expliqué par la base."""
    return _rpc(
        membre,
        sb,
        "scores_prospects",
        {
            "p_temperature": temperature,
            "p_responsable": str(responsable) if responsable else None,
            "p_recherche": q,
            "p_tri": tri,
            "p_limite": limite,
            "p_decalage": decalage,
        },
    )


class ReglagesScore(BaseModel):
    model_config = ConfigDict(extra="forbid")
    poids_profil: int = Field(ge=0, le=100)
    poids_bant: int = Field(ge=0, le=100)
    poids_engagement: int = Field(ge=0, le=100)
    poids_fraicheur: int = Field(ge=0, le=100)
    seuil_chaud: int = Field(ge=1, le=100)
    seuil_tiede: int = Field(ge=0, le=99)
    fraicheur_jours: int = Field(ge=14, le=365)
    baisse_points: int = Field(ge=1, le=50)


@router.put("/scores/reglages")
def regler_score(corps: ReglagesScore, membre: Membre, sb: SB) -> dict[str, Any]:
    """Nouveaux poids et seuils (accès total au sous-espace ; journalisé par la base)."""
    return _rpc(membre, sb, "regler_score", {f"p_{k}": v for k, v in corps.model_dump().items()})
