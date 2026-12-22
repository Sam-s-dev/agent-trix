"""Espaces Prospection et Ventes/CRM : entreprises, contacts, opportunités, activités, pipeline.

Tout passe par le jeton du membre : la base (RLS) décide de ce qu'il voit et modifie.
Un commercial ne voit que ses contacts et opportunités ; tous voient les entreprises.
Aucune suppression : archivage.
"""

import re
import unicodedata
from datetime import UTC, date, datetime
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Path, Query, status
from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator

from app.catalogue import Echeance, echeancier
from app.core.auth import MembreConnecte, membre_connecte
from app.core.erreurs import http_depuis_base
from app.core.securite import normaliser_email
from app.core.supabase import ErreurBase, RestClient, Supabase, get_supabase

router = APIRouter(prefix="/crm", tags=["CRM"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]

_TEL_RE = re.compile(r"^\+?[0-9]{8,15}$")
_RECHERCHE_RE = re.compile(r"^[\w\s'.@+-]{1,100}$")
DOUBLON_CONTACT = (
    "Un contact avec cet e-mail ou ce téléphone existe déjà (il est peut-être suivi par un "
    "collègue : demandez au responsable commercial)."
)
DOUBLON_ENTREPRISE = "Cette entreprise existe déjà dans cette ville."


# ------------------------------------------------------------------------------- validations
def _telephone(valeur: str | None) -> str | None:
    if valeur is None:
        return None
    tel = re.sub(r"[\s\-().]", "", valeur)
    if not _TEL_RE.match(tel):
        raise ValueError("Numéro invalide (8 à 15 chiffres, indicatif + accepté).")
    return tel


def _email_facultatif(valeur: str | None) -> str | None:
    return None if valeur is None else normaliser_email(valeur)


class _Base(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)


class _Modification(_Base):
    @model_validator(mode="after")
    def _au_moins_un_champ(self):
        if not self.model_fields_set:
            raise ValueError("Aucune modification indiquée.")
        return self


# ------------------------------------------------------------------------------- entreprises
class _EntrepriseChamps(_Base):
    sector: str | None = Field(default=None, max_length=100)
    city: str | None = Field(default=None, max_length=100)
    phone: str | None = Field(default=None, max_length=30)
    email: str | None = Field(default=None, max_length=254)
    website: str | None = Field(default=None, max_length=300)
    notes: str | None = Field(default=None, max_length=5000)
    owner_id: UUID | None = None

    @field_validator("phone")
    @classmethod
    def _tel(cls, valeur: str | None) -> str | None:
        return _telephone(valeur)

    @field_validator("email")
    @classmethod
    def _mail(cls, valeur: str | None) -> str | None:
        return _email_facultatif(valeur)


class EntrepriseCreation(_EntrepriseChamps):
    name: str = Field(min_length=1, max_length=200)


class EntrepriseModification(_EntrepriseChamps, _Modification):
    name: str | None = Field(default=None, min_length=1, max_length=200)


class EntrepriseVue(BaseModel):
    id: UUID
    name: str
    sector: str
    city: str
    phone: str | None
    email: str | None
    website: str | None
    notes: str
    owner_id: UUID
    created_at: datetime
    updated_at: datetime
    archived_at: datetime | None


# ------------------------------------------------------------------------------- contacts
Cycle = Literal["prospect", "client", "ancien_client"]
Consentement = Literal["inconnu", "oui", "non"]


class _ContactChamps(_Base):
    company_id: UUID | None = None
    job_title: str | None = Field(default=None, max_length=100)
    email: str | None = Field(default=None, max_length=254)
    phone: str | None = Field(default=None, max_length=30)
    whatsapp: str | None = Field(default=None, max_length=30)
    city: str | None = Field(default=None, max_length=100)
    lifecycle_stage: Cycle | None = None
    source: str | None = Field(default=None, max_length=100)
    consent: Consentement | None = None
    consent_source: str | None = Field(default=None, max_length=200)
    notes: str | None = Field(default=None, max_length=5000)
    owner_id: UUID | None = None

    @field_validator("phone", "whatsapp")
    @classmethod
    def _tels(cls, valeur: str | None) -> str | None:
        return _telephone(valeur)

    @field_validator("email")
    @classmethod
    def _mail(cls, valeur: str | None) -> str | None:
        return _email_facultatif(valeur)

    @model_validator(mode="after")
    def _consentement_justifie(self):
        if self.consent == "oui" and not self.consent_source:
            raise ValueError("Un consentement « oui » doit indiquer sa source (ex. formulaire).")
        return self


class ContactCreation(_ContactChamps):
    full_name: str = Field(min_length=1, max_length=200)


class ContactModification(_ContactChamps, _Modification):
    full_name: str | None = Field(default=None, min_length=1, max_length=200)


class ContactVue(BaseModel):
    id: UUID
    company_id: UUID | None
    full_name: str
    job_title: str
    email: str | None
    phone: str | None
    whatsapp: str | None
    city: str
    lifecycle_stage: Cycle
    source: str
    consent: Consentement
    consent_source: str | None
    consent_at: datetime | None
    notes: str
    owner_id: UUID
    created_at: datetime
    updated_at: datetime
    archived_at: datetime | None


# ------------------------------------------------------------------------------- opportunités
_ID_RE = r"^[a-z_]{1,40}$"


class _OpportuniteChamps(_Base):
    company_id: UUID | None = None
    contact_id: UUID | None = None
    stage_id: str | None = Field(default=None, pattern=_ID_RE)
    amount_gnf: int | None = Field(default=None, ge=0, le=1_000_000_000_000)
    probability: int | None = Field(default=None, ge=0, le=100)
    expected_close_date: date | None = None
    lost_reason: str | None = Field(default=None, max_length=500)
    notes: str | None = Field(default=None, max_length=5000)
    owner_id: UUID | None = None


class OpportuniteCreation(_OpportuniteChamps):
    title: str = Field(min_length=1, max_length=200)
    product_id: str = Field(pattern=_ID_RE)

    @model_validator(mode="after")
    def _rattachee(self):
        if self.company_id is None and self.contact_id is None:
            raise ValueError("Rattachez l'opportunité à une entreprise ou à un contact.")
        return self


class OpportuniteModification(_OpportuniteChamps, _Modification):
    title: str | None = Field(default=None, min_length=1, max_length=200)
    product_id: str | None = Field(default=None, pattern=_ID_RE)


class OpportuniteVue(BaseModel):
    id: UUID
    title: str
    company_id: UUID | None
    contact_id: UUID | None
    product_id: str
    stage_id: str
    amount_gnf: int
    probability: int | None
    expected_close_date: date | None
    closed_at: datetime | None
    lost_reason: str | None
    notes: str
    owner_id: UUID
    created_at: datetime
    updated_at: datetime
    archived_at: datetime | None


# ------------------------------------------------------------------------------- activités
class ActiviteCreation(_Base):
    type: Literal["appel", "email", "whatsapp", "reunion", "note", "tache"]
    subject: str = Field(min_length=1, max_length=200)
    body: str = Field(default="", max_length=10000)
    occurred_at: datetime | None = None
    company_id: UUID | None = None
    contact_id: UUID | None = None
    deal_id: UUID | None = None

    @model_validator(mode="after")
    def _rattachee(self):
        if not (self.company_id or self.contact_id or self.deal_id):
            raise ValueError(
                "Rattachez l'activité à une entreprise, un contact ou une opportunité."
            )
        return self


class ActiviteVue(BaseModel):
    id: UUID
    type: str
    subject: str
    body: str
    occurred_at: datetime
    company_id: UUID | None
    contact_id: UUID | None
    deal_id: UUID | None
    actor: Literal["membre", "trix"]
    author_id: UUID
    created_at: datetime


# ------------------------------------------------------------------------------- outils
def _db(membre: MembreConnecte, sb: Supabase) -> RestClient:
    return sb.as_user(membre.jeton)


def _champs(modele: type[BaseModel]) -> str:
    return ",".join(modele.model_fields)


def _pagination(limite: int, decalage: int) -> dict[str, str]:
    return {"limit": str(limite), "offset": str(decalage)}


def _recherche(q: str | None) -> str | None:
    if q is None:
        return None
    if not _RECHERCHE_RE.match(q):
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Recherche invalide.")
    return f"ilike.*{q.strip()}*"


def _lister(db: RestClient, table: str, vue: type[BaseModel], params: dict[str, str]):
    try:
        return [vue(**ligne) for ligne in db.select(table, {"select": _champs(vue), **params})]
    except ErreurBase as err:
        raise http_depuis_base(err) from None


def _creer(db: RestClient, table: str, vue: type[BaseModel], corps: BaseModel, doublon: str):
    try:
        lignes = db.insert(table, corps.model_dump(mode="json", exclude_none=True))
    except ErreurBase as err:
        raise http_depuis_base(err, doublon) from None
    if not lignes:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    return vue(**{k: lignes[0][k] for k in vue.model_fields})


def _modifier(
    db: RestClient,
    table: str,
    vue: type[BaseModel],
    ident: UUID | str,
    valeurs: dict[str, Any],
    doublon: str,
    filtres: dict[str, str] | None = None,
):
    try:
        lignes = db.update(
            table, {"id": f"eq.{ident}", "select": _champs(vue), **(filtres or {})}, valeurs
        )
    except ErreurBase as err:
        raise http_depuis_base(err, doublon) from None
    if not lignes:
        raise HTTPException(
            status.HTTP_404_NOT_FOUND,
            "Élément introuvable, ou votre rôle ne permet pas cette action.",
        )
    return vue(**lignes[0])


def _archiver(db: RestClient, table: str, vue: type[BaseModel], ident: UUID | str):
    return _modifier(
        db,
        table,
        vue,
        ident,
        {"archived_at": datetime.now(UTC).isoformat()},
        "",
        {"archived_at": "is.null"},
    )


Limite = Annotated[int, Query(ge=1, le=200)]
Decalage = Annotated[int, Query(ge=0, le=100_000)]


def _filtre_archives(archives: bool) -> dict[str, str]:
    return {} if archives else {"archived_at": "is.null"}


# ------------------------------------------------------------------------------- référentiels
# Gérés par l'administrateur ou toute personne qui en a le droit (décidé par la base) :
# produits → sous-espace « Catalogue », étapes → sous-espace « Opportunités ».
# « Supprimer » = archiver : l'élément n'est plus proposé mais reste dans l'historique.
IdReferentiel = Annotated[str, Path(pattern=_ID_RE)]


def _identifiant(nom: str) -> str:
    """« N'ma Restaurant » → « nma_restaurant »."""
    sans_accents = unicodedata.normalize("NFKD", nom).encode("ascii", "ignore").decode()
    ident = re.sub(r"[^a-z]+", "_", sans_accents.lower().replace("'", "")).strip("_")[:40]
    if not ident:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, "Nom invalide : utilisez des lettres."
        )
    return ident


