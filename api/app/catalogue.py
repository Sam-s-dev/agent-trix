"""Règles déterministes du catalogue : l'échéancier de paiement d'une formule.

Calculé par le serveur, jamais par le modèle : TRIX reçoit des montants exacts et ne les
invente pas. Montants en francs guinéens entiers ; l'arrondi va toujours sur la dernière
échéance, pour que la somme fasse exactement le prix.
"""

from typing import Literal

from typing_extensions import TypedDict  # Pydantic exige cette version sous Python 3.11

TypeAcompte = Literal["aucun", "pourcentage", "montant"]


class Echeance(TypedDict):
    libelle: str
    montant_gnf: int


def echeancier(
    prix_gnf: int,
    acompte_type: TypeAcompte,
    acompte_valeur: int,
    acompte_moment: str,
    solde_mois: int,
) -> list[Echeance]:
    if prix_gnf < 0 or acompte_valeur < 0 or solde_mois < 0:
        raise ValueError("Montants et durées positifs uniquement.")
    if prix_gnf == 0:
        return []
    if acompte_type == "aucun":
        return [{"libelle": "Paiement en une fois", "montant_gnf": prix_gnf}]

    if acompte_type == "pourcentage":
        if not 1 <= acompte_valeur <= 100:
            raise ValueError("Pourcentage d'acompte entre 1 et 100.")
        acompte = prix_gnf * acompte_valeur // 100
        libelle = f"Acompte de {acompte_valeur} %"
    else:
        if not 1 <= acompte_valeur <= prix_gnf:
            raise ValueError("L'acompte ne peut pas dépasser le prix.")
        acompte = acompte_valeur
        libelle = "Premier paiement"
    if acompte_moment:
        libelle += f" ({acompte_moment})"

    echeances: list[Echeance] = [{"libelle": libelle, "montant_gnf": acompte}]
    solde = prix_gnf - acompte
    if solde == 0:
        return echeances
    if solde_mois == 0:
        return [*echeances, {"libelle": "Solde", "montant_gnf": solde}]

    mensualite = solde // solde_mois
    for mois in range(1, solde_mois + 1):
        montant = mensualite if mois < solde_mois else solde - mensualite * (solde_mois - 1)
        echeances.append(
            {"libelle": f"Solde : mois {mois} sur {solde_mois}", "montant_gnf": montant}
        )
    return echeances
