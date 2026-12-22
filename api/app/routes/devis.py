"""Ventes et CRM › Devis et propositions.

Un devis est la facture proforma TRILLIONX, préparée depuis une opportunité : les prix viennent
du catalogue (la base les calcule), la remise est plafonnée par la base, l'approbation se fait à
quatre yeux par la Finance ou l'Administration. Le commercial suit ensuite la réponse du client.
Tout passe par le jeton du membre : la RLS ne montre que les devis des opportunités qu'il voit.
"""

from datetime import date
from typing import Annotated, Any, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, ConfigDict, Field

from app.core.auth import MembreConnecte, membre_connecte
from app.core.supabase import ErreurBase, Supabase, get_supabase
from app.routes.factures import (
    CHAMPS,
    Creation,
    _erreur,
    _paiements,
    _vue,
    creer_facture,
    lire_facture,
)

router = APIRouter(prefix="/devis", tags=["devis"])

Membre = Annotated[MembreConnecte, Depends(membre_connecte)]
SB = Annotated[Supabase, Depends(get_supabase)]

Etat = Literal["brouillon", "a_approuver", "a_envoyer", "envoye", "accepte", "refuse", "expire"]


class NouveauDevis(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    deal_id: UUID
    offer_id: UUID
    quantite: int = Field(default=1, ge=1, le=1000)
    remise_pct: float = Field(default=0, ge=0, le=50)
    valide_jusqu_au: date | None = None
    reference_projet: str | None = Field(default=None, max_length=120)
    objet: str | None = Field(default=None, max_length=300)


class Suivi(BaseModel):
    model_config = ConfigDict(extra="forbid", str_strip_whitespace=True)
    suivi: Literal["envoye", "accepte", "refuse"]
    motif: str | None = Field(default=None, max_length=500)


def etat(devis: dict[str, Any], aujourdhui: date | None = None) -> Etat:
    """Où en est le devis, du brouillon à la réponse du client."""
    if devis["statut"] != "emise":
        return devis["statut"]
    if devis.get("suivi") in ("accepte", "refuse"):
        return devis["suivi"]
    fin = devis.get("valide_jusqu_au")
    if fin and date.fromisoformat(fin) < (aujourdhui or date.today()):
        return "expire"
    return "envoye" if devis.get("suivi") == "envoye" else "a_envoyer"


def _avec_affaire(devis: dict[str, Any], affaire: dict[str, Any] | None) -> dict[str, Any]:
    return {**devis, "etat": etat(devis), "affaire": (affaire or {}).get("title")}


@router.get("")
def lister(membre: Membre, sb: SB, archives: bool = False) -> dict[str, Any]:
    db = sb.as_user(membre.jeton)
    try:
        lignes = db.select(
            "factures",
            {
                "select": CHAMPS + ",deals(title)",
                "nature": "eq.proforma",
                "deal_id": "not.is.null",
                "archived_at": "not.is.null" if archives else "is.null",
                "order": "created_at.desc",
                "limit": "300",
            },
        )
        paiements = _paiements(db, [x["id"] for x in lignes])
        reglages = db.select("agent_settings", {"select": "remise_max_pct", "id": "eq.1"})
    except ErreurBase as err:
        raise _erreur(err) from None
    devis = [
        _avec_affaire(_vue(x, paiements.get(x["id"], []), membre.id), x.pop("deals", None))
        for x in lignes
    ]
    par_etat: dict[str, list[dict[str, Any]]] = {}
    for d in devis:
        par_etat.setdefault(d["etat"], []).append(d)
    acceptes, refuses = len(par_etat.get("accepte", [])), len(par_etat.get("refuse", []))
    return {
        "devis": devis,
        "remise_max_pct": float(reglages[0]["remise_max_pct"]) if reglages else 0.0,
        "resume": {
            "en_attente_nombre": len(par_etat.get("envoye", [])),
            "en_attente_montant": sum(d["net_a_payer"] for d in par_etat.get("envoye", [])),
            "a_approuver": len(par_etat.get("a_approuver", [])),
            "a_envoyer": len(par_etat.get("a_envoyer", [])),
            "acceptes_montant": sum(d["net_a_payer"] for d in par_etat.get("accepte", [])),
            "taux_acceptation": round(100 * acceptes / (acceptes + refuses))
            if acceptes + refuses
            else None,
        },
    }


@router.post("", status_code=status.HTTP_201_CREATED)
def creer(corps: NouveauDevis, membre: Membre, sb: SB) -> dict[str, Any]:
    """Prépare le devis (brouillon) avec le client de l'opportunité ; les prix viennent du
    catalogue et la remise est vérifiée par la base."""
    db = sb.as_user(membre.jeton)
    try:
        affaires = db.select(
            "deals",
            {
                "select": "id,title,company_id,companies(name,city,phone,email),"
                "contacts(full_name,city,phone,email)",
                "id": f"eq.{corps.deal_id}",
                "archived_at": "is.null",
            },
        )
    except ErreurBase as err:
        raise _erreur(err) from None
    if not affaires:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Opportunité introuvable.")
    affaire = affaires[0]
    entreprise = affaire.get("companies") or {}
    contact = affaire.get("contacts") or {}
    nom = entreprise.get("name") or contact.get("full_name") or affaire["title"]
    creation = Creation(
        nature="proforma",
        deal_id=corps.deal_id,
        offer_id=corps.offer_id,
        quantite=corps.quantite,
        remise_pct=corps.remise_pct,
        valide_jusqu_au=corps.valide_jusqu_au,
        company_id=affaire.get("company_id"),
        client_nom=nom[:160],
        client_responsable=(contact.get("full_name") or "")[:120],
        client_ville_pays=(entreprise.get("city") or contact.get("city") or "")[:120],
        client_telephone=entreprise.get("phone") or contact.get("phone") or "",
        client_email=entreprise.get("email") or contact.get("email"),
        reference_projet=corps.reference_projet or affaire["title"][:120],
        objet=corps.objet,
    )
    try:
        ident = creer_facture(db, creation)
    except ErreurBase as err:
        raise _erreur(err) from None
    devis = lire_facture(db, ident, membre.id)
    return {**devis, "etat": etat(devis), "affaire": affaire["title"]}


@router.post("/{ident}/suivi")
def suivre(ident: UUID, corps: Suivi, membre: Membre, sb: SB) -> dict[str, Any]:
    """Envoyé, accepté ou refusé par le client. Accepté : l'opportunité passe en gagnée et la
    Finance est prévenue pour la facture définitive."""
    db = sb.as_user(membre.jeton)
    try:
        db.rpc(
            "suivre_devis",
            {"p_facture_id": str(ident), "p_suivi": corps.suivi, "p_motif": corps.motif},
        )
    except ErreurBase as err:
        raise _erreur(err) from None
    devis = lire_facture(db, ident, membre.id)
    return {**devis, "etat": etat(devis)}