class ProduitVue(BaseModel):
    id: str
    name: str
    position: int
    archived_at: datetime | None


class ProduitCreation(_Base):
    name: str = Field(min_length=1, max_length=80)
    position: int = Field(default=100, ge=0, le=10_000)


class ProduitModification(_Modification):
    name: str | None = Field(default=None, min_length=1, max_length=80)
    position: int | None = Field(default=None, ge=0, le=10_000)


class EtapeVue(BaseModel):
    id: str
    name: str
    position: int
    default_probability: int
    is_won: bool
    is_lost: bool
    archived_at: datetime | None


class EtapeCreation(_Base):
    name: str = Field(min_length=1, max_length=80)
    position: int = Field(default=100, ge=0, le=10_000)
    default_probability: int = Field(ge=0, le=100)
    is_won: bool = False
    is_lost: bool = False

    @model_validator(mode="after")
    def _pas_les_deux(self):
        if self.is_won and self.is_lost:
            raise ValueError("Une étape ne peut pas être à la fois gagnée et perdue.")
        return self


class EtapeModification(_Modification):
    name: str | None = Field(default=None, min_length=1, max_length=80)
    position: int | None = Field(default=None, ge=0, le=10_000)
    default_probability: int | None = Field(default=None, ge=0, le=100)
    is_won: bool | None = None
    is_lost: bool | None = None


