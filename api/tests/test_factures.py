"""Factures sans base : montant en lettres, conditions de paiement, PDF du modèle."""

from pathlib import Path

import pytest

from app.factures import detail_paiements, montant_en_lettres, nombre_en_lettres, rendre_pdf
from app.routes.factures import conditions_paiement


@pytest.mark.parametrize(
    "n, attendu",
    [
        (0, "zéro"),
        (1, "un"),
        (16, "seize"),
        (17, "dix-sept"),
        (21, "vingt et un"),
        (71, "soixante et onze"),
        (80, "quatre-vingts"),
        (81, "quatre-vingt-un"),
        (91, "quatre-vingt-onze"),
        (99, "quatre-vingt-dix-neuf"),
        (100, "cent"),
        (200, "deux cents"),
        (201, "deux cent un"),
        (1000, "mille"),
        (80_000, "quatre-vingt mille"),
        (200_000, "deux cent mille"),
        (962_500, "neuf cent soixante-deux mille cinq cents"),
        (3_850_000, "trois millions huit cent cinquante mille"),
        (80_000_000, "quatre-vingts millions"),
        (1_000_000_000, "un milliard"),
    ],
)
def test_nombre_en_lettres(n, attendu):
    assert nombre_en_lettres(n) == attendu


def test_montant_comme_le_modele():
    assert montant_en_lettres(7_000_000) == "Sept millions de francs guinéens."
    assert montant_en_lettres(3_150_000) == "Trois millions cent cinquante mille francs guinéens."
    assert montant_en_lettres(1) == "Un franc guinéen."
    with pytest.raises(ValueError):
        nombre_en_lettres(-5)


def test_conditions_et_detail():
    offre = {
        "prix_gnf": 7_000_000,
        "acompte_type": "pourcentage",
        "acompte_valeur": 45,
        "acompte_moment": "après l'installation",
        "solde_mois": 4,
    }
    texte = conditions_paiement(offre, 1)
    assert "3 150 000 GNF" in texte and "3 850 000 GNF sur 4 mois" in texte
    detail = detail_paiements(
        [{"montant_gnf": 3_150_000, "mode": "especes", "date_paiement": "2026-11-02"}]
    )
    assert detail == "Détail : 3 150 000 GNF payés en espèces le lundi 02/11/2026."


def _facture(statut: str) -> dict:
    return {
        "nature": "definitive",
        "statut": statut,
        "numero": "TX-2026-ORD-0005" if statut == "emise" else None,
        "client_nom": "Pharmacie Test",
        "date_facture": "2026-12-08",
        "objet": "Licence",
        "lignes": [
            {
                "code": "LIC-01",
                "designation": "Licence",
                "quantite": 1,
                "pu_gnf": 10,
                "montant_gnf": 10,
            },
            {
                "code": "SRV-01",
                "designation": "Formation",
                "quantite": 1,
                "pu_gnf": None,
                "montant_gnf": None,
            },
        ],
        "montant_brut": 10,
        "net_a_payer": 10,
    }


class _FauxStockage:
    """Stockage privé « facture-identite » simulé (tâche système 5)."""

    def __init__(self, fichiers: dict[str, bytes]) -> None:
        self.fichiers = fichiers
        self.lus: list[str] = []

    def identite_facture(self, nom: str) -> bytes:
        from app.core.supabase import ErreurBase

        self.lus.append(nom)
        if nom not in self.fichiers:
            raise ErreurBase(404, "", "absent")
        return self.fichiers[nom]


def test_images_lues_dans_le_stockage_prive_en_production(tmp_path, monkeypatch):
    import app.routes.factures as f
    from app.core.config import get_settings

    monkeypatch.setattr(get_settings(), "dossier_images_facture", str(tmp_path / "absent"))
    monkeypatch.setattr(f, "_CACHE_IMAGES", tmp_path / "cache")
    stockage = _FauxStockage({"cachet_signature.png": b"PNG-cachet"})
    dossier = f.dossier_images(stockage, "ORD")
    assert (dossier / "cachet_signature.png").read_bytes() == b"PNG-cachet"
    assert "logo_ord.png" in stockage.lus  # logo produit facultatif : absent, sans erreur


def test_pas_d_archive_de_facture_emise_sans_cachet(tmp_path, monkeypatch):
    import app.routes.factures as f
    from app.core.config import get_settings
    from app.core.supabase import ErreurBase

    monkeypatch.setattr(get_settings(), "dossier_images_facture", str(tmp_path / "absent"))
    monkeypatch.setattr(f, "_CACHE_IMAGES", tmp_path / "cache")
    facture = {"statut": "emise", "document_id": None}
    with pytest.raises(ErreurBase) as erreur:
        f.classer_pdf(_FauxStockage({}), None, facture)
    assert "cachet" in erreur.value.message


def test_cachet_seulement_apres_approbation(tmp_path: Path):
    from PIL import Image

    Image.new("RGBA", (40, 20), (0, 0, 255, 255)).save(tmp_path / "cachet_signature.png")
    brouillon = rendre_pdf(_facture("brouillon"), {"name": "X"}, [], tmp_path)
    emise = rendre_pdf(_facture("emise"), {"name": "X"}, [], tmp_path)
    assert brouillon.startswith(b"%PDF-") and emise.startswith(b"%PDF-")
    # L'image du cachet n'est incorporée que dans la facture émise.
    assert b"/Subtype /Image" in emise and b"/Subtype /Image" not in brouillon
