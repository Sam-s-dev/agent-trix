"""Échéanciers : calcul déterministe (TRIX ne calcule jamais un montant lui-même)."""

import pytest

from app.catalogue import echeancier


def test_ordivex_45_pourcent_puis_4_mois():
    e = echeancier(7_000_000, "pourcentage", 45, "après l'installation", 4)
    assert e[0] == {"libelle": "Acompte de 45 % (après l'installation)", "montant_gnf": 3_150_000}
    assert [x["montant_gnf"] for x in e[1:]] == [962_500] * 4
    assert sum(x["montant_gnf"] for x in e) == 7_000_000


def test_boutikflow_montant_fixe_puis_2_mois():
    e = echeancier(3_000_000, "montant", 500_000, "", 2)
    assert [x["montant_gnf"] for x in e] == [500_000, 1_250_000, 1_250_000]


def test_arrondi_sur_la_derniere_echeance():
    e = echeancier(1_000_000, "pourcentage", 33, "", 3)
    assert sum(x["montant_gnf"] for x in e) == 1_000_000
    assert e[-1]["montant_gnf"] >= e[-2]["montant_gnf"]


def test_paiement_en_une_fois_et_gratuit():
    assert echeancier(5_000_000, "aucun", 0, "", 0) == [
        {"libelle": "Paiement en une fois", "montant_gnf": 5_000_000}
    ]
    assert echeancier(0, "aucun", 0, "", 0) == []


def test_solde_sans_mensualites_et_acompte_total():
    assert [x["montant_gnf"] for x in echeancier(100, "pourcentage", 40, "", 0)] == [40, 60]
    assert len(echeancier(100, "pourcentage", 100, "", 3)) == 1


@pytest.mark.parametrize(
    ("type_", "valeur"), [("pourcentage", 0), ("pourcentage", 101), ("montant", 200)]
)
def test_acompte_incoherent_refuse(type_, valeur):
    with pytest.raises(ValueError):
        echeancier(100, type_, valeur, "", 2)