def _restaurer(db: RestClient, table: str, vue: type[BaseModel], ident: str):
    return _modifier(
        db, table, vue, ident, {"archived_at": None}, "", {"archived_at": "not.is.null"}
    )


@router.get("/produits")
def produits(membre: Membre, sb: SB, archives: bool = False) -> list[ProduitVue]:
    return _lister(
        _db(membre, sb),
        "products",
        ProduitVue,
        {"order": "position,name", **_filtre_archives(archives)},
    )


@router.post("/produits", status_code=status.HTTP_201_CREATED)
def creer_produit(corps: ProduitCreation, membre: Membre, sb: SB) -> ProduitVue:
    ligne = {"id": _identifiant(corps.name), **corps.model_dump()}
    try:
        lignes = _db(membre, sb).insert("products", ligne)
    except ErreurBase as err:
        raise http_depuis_base(err, "Un produit porte déjà ce nom.") from None
    return ProduitVue(**lignes[0])


@router.patch("/produits/{ident}")
def modifier_produit(
    ident: IdReferentiel, corps: ProduitModification, membre: Membre, sb: SB
) -> ProduitVue:
    return _modifier(
        _db(membre, sb),
        "products",
        ProduitVue,
        ident,
        corps.model_dump(exclude_unset=True),
        "Un produit porte déjà ce nom.",
    )


