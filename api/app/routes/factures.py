"""Factures proforma et définitives sur le modèle TRILLIONX.

Tout passe par le jeton du membre (RLS) : la base calcule les lignes et les montants depuis le
catalogue, attribue le numéro et applique l'approbation à quatre yeux liée à l'empreinte.
Le PDF d'une facture émise (cachet et signature) est rangé, verrouillé, dans l'archive de
facturation ; le PDF téléchargé reflète toujours les paiements à jour.
"""

import hashlib
import tempfile
import uuid
from datetime import UTC, date, datetime
from pathlib import Path
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query, Response, status
from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.catalogue import echeancier
from app.core.auth import MembreConnecte, membre_connecte
from app.core.config import get_settings
from app.core.erreurs import http_depuis_base
from app.core.supabase import ErreurBase, RestClient, Supabase, get_supabase
from app.factures import gnf, montant_en_lettres, rendre_pdf, texte_cherchable

router = APIRouter(prefix="/factures", tags=["factures"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]

SEAU = "archives"
Nature = Literal["proforma", "definitive"]
Mode = Literal["especes", "mobile_money", "virement", "cheque"]
CHAMPS = (
    "id,nature,statut,numero,product_id,offer_id,quantite,company_id,proforma_id,"
    "client_responsable,client_nom,client_adresse,client_ville_pays,client_telephone,"
    "client_email,reference_projet,objet,date_facture,lignes,montant_brut,net_a_payer,"
    "content_hash,origine,soumise_par,soumise_le,approuvee_par,approuvee_le,document_id,"
    "created_by,created_at,updated_at,archived_at,deal_id,remise_pct,valide_jusqu_au,suivi,"
    "suivi_le,suivi_motif,companies(name),"
    "products(name,code,facture_libelle_client),"
    "product_offers(name,prix_gnf,periodicite,acompte_type,acompte_valeur,acompte_moment,solde_mois)"
)
CHAMPS_PAIEMENT = (
    "id,facture_id,montant_gnf,mode,date_paiement,detail,annule_le,annule_motif,created_by,"
    "created_at"
)
Telephone = Annotated[str, Field(pattern=r"^(\+?[0-9 ]{8,20})?$")]


class _Client(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    client_responsable: str | None = Field(default=None, max_length=120)
    client_nom: str | None = Field(default=None, min_length=1, max_length=160)
    client_adresse: str | None = Field(default=None, max_length=200)
    client_ville_pays: str | None = Field(default=None, max_length=120)
    client_telephone: Telephone | None = None
    client_email: str | None = Field(
        default=None, max_length=200, pattern=r"^[^@\s]+@[^@\s]+\.[^@\s]+$"
    )
    reference_projet: str | None = Field(default=None, max_length=120)
    objet: str | None = Field(default=None, max_length=300)
    date_facture: date | None = None
    company_id: UUID | None = None
    offer_id: UUID | None = None
    quantite: int | None = Field(default=None, ge=1, le=1000)
    # Remise en % : plafonnée par la base (réglage de l'administration), relue à l'approbation.
    remise_pct: float | None = Field(default=None, ge=0, le=50)
    valide_jusqu_au: date | None = None


class Creation(_Client):
    nature: Nature
    deal_id: UUID | None = None
    offer_id: UUID  # type: ignore[assignment]
    client_nom: str = Field(min_length=1, max_length=160)  # type: ignore[assignment]


class Modification(_Client):
    @model_validator(mode="after")
    def _au_moins_un_champ(self):
        if not self.model_fields_set:
            raise ValueError("Aucune modification indiquée.")
        return self


class Approbation(BaseModel):
    model_config = ConfigDict(extra="forbid")
    empreinte: str = Field(pattern=r"^[0-9a-f]{64}$")


class Paiement(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    montant_gnf: int = Field(ge=1, le=100_000_000_000)
    mode: Mode
    date_paiement: date | None = None
    detail: str = Field(default="", max_length=300)


class Annulation(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    motif: str = Field(min_length=3, max_length=300)


def _db(membre: MembreConnecte, sb: Supabase) -> RestClient:
    return sb.as_user(membre.jeton)


def _erreur(err: ErreurBase) -> HTTPException:
    # P0001 / P0002 : messages écrits par nos propres règles, sûrs à montrer.
    if err.code == "P0002":
        return HTTPException(status.HTTP_404_NOT_FOUND, err.message)
    if err.code == "P0001":
        return HTTPException(status.HTTP_409_CONFLICT, err.message)
    if "row-level security" in err.message:
        return HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    if err.code == "23514":
        return HTTPException(status.HTTP_422_UNPROCESSABLE_CONTENT, "Facture invalide.")
    return http_depuis_base(err)


def conditions_paiement(offre: dict[str, Any], quantite: int, total: int | None = None) -> str:
    """Conditions de la formule du catalogue (calculées par le serveur), sur le total remisé."""
    echeances = echeancier(
        offre["prix_gnf"] * quantite if total is None else total,
        offre["acompte_type"],
        offre["acompte_valeur"] * (quantite if offre["acompte_type"] == "montant" else 1),
        offre["acompte_moment"],
        offre["solde_mois"],
    )
    if not echeances:
        return "Aucun paiement."
    premier, *reste = echeances
    texte = f"{premier['libelle']} : {gnf(premier['montant_gnf'])} GNF"
    if reste and offre["solde_mois"]:
        solde = sum(e["montant_gnf"] for e in reste)
        texte += f" ; solde de {gnf(solde)} GNF sur {offre['solde_mois']} mois"
        texte += f" ({gnf(reste[0]['montant_gnf'])} GNF par mois)"
    elif reste:
        texte += " ; " + " ; ".join(f"{e['libelle']} : {gnf(e['montant_gnf'])} GNF" for e in reste)
    return texte + "."


def _paiements(db: RestClient, ids: list[str]) -> dict[str, list[dict[str, Any]]]:
    if not ids:
        return {}
    lignes = db.select(
        "facture_paiements",
        {
            "select": CHAMPS_PAIEMENT,
            "facture_id": f"in.({','.join(ids)})",
            "order": "date_paiement,created_at",
        },
    )
    par_facture: dict[str, list[dict[str, Any]]] = {}
    for ligne in lignes:
        par_facture.setdefault(ligne["facture_id"], []).append(ligne)
    return par_facture


def _vue(f: dict[str, Any], paiements: list[dict[str, Any]], moi: str) -> dict[str, Any]:
    offre = f.pop("product_offers") or {}
    produit = f.pop("products") or {}
    entreprise = (f.pop("companies") or {}).get("name")
    paye = sum(p["montant_gnf"] for p in paiements if not p["annule_le"])
    return {
        **f,
        "entreprise": entreprise,
        "produit": produit.get("name"),
        "produit_code": produit.get("code"),
        "libelle_client": produit.get("facture_libelle_client"),
        "formule": offre.get("name"),
        "paye_gnf": paye,
        "reste_gnf": f["net_a_payer"] - paye if f["nature"] == "definitive" else None,
        "montant_lettres": montant_en_lettres(f["net_a_payer"]),
        "conditions": conditions_paiement(offre, f["quantite"], f["net_a_payer"]) if offre else "",
        "paiements": paiements,
        # Indication pour l'écran ; la base reste seule juge (quatre yeux).
        "je_peux_approuver": f["statut"] == "a_approuver"
        and moi not in (f["created_by"], f["soumise_par"]),
    }


def lire_facture(db: RestClient, ident: UUID | str, moi: str) -> dict[str, Any]:
    lignes = db.select("factures", {"select": CHAMPS, "id": f"eq.{ident}"})
    if not lignes:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Facture introuvable.")
    return _vue(lignes[0], _paiements(db, [str(ident)]).get(str(ident), []), moi)


CACHET = "cachet_signature.png"
_CACHE_IMAGES = Path(tempfile.gettempdir()) / "trix-facture"


def dossier_images(sb: Supabase, code: str | None) -> Path:
    """Dossier des logos, cachet et signature : le dossier privé local s'il existe
    (développement), sinon une copie lue dans le stockage privé « facture-identite »
    (production, tâche système 5), gardée dans un dossier temporaire du serveur."""
    local = Path(get_settings().dossier_images_facture)
    if not local.is_absolute():
        local = Path(__file__).resolve().parents[2] / local
    if (local / CACHET).is_file():
        return local
    _CACHE_IMAGES.mkdir(mode=0o700, exist_ok=True)
    noms = ["logo_trillionx.png", CACHET] + ([f"logo_{code.lower()}.png"] if code else [])
    for nom in noms:
        fichier = _CACHE_IMAGES / nom
        if fichier.is_file():
            continue
        try:
            fichier.write_bytes(sb.identite_facture(nom))
        except ErreurBase:
            continue  # image absente : la facture se dessine sans elle (logo produit facultatif)
    return _CACHE_IMAGES


def pdf_de(sb: Supabase, db: RestClient, facture: dict[str, Any]) -> bytes:
    produits = db.select(
        "products",
        {"select": "name,code,facture_libelle_client", "id": f"eq.{facture['product_id']}"},
    )
    produit = produits[0] if produits else {}
    return rendre_pdf(
        facture,
        produit,
        facture["paiements"],
        dossier_images(sb, produit.get("code")),
        facture["conditions"],
    )


def classer_pdf(sb: Supabase, membre: MembreConnecte, facture: dict[str, Any]) -> None:
    """Range le PDF de la facture émise (cachet, signature) dans l'archive, verrouillé."""
    if facture["statut"] != "emise" or facture["document_id"]:
        return
    if not (dossier_images(sb, None) / CACHET).is_file():
        # Jamais de facture émise archivée sans le cachet : on réessaiera (« Classer le PDF »).
        raise ErreurBase(
            status=503,
            code="P0001",
            message="Le cachet du gérant est introuvable sur le serveur : le PDF sera classé "
            "dès qu'il sera déposé.",
        )
    db = _db(membre, sb)
    contenu = pdf_de(sb, db, facture)
    document_id = str(uuid.uuid4())
    chemin = f"facturation/{document_id}/{facture['numero']}.pdf"
    sb.stockage_deposer(membre.jeton, SEAU, chemin, contenu, "application/pdf")
    db.rpc(
        "archiver_facture_pdf",
        {
            "p_facture_id": facture["id"],
            "p_document_id": document_id,
            "p_chemin": chemin,
            "p_hash": hashlib.sha256(contenu).hexdigest(),
            "p_taille": len(contenu),
            "p_texte": texte_cherchable(facture, {"name": facture["produit"]}),
        },
    )


def creer_facture(
    db: RestClient, corps: Creation, origine: Literal["membre", "trix"] = "membre"
) -> str:
    offres = db.select(
        "product_offers",
        {
            "select": "id,product_id,archived_at,products(facture_objet)",
            "id": f"eq.{corps.offer_id}",
        },
    )
    if not offres or offres[0]["archived_at"]:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Formule introuvable dans le catalogue.")
    valeurs = corps.model_dump(mode="json", exclude_none=True)
    if not valeurs.get("objet"):
        valeurs["objet"] = (offres[0].get("products") or {}).get("facture_objet") or ""
    ident = str(uuid.uuid4())
    db.insert(
        "factures",
        {**valeurs, "id": ident, "product_id": offres[0]["product_id"], "origine": origine},
    )
    return ident


# ------------------------------------------------------------------------------- routes
@router.get("")
def lister(
    membre: Membre,
    sb: SB,
    nature: Nature | None = None,
    statut: Literal["brouillon", "a_approuver", "emise"] | None = None,
    q: Annotated[str | None, Query(max_length=80)] = None,
    archivees: bool = False,
) -> list[dict[str, Any]]:
    db = _db(membre, sb)
    params = {
        "select": CHAMPS,
        "order": "date_facture.desc,created_at.desc",
        "limit": "200",
        "archived_at": "not.is.null" if archivees else "is.null",
    }
    if nature:
        params["nature"] = f"eq.{nature}"
    if statut:
        params["statut"] = f"eq.{statut}"
    if q:
        motif = "".join(ch for ch in q if ch.isalnum() or ch in " -'@.").strip()
        if motif:
            params["or"] = (
                f'(numero.ilike."*{motif}*",client_nom.ilike."*{motif}*",'
                f'client_responsable.ilike."*{motif}*",reference_projet.ilike."*{motif}*")'
            )
    try:
        lignes = db.select("factures", params)
        paiements = _paiements(db, [x["id"] for x in lignes])
    except ErreurBase as err:
        raise _erreur(err) from None
    return [_vue(x, paiements.get(x["id"], []), membre.id) for x in lignes]


@router.get("/{ident}")
def detail(ident: UUID, membre: Membre, sb: SB) -> dict[str, Any]:
    return lire_facture(_db(membre, sb), ident, membre.id)


@router.post("", status_code=status.HTTP_201_CREATED)
def creer(corps: Creation, membre: Membre, sb: SB) -> dict[str, Any]:
    db = _db(membre, sb)
    try:
        ident = creer_facture(db, corps)
    except ErreurBase as err:
        raise _erreur(err) from None
    return lire_facture(db, ident, membre.id)


@router.patch("/{ident}")
def modifier(ident: UUID, corps: Modification, membre: Membre, sb: SB) -> dict[str, Any]:
    db = _db(membre, sb)
    valeurs = corps.model_dump(mode="json", exclude_unset=True)
    try:
        if "offer_id" in valeurs:
            offres = db.select(
                "product_offers", {"select": "product_id", "id": f"eq.{valeurs['offer_id']}"}
            )
            if not offres:
                raise HTTPException(status.HTTP_404_NOT_FOUND, "Formule introuvable.")
            valeurs["product_id"] = offres[0]["product_id"]
        lignes = db.update("factures", {"id": f"eq.{ident}"}, valeurs)
    except ErreurBase as err:
        raise _erreur(err) from None
    if not lignes:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    return lire_facture(db, ident, membre.id)


@router.post("/{ident}/soumettre")
def soumettre(ident: UUID, membre: Membre, sb: SB) -> dict[str, Any]:
    db = _db(membre, sb)
    try:
        db.rpc("soumettre_facture", {"p_facture_id": str(ident)})
    except ErreurBase as err:
        raise _erreur(err) from None
    return lire_facture(db, ident, membre.id)


@router.post("/{ident}/renvoyer")
def renvoyer(ident: UUID, membre: Membre, sb: SB) -> dict[str, Any]:
    db = _db(membre, sb)
    try:
        db.rpc("renvoyer_facture", {"p_facture_id": str(ident)})
    except ErreurBase as err:
        raise _erreur(err) from None
    return lire_facture(db, ident, membre.id)


@router.post("/{ident}/approuver")
def approuver(ident: UUID, corps: Approbation, membre: Membre, sb: SB) -> dict[str, Any]:
    db = _db(membre, sb)
    try:
        db.rpc("approuver_facture", {"p_facture_id": str(ident), "p_empreinte": corps.empreinte})
    except ErreurBase as err:
        raise _erreur(err) from None
    facture = lire_facture(db, ident, membre.id)
    try:
        classer_pdf(sb, membre, facture)
    except ErreurBase:
        # La facture est émise ; le classement se relance depuis l'écran (« Classer le PDF »).
        return {**facture, "classement": "à relancer"}
    return lire_facture(db, ident, membre.id)


@router.post("/{ident}/classer")
def classer(ident: UUID, membre: Membre, sb: SB) -> dict[str, Any]:
    db = _db(membre, sb)
    facture = lire_facture(db, ident, membre.id)
    try:
        classer_pdf(sb, membre, facture)
    except ErreurBase as err:
        raise _erreur(err) from None
    return lire_facture(db, ident, membre.id)


@router.post("/{ident}/archiver")
def archiver(ident: UUID, membre: Membre, sb: SB) -> dict[str, Any]:
    return _ranger(ident, membre, sb, datetime.now(UTC).isoformat())


@router.post("/{ident}/desarchiver")
def desarchiver(ident: UUID, membre: Membre, sb: SB) -> dict[str, Any]:
    return _ranger(ident, membre, sb, None)


def _ranger(
    ident: UUID, membre: MembreConnecte, sb: Supabase, valeur: str | None
) -> dict[str, Any]:
    db = _db(membre, sb)
    try:
        lignes = db.update("factures", {"id": f"eq.{ident}"}, {"archived_at": valeur})
    except ErreurBase as err:
        raise _erreur(err) from None
    if not lignes:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    return lire_facture(db, ident, membre.id)


@router.post("/{ident}/definitive", status_code=status.HTTP_201_CREATED)
def vers_definitive(ident: UUID, membre: Membre, sb: SB) -> dict[str, Any]:
    """Prépare la facture définitive (brouillon) à partir d'une proforma émise."""
    db = _db(membre, sb)
    source = lire_facture(db, ident, membre.id)
    if source["nature"] != "proforma" or source["statut"] != "emise":
        raise HTTPException(status.HTTP_409_CONFLICT, "Seule une proforma émise se transforme.")
    champs = {
        k: source[k]
        for k in (
            "offer_id",
            "quantite",
            "company_id",
            "client_responsable",
            "client_nom",
            "client_adresse",
            "client_ville_pays",
            "client_telephone",
            "client_email",
            "reference_projet",
            "objet",
            "remise_pct",
            "deal_id",
        )
        if source[k] is not None
    }
    nouvelle = str(uuid.uuid4())
    try:
        db.insert(
            "factures",
            {
                **champs,
                "id": nouvelle,
                "nature": "definitive",
                "product_id": source["product_id"],
                "proforma_id": str(ident),
            },
        )
    except ErreurBase as err:
        raise _erreur(err) from None
    return lire_facture(db, nouvelle, membre.id)


@router.get("/{ident}/pdf")
def pdf(ident: UUID, membre: Membre, sb: SB) -> Response:
    db = _db(membre, sb)
    facture = lire_facture(db, ident, membre.id)
    nom = (facture["numero"] or f"brouillon-{str(ident)[:8]}") + ".pdf"
    return Response(
        pdf_de(sb, db, facture),
        media_type="application/pdf",
        headers={
            "Content-Disposition": f'inline; filename="{nom}"',
            "Cache-Control": "no-store",
        },
    )


@router.post("/{ident}/paiements", status_code=status.HTTP_201_CREATED)
def payer(ident: UUID, corps: Paiement, membre: Membre, sb: SB) -> dict[str, Any]:
    db = _db(membre, sb)
    valeurs = corps.model_dump(mode="json", exclude_none=True)
    try:
        db.insert("facture_paiements", {**valeurs, "facture_id": str(ident)})
    except ErreurBase as err:
        raise _erreur(err) from None
    return lire_facture(db, ident, membre.id)


@router.post("/paiements/{paiement}/annuler")
def annuler_paiement(paiement: UUID, corps: Annulation, membre: Membre, sb: SB) -> dict[str, Any]:
    db = _db(membre, sb)
    try:
        lignes = db.update(
            "facture_paiements",
            {"id": f"eq.{paiement}"},
            {"annule_le": datetime.now(UTC).isoformat(), "annule_motif": corps.motif},
        )
    except ErreurBase as err:
        raise _erreur(err) from None
    if not lignes:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Votre rôle ne permet pas cette action.")
    return lire_facture(db, lignes[0]["facture_id"], membre.id)