@router.post("/produits/{ident}/archiver")
def supprimer_produit(ident: IdReferentiel, membre: Membre, sb: SB) -> ProduitVue:
    return _archiver(_db(membre, sb), "products", ProduitVue, ident)


@router.post("/produits/{ident}/restaurer")
def restaurer_produit(ident: IdReferentiel, membre: Membre, sb: SB) -> ProduitVue:
    return _restaurer(_db(membre, sb), "products", ProduitVue, ident)


@router.get("/etapes")
def etapes(membre: Membre, sb: SB, archives: bool = False) -> list[EtapeVue]:
    return _lister(
        _db(membre, sb),
        "pipeline_stages",
        EtapeVue,
        {"order": "position,name", **_filtre_archives(archives)},
    )


@router.post("/etapes", status_code=status.HTTP_201_CREATED)
def creer_etape(corps: EtapeCreation, membre: Membre, sb: SB) -> EtapeVue:
    ligne = {"id": _identifiant(corps.name), **corps.model_dump()}
    try:
        lignes = _db(membre, sb).insert("pipeline_stages", ligne)
    except ErreurBase as err:
        raise http_depuis_base(err, "Une étape porte déjà ce nom.") from None
    return EtapeVue(**lignes[0])


@router.patch("/etapes/{ident}")
def modifier_etape(
    ident: IdReferentiel, corps: EtapeModification, membre: Membre, sb: SB
) -> EtapeVue:
    return _modifier(
        _db(membre, sb),
        "pipeline_stages",
        EtapeVue,
        ident,
        corps.model_dump(exclude_unset=True),
        "Une étape porte déjà ce nom.",
    )


@router.post("/etapes/{ident}/archiver")
def supprimer_etape(ident: IdReferentiel, membre: Membre, sb: SB) -> EtapeVue:
    return _archiver(_db(membre, sb), "pipeline_stages", EtapeVue, ident)


@router.post("/etapes/{ident}/restaurer")
def restaurer_etape(ident: IdReferentiel, membre: Membre, sb: SB) -> EtapeVue:
    return _restaurer(_db(membre, sb), "pipeline_stages", EtapeVue, ident)


# ------------------------------------------------------------------------------- catalogue
# Fiches produits et formules validées par la direction. Lecture : tout membre actif ;
# modification : droit « total » sur « Catalogue produits et tarifs » (décidé par la base).
# L'échéancier est calculé ici (règle déterministe), jamais par le modèle.
Texte = Annotated[str, Field(max_length=3000)]
Puce = Annotated[str, Field(min_length=1, max_length=400)]


class Objection(_Base):
    objection: str = Field(min_length=1, max_length=300)
    reponse: str = Field(min_length=1, max_length=1500)


class FicheProduitModification(_Modification):
    code: str | None = Field(default=None, pattern=r"^[A-Z]{2,5}$")
    statut: Literal["disponible", "en_lancement"] | None = None
    resume: str | None = Field(default=None, max_length=600)
    clients: Texte | None = None
    probleme: Texte | None = None
    avantages: list[Puce] | None = Field(default=None, max_length=12)
    distinction: Texte | None = None
    hors_ligne: Literal["total", "partiel", "non", "a_verifier"] | None = None
    objections: list[Objection] | None = Field(default=None, max_length=20)
    mise_en_place: Texte | None = None
    a_venir: list[Puce] | None = Field(default=None, max_length=10)
    references_clients: str | None = Field(default=None, max_length=2000)
    references_autorisees: bool | None = None


class FicheProduitVue(BaseModel):
    id: str
    name: str
    position: int
    code: str | None
    statut: str
    resume: str
    clients: str
    probleme: str
    avantages: list[str]
    distinction: str
    hors_ligne: str
    objections: list[dict[str, str]]
    mise_en_place: str
    a_venir: list[str]
    references_clients: str
    references_autorisees: bool
    facture_libelle_client: str
    archived_at: datetime | None


PublicCible = Literal["tous", "entreprise", "particulier"]
Periodicite = Literal["unique", "mois", "an"]
TypeAcompte = Literal["aucun", "pourcentage", "montant"]
PrixGnf = Annotated[int, Field(ge=0, le=100_000_000_000)]
Contenu = Annotated[str, Field(min_length=1, max_length=200)]


class _FormuleChamps(_Base):
    public_cible: PublicCible | None = None
    contenu: list[Contenu] | None = Field(default=None, max_length=15)
    recommandee: bool | None = None
    acompte_type: TypeAcompte | None = None
    acompte_valeur: int | None = Field(default=None, ge=0, le=100_000_000_000)
    acompte_moment: str | None = Field(default=None, max_length=200)
    solde_mois: int | None = Field(default=None, ge=0, le=24)
    position: int | None = Field(default=None, ge=0, le=10_000)


class FormuleCreation(_FormuleChamps):
    name: str = Field(min_length=1, max_length=80)
    prix_gnf: PrixGnf
    periodicite: Periodicite


class FormuleModification(_FormuleChamps, _Modification):
    name: str | None = Field(default=None, min_length=1, max_length=80)
    prix_gnf: PrixGnf | None = None
    periodicite: Periodicite | None = None


class FormuleVue(BaseModel):
    id: UUID
    product_id: str
    name: str
    public_cible: str
    prix_gnf: int
    periodicite: str
    contenu: list[str]
    recommandee: bool
    acompte_type: TypeAcompte
    acompte_valeur: int
    acompte_moment: str
    solde_mois: int
    position: int
    archived_at: datetime | None


class FormuleCatalogue(FormuleVue):
    echeancier: list[Echeance]


class ProduitCatalogue(FicheProduitVue):
    formules: list[FormuleCatalogue]


def avec_echeancier(formule: FormuleVue) -> FormuleCatalogue:
    return FormuleCatalogue(
        **formule.model_dump(),
        echeancier=echeancier(
            formule.prix_gnf,
            formule.acompte_type,
            formule.acompte_valeur,
            formule.acompte_moment,
            formule.solde_mois,
        ),
    )


def lire_catalogue(db: RestClient, archives: bool = False) -> list[ProduitCatalogue]:
    """Le catalogue complet, tel que la base le montre au membre (RLS)."""
    try:
        produits = db.select(
            "products",
            {
                "select": _champs(FicheProduitVue),
                "order": "position,name",
                **_filtre_archives(archives),
            },
        )
        formules = db.select(
            "product_offers",
            {"select": _champs(FormuleVue), "order": "position,name", **_filtre_archives(archives)},
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None
    par_produit: dict[str, list[FormuleCatalogue]] = {}
    for ligne in formules:
        par_produit.setdefault(ligne["product_id"], []).append(avec_echeancier(FormuleVue(**ligne)))
    return [ProduitCatalogue(**p, formules=par_produit.get(p["id"], [])) for p in produits]


@router.get("/catalogue")
def catalogue(membre: Membre, sb: SB, archives: bool = False) -> list[ProduitCatalogue]:
    return lire_catalogue(_db(membre, sb), archives)


@router.patch("/produits/{ident}/fiche")
def modifier_fiche_produit(
    ident: IdReferentiel, corps: FicheProduitModification, membre: Membre, sb: SB
) -> FicheProduitVue:
    return _modifier(
        _db(membre, sb),
        "products",
        FicheProduitVue,
        ident,
        corps.model_dump(mode="json", exclude_unset=True),
        "Un autre produit porte déjà ce code.",
    )


def _formule_coherente(valeurs: dict[str, Any]) -> None:
    """Contrôle lisible avant la base (qui refuse de toute façon une formule incohérente)."""
    type_ = valeurs.get("acompte_type", "aucun")
    valeur = valeurs.get("acompte_valeur", 0)
    if type_ == "aucun" and (valeur or valeurs.get("solde_mois", 0)):
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            "Sans acompte, le paiement se fait en une fois : pas de montant ni de mensualités.",
        )
    if type_ == "pourcentage" and not 1 <= valeur <= 100:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, "L'acompte doit être entre 1 et 100 %."
        )
    if type_ == "montant" and not 1 <= valeur <= valeurs.get("prix_gnf", 0):
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT, "L'acompte ne peut pas dépasser le prix."
        )


@router.post("/produits/{ident}/formules", status_code=status.HTTP_201_CREATED)
def creer_formule(
    ident: IdReferentiel, corps: FormuleCreation, membre: Membre, sb: SB
) -> FormuleCatalogue:
    valeurs = {"product_id": ident, **corps.model_dump(mode="json", exclude_none=True)}
    _formule_coherente(valeurs)
    try:
        lignes = _db(membre, sb).insert("product_offers", valeurs)
    except ErreurBase as err:
        raise http_depuis_base(err, "Cette formule existe déjà pour ce produit.") from None
    if not lignes:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    return avec_echeancier(FormuleVue(**{k: lignes[0][k] for k in FormuleVue.model_fields}))


@router.patch("/formules/{ident}")
def modifier_formule(
    ident: UUID, corps: FormuleModification, membre: Membre, sb: SB
) -> FormuleCatalogue:
    db = _db(membre, sb)
    valeurs = corps.model_dump(mode="json", exclude_unset=True)
    actuelle = _lister(db, "product_offers", FormuleVue, {"id": f"eq.{ident}"})
    if not actuelle:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Formule introuvable.")
    _formule_coherente({**actuelle[0].model_dump(), **valeurs})
    formule = _modifier(
        db,
        "product_offers",
        FormuleVue,
        ident,
        valeurs,
        "Cette formule existe déjà pour ce produit.",
    )
    return avec_echeancier(formule)


@router.post("/formules/{ident}/archiver")
def archiver_formule(ident: UUID, membre: Membre, sb: SB) -> FormuleCatalogue:
    return avec_echeancier(_archiver(_db(membre, sb), "product_offers", FormuleVue, ident))


@router.post("/formules/{ident}/restaurer")
def restaurer_formule(ident: UUID, membre: Membre, sb: SB) -> FormuleCatalogue:
    return avec_echeancier(_restaurer(_db(membre, sb), "product_offers", FormuleVue, ident))


# ------------------------------------------------------------------------------- entreprises
@router.get("/entreprises")
def lister_entreprises(
    membre: Membre,
    sb: SB,
    q: str | None = None,
    archives: bool = False,
    limite: Limite = 50,
    decalage: Decalage = 0,
) -> list[EntrepriseVue]:
    params = {"order": "name", **_filtre_archives(archives), **_pagination(limite, decalage)}
    if (motif := _recherche(q)) is not None:
        params["name"] = motif
    return _lister(_db(membre, sb), "companies", EntrepriseVue, params)


@router.post("/entreprises", status_code=status.HTTP_201_CREATED)
def creer_entreprise(corps: EntrepriseCreation, membre: Membre, sb: SB) -> EntrepriseVue:
    return _creer(_db(membre, sb), "companies", EntrepriseVue, corps, DOUBLON_ENTREPRISE)


@router.patch("/entreprises/{ident}")
def modifier_entreprise(
    ident: UUID, corps: EntrepriseModification, membre: Membre, sb: SB
) -> EntrepriseVue:
    return _modifier(
        _db(membre, sb),
        "companies",
        EntrepriseVue,
        ident,
        corps.model_dump(mode="json", exclude_unset=True),
        DOUBLON_ENTREPRISE,
    )


@router.post("/entreprises/{ident}/archiver")
def archiver_entreprise(ident: UUID, membre: Membre, sb: SB) -> EntrepriseVue:
    return _archiver(_db(membre, sb), "companies", EntrepriseVue, ident)


# ------------------------------------------------------------------------------- contacts
@router.get("/contacts")
def lister_contacts(
    membre: Membre,
    sb: SB,
    q: str | None = None,
    cycle: Cycle | None = None,
    entreprise: UUID | None = None,
    archives: bool = False,
    limite: Limite = 50,
    decalage: Decalage = 0,
) -> list[ContactVue]:
    params = {"order": "full_name", **_filtre_archives(archives), **_pagination(limite, decalage)}
    if (motif := _recherche(q)) is not None:
        params["full_name"] = motif
    if cycle:
        params["lifecycle_stage"] = f"eq.{cycle}"
    if entreprise:
        params["company_id"] = f"eq.{entreprise}"
    return _lister(_db(membre, sb), "contacts", ContactVue, params)


@router.post("/contacts", status_code=status.HTTP_201_CREATED)
def creer_contact(corps: ContactCreation, membre: Membre, sb: SB) -> ContactVue:
    return _creer(_db(membre, sb), "contacts", ContactVue, corps, DOUBLON_CONTACT)


@router.patch("/contacts/{ident}")
def modifier_contact(ident: UUID, corps: ContactModification, membre: Membre, sb: SB) -> ContactVue:
    return _modifier(
        _db(membre, sb),
        "contacts",
        ContactVue,
        ident,
        corps.model_dump(mode="json", exclude_unset=True),
        DOUBLON_CONTACT,
    )


@router.post("/contacts/{ident}/archiver")
def archiver_contact(ident: UUID, membre: Membre, sb: SB) -> ContactVue:
    return _archiver(_db(membre, sb), "contacts", ContactVue, ident)


# ------------------------------------------------------------------------------- opportunités
@router.get("/opportunites")
def lister_opportunites(
    membre: Membre,
    sb: SB,
    produit: Annotated[str | None, Query(pattern=_ID_RE)] = None,
    etape: Annotated[str | None, Query(pattern=_ID_RE)] = None,
    contact: UUID | None = None,
    entreprise: UUID | None = None,
    archives: bool = False,
    limite: Limite = 50,
    decalage: Decalage = 0,
) -> list[OpportuniteVue]:
    params = {
        "order": "updated_at.desc",
        **_filtre_archives(archives),
        **_pagination(limite, decalage),
    }
    for colonne, valeur in (
        ("product_id", produit),
        ("stage_id", etape),
        ("contact_id", contact),
        ("company_id", entreprise),
    ):
        if valeur:
            params[colonne] = f"eq.{valeur}"
    return _lister(_db(membre, sb), "deals", OpportuniteVue, params)


@router.post("/opportunites", status_code=status.HTTP_201_CREATED)
def creer_opportunite(corps: OpportuniteCreation, membre: Membre, sb: SB) -> OpportuniteVue:
    return _creer(_db(membre, sb), "deals", OpportuniteVue, corps, "Opportunité en double.")


@router.patch("/opportunites/{ident}")
def modifier_opportunite(
    ident: UUID, corps: OpportuniteModification, membre: Membre, sb: SB
) -> OpportuniteVue:
    return _modifier(
        _db(membre, sb),
        "deals",
        OpportuniteVue,
        ident,
        corps.model_dump(mode="json", exclude_unset=True),
        "Opportunité en double.",
    )


@router.post("/opportunites/{ident}/archiver")
def archiver_opportunite(ident: UUID, membre: Membre, sb: SB) -> OpportuniteVue:
    return _archiver(_db(membre, sb), "deals", OpportuniteVue, ident)


# ------------------------------------------------------------------------------- activités
@router.get("/activites")
def lister_activites(
    membre: Membre,
    sb: SB,
    contact: UUID | None = None,
    opportunite: UUID | None = None,
    entreprise: UUID | None = None,
    limite: Limite = 50,
    decalage: Decalage = 0,
) -> list[ActiviteVue]:
    params = {"order": "occurred_at.desc", **_pagination(limite, decalage)}
    for colonne, valeur in (
        ("contact_id", contact),
        ("deal_id", opportunite),
        ("company_id", entreprise),
    ):
        if valeur:
            params[colonne] = f"eq.{valeur}"
    if len(params) == 3:
        raise HTTPException(
            status.HTTP_422_UNPROCESSABLE_CONTENT,
            "Indiquez un contact, une opportunité ou une entreprise.",
        )
    return _lister(_db(membre, sb), "activities", ActiviteVue, params)


@router.post("/activites", status_code=status.HTTP_201_CREATED)
def creer_activite(corps: ActiviteCreation, membre: Membre, sb: SB) -> ActiviteVue:
    return _creer(_db(membre, sb), "activities", ActiviteVue, corps, "Activité en double.")


TypeActivite = Literal["appel", "email", "whatsapp", "reunion", "note", "tache"]


@router.get("/historique")
def historique(
    membre: Membre,
    sb: SB,
    jours: Annotated[int | None, Query(ge=1, le=3650)] = 30,
    type: TypeActivite | None = None,  # noqa: A002 — nom du filtre dans l'URL
    acteur: Literal["membre", "trix"] | None = None,
    auteur: UUID | None = None,
    q: Annotated[str | None, Query(max_length=80)] = None,
    limite: Annotated[int, Query(ge=1, le=200)] = 50,
    decalage: Annotated[int, Query(ge=0, le=100_000)] = 0,
) -> dict[str, Any]:
    """Journal des activités visibles par le membre (RLS), filtres et statistiques de la
    période, calculés par la base. Sans « jours » : toute la période."""
    try:
        return _db(membre, sb).rpc(
            "historique_activites",
            {
                "p_jours": jours,
                "p_type": type,
                "p_acteur": acteur,
                "p_auteur": str(auteur) if auteur else None,
                "p_recherche": q,
                "p_limite": limite,
                "p_decalage": decalage,
            },
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None


@router.get("/previsions")
def previsions(
    membre: Membre,
    sb: SB,
    mois: Annotated[int, Query(ge=1, le=12)] = 6,
    produit: Annotated[str | None, Query(pattern=_ID_RE)] = None,
    responsable: UUID | None = None,
) -> dict[str, Any]:
    """Prévision pondérée des opportunités ouvertes visibles par le membre (RLS) : par mois,
    engagé / probable / possible, par produit, étape et responsable, calibration sur les
    résultats réels des 365 derniers jours. Calculée par la base, lecture seule."""
    try:
        return _db(membre, sb).rpc(
            "previsions_ventes",
            {
                "p_mois": mois,
                "p_produit": produit,
                "p_responsable": str(responsable) if responsable else None,
            },
        )
    except ErreurBase as err:
        raise http_depuis_base(err) from None


# ------------------------------------------------------------------------------- pipeline
class PipelineLigne(BaseModel):
    product_id: str
    stage_id: str
    nombre: int
    montant_gnf: int
    montant_pondere_gnf: int


class Pipeline(BaseModel):
    lignes: list[PipelineLigne]
    total_gnf: int
    prevision_ponderee_gnf: int


@router.get("/pipeline")
def pipeline(
    membre: Membre, sb: SB, produit: Annotated[str | None, Query(pattern=_ID_RE)] = None
) -> Pipeline:
    """Kanban par produit et prévision pondérée : Σ (montant × probabilité de l'étape)."""
    params = {"order": "product_id,stage_id"}
    if produit:
        params["product_id"] = f"eq.{produit}"
    lignes = _lister(_db(membre, sb), "pipeline", PipelineLigne, params)
    return Pipeline(
        lignes=lignes,
        total_gnf=sum(ligne.montant_gnf for ligne in lignes),
        prevision_ponderee_gnf=sum(ligne.montant_pondere_gnf for ligne in lignes),
    )
