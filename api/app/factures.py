"""Factures TRILLIONX : montant en toutes lettres et PDF fidèle au modèle figé.

Le modèle ne change pas : seules les informations du client, les lignes (tirées du catalogue
par la base) et les paiements varient. Le cachet et la signature du gérant n'apparaissent que
sur une facture APPROUVÉE ; un brouillon porte la mention « BROUILLON – NON VALABLE ».
"""

from __future__ import annotations

import io
from datetime import date
from pathlib import Path
from typing import Any

from reportlab.lib.colors import HexColor, white
from reportlab.lib.pagesizes import A4
from reportlab.lib.utils import ImageReader, simpleSplit
from reportlab.pdfgen.canvas import Canvas

# ------------------------------------------------------------------------- montant en lettres
_UNITES = [
    "zéro",
    "un",
    "deux",
    "trois",
    "quatre",
    "cinq",
    "six",
    "sept",
    "huit",
    "neuf",
    "dix",
    "onze",
    "douze",
    "treize",
    "quatorze",
    "quinze",
    "seize",
]
_DIZAINES = {2: "vingt", 3: "trente", 4: "quarante", 5: "cinquante", 6: "soixante"}


def _moins_de_cent(n: int, final: bool) -> str:
    if n < 17:
        return _UNITES[n]
    if n < 20:
        return "dix-" + _UNITES[n - 10]
    d, u = divmod(n, 10)
    if d in (7, 9):
        base = "soixante" if d == 7 else "quatre-vingt"
        if d == 7 and u == 1:
            return "soixante et onze"
        return base + "-" + _moins_de_cent(10 + u, final)
    if d == 8:
        return (
            ("quatre-vingts" if final else "quatre-vingt")
            if u == 0
            else "quatre-vingt-" + _UNITES[u]
        )
    if u == 0:
        return _DIZAINES[d]
    return _DIZAINES[d] + (" et un" if u == 1 else "-" + _UNITES[u])


def _moins_de_mille(n: int, final: bool) -> str:
    c, r = divmod(n, 100)
    reste = _moins_de_cent(r, final) if r else ""
    if c == 0:
        return reste
    centaine = "cent" if c == 1 else _UNITES[c] + " cent" + ("s" if r == 0 and final else "")
    return f"{centaine} {reste}".strip()


def nombre_en_lettres(n: int) -> str:
    if not 0 <= n < 1_000_000_000_000:
        raise ValueError("montant hors limites")
    if n == 0:
        return "zéro"
    morceaux = []
    milliards, n = divmod(n, 1_000_000_000)
    millions, n = divmod(n, 1_000_000)
    milliers, unites = divmod(n, 1000)
    if milliards:
        morceaux.append(_moins_de_mille(milliards, True) + " milliard" + "s" * (milliards > 1))
    if millions:
        morceaux.append(_moins_de_mille(millions, True) + " million" + "s" * (millions > 1))
    if milliers:
        morceaux.append("mille" if milliers == 1 else _moins_de_mille(milliers, False) + " mille")
    if unites:
        morceaux.append(_moins_de_mille(unites, True))
    return " ".join(morceaux)


def montant_en_lettres(n: int) -> str:
    """7 000 000 → « Sept millions de francs guinéens. » (formule du modèle)."""
    texte = nombre_en_lettres(n)
    if n in (0, 1):
        suite = " franc guinéen"
    elif n % 1_000_000 == 0:
        suite = " de francs guinéens"
    else:
        suite = " francs guinéens"
    return texte[0].upper() + texte[1:] + suite + "."


def gnf(n: int | None) -> str:
    return "Inclus" if n is None else f"{n:,}".replace(",", " ")


# ------------------------------------------------------------------------------- émetteur
EMETTEUR = {
    "nom": "TRILLIONX",
    "slogan": "Startup guinéenne de solutions numériques",
    "adresse_longue": "Cité de l'Air (Aéroport), Conakry, République de Guinée",
    "adresse": "Cité de l'Air (Aéroport), Conakry",
    "telephones": "+224 610 93 55 24 / +224 627 17 13 97",
    "email": "trillionnx@gmail.com",
    "gerant": "Alseny Camara",
}
MODES = {
    "especes": "Espèces",
    "mobile_money": "Mobile Money (Orange Money / MTN)",
    "virement": "Virement bancaire",
    "cheque": "Chèque",
}
_MODES_DETAIL = {
    "especes": "en espèces",
    "mobile_money": "par Mobile Money",
    "virement": "par virement bancaire",
    "cheque": "par chèque",
}
_JOURS = ["lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"]

VERT = HexColor("#1f9d6b")
OR = HexColor("#d4af37")
GRIS = HexColor("#6b6f73")
GRIS_CLAIR = HexColor("#f1f3f2")
BORD = HexColor("#d5d8da")
NOIR = HexColor("#121417")
H = A4[1]


def _date(d: str | date) -> date:
    return d if isinstance(d, date) else date.fromisoformat(str(d)[:10])


def detail_paiements(paiements: list[dict[str, Any]]) -> str:
    morceaux = []
    for p in paiements:
        jour = _date(p["date_paiement"])
        morceaux.append(
            f"{gnf(p['montant_gnf'])} GNF payés {_MODES_DETAIL[p['mode']]} "
            f"le {_JOURS[jour.weekday()]} {jour:%d/%m/%Y}"
        )
    return "Détail : " + " ; ".join(morceaux) + "." if morceaux else ""


class _Page:
    """Petit outil de dessin : coordonnées mesurées depuis le HAUT de la page (comme le modèle)."""

    def __init__(self, c: Canvas) -> None:
        self.c = c

    def texte(
        self,
        x: float,
        y: float,
        s: str,
        police: str = "Helvetica",
        taille: float = 8.2,
        couleur: Any = NOIR,
        ancre: str = "gauche",
    ) -> None:
        self.c.setFont(police, taille)
        self.c.setFillColor(couleur)
        if ancre == "droite":
            self.c.drawRightString(x, H - y, s)
        elif ancre == "centre":
            self.c.drawCentredString(x, H - y, s)
        else:
            self.c.drawString(x, H - y, s)

    def champ(self, x: float, y: float, etiquette: str, valeur: str, taille: float = 8.2) -> None:
        self.texte(x, y, etiquette, "Helvetica-Bold", taille)
        largeur = self.c.stringWidth(etiquette, "Helvetica-Bold", taille)
        self.texte(x + largeur + 2.5, y, valeur, "Helvetica", taille)

    def cadre(
        self, x: float, haut: float, larg: float, bas: float, bord: Any = BORD, fond: Any = None
    ) -> None:
        self.c.setStrokeColor(bord)
        self.c.setLineWidth(0.6)
        if fond is not None:
            self.c.setFillColor(fond)
        self.c.rect(x, H - bas, larg, bas - haut, stroke=1, fill=1 if fond is not None else 0)

    def trait(self, x1: float, y: float, x2: float, couleur: Any, epaisseur: float) -> None:
        self.c.setStrokeColor(couleur)
        self.c.setLineWidth(epaisseur)
        self.c.line(x1, H - y, x2, H - y)

    def image(self, chemin: Path, x: float, haut: float, larg: float, bas: float) -> None:
        if chemin.is_file():
            self.c.drawImage(
                ImageReader(str(chemin)),
                x,
                H - bas,
                larg,
                bas - haut,
                mask="auto",
                preserveAspectRatio=True,
            )

    def case(self, x: float, y: float, cochee: bool) -> None:
        self.c.setStrokeColor(NOIR)
        self.c.setLineWidth(0.6)
        self.c.rect(x, H - y - 0.5, 6.5, 6.5, stroke=1, fill=0)
        if cochee:
            self.c.line(x, H - y - 0.5, x + 6.5, H - y + 6)
            self.c.line(x, H - y + 6, x + 6.5, H - y - 0.5)


def rendre_pdf(
    facture: dict[str, Any],
    produit: dict[str, Any],
    paiements: list[dict[str, Any]],
    dossier_images: Path,
    conditions: str = "",
) -> bytes:
    """Dessine la facture sur le modèle TRILLIONX (A4, une page)."""
    tampon = io.BytesIO()
    c = Canvas(tampon, pagesize=A4)
    c.setTitle(facture.get("numero") or "Facture TRILLIONX (brouillon)")
    c.setAuthor("TRILLIONX")
    p = _Page(c)
    proforma = facture["nature"] == "proforma"
    emise = facture["statut"] == "emise"
    actifs = [x for x in paiements if not x.get("annule_le")]
    paye = sum(x["montant_gnf"] for x in actifs)
    net = facture["net_a_payer"]

    # En-tête
    p.cadre(31, 21, 536, 140, bord=GRIS_CLAIR, fond=GRIS_CLAIR)
    p.image(dossier_images / "logo_trillionx.png", 37, 25, 89, 102)
    code = (produit.get("code") or "").lower()
    if code:
        p.image(dossier_images / f"logo_{code}.png", 519, 43, 31, 75)
    p.texte(37, 112, EMETTEUR["nom"], "Helvetica-Bold", 8)
    p.texte(37, 123, EMETTEUR["slogan"], "Helvetica-BoldOblique", 6.8, GRIS)
    p.texte(37, 133.5, EMETTEUR["adresse_longue"], taille=6.5, couleur=GRIS)
    titre = "FACTURE PROFORMA N° : " if proforma else "FACTURE N° : "
    p.texte(
        552,
        87,
        titre + (facture.get("numero") or "BROUILLON"),
        "Helvetica-Bold",
        9.3,
        VERT,
        "droite",
    )
    if facture.get("reference_projet"):
        p.texte(
            552,
            99.5,
            "Référence projet : " + facture["reference_projet"],
            taille=6.6,
            couleur=GRIS,
            ancre="droite",
        )
    mention = "FACTURE PROFORMA" if proforma else "FACTURE DÉFINITIVE"
    p.texte(552, 115, mention, "Helvetica-Bold", 7.6, VERT, "droite")
    p.trait(31, 162, 567, OR, 2.2)

    # Émetteur et client
    p.cadre(31, 174.5, 256, 267.5)
    p.cadre(302, 174.5, 256, 267.5)
    p.texte(39.5, 190, "ÉMETTEUR", "Helvetica-Bold", 7.8, VERT)
    for i, (etiquette, valeur) in enumerate(
        [
            ("Entreprise :", EMETTEUR["nom"]),
            ("Adresse :", EMETTEUR["adresse"]),
            ("Téléphone :", EMETTEUR["telephones"]),
            ("Email :", EMETTEUR["email"]),
            ("Gérant :", EMETTEUR["gerant"]),
        ]
    ):
        p.champ(39.5, 204.5 + i * 12.6, etiquette, valeur)
    p.texte(310.5, 190, "CLIENT / FACTURÉ À", "Helvetica-Bold", 7.8, VERT)
    client = [
        ("Responsable :", facture.get("client_responsable") or ""),
        (
            produit.get("facture_libelle_client", "Nom de l'établissement") + " :",
            facture["client_nom"],
        ),
        ("Adresse :", facture.get("client_adresse") or ""),
        ("Ville / Pays :", facture.get("client_ville_pays") or ""),
        ("Téléphone :", facture.get("client_telephone") or ""),
    ]
    for i, (etiquette, valeur) in enumerate(client):
        p.champ(310.5, 204.5 + i * 12.6, etiquette, valeur[:60])
    jour = _date(facture["date_facture"])
    p.champ(37, 279.5, "Date de facture :", f"{jour:%d / %m / %Y}")
    if proforma and facture.get("valide_jusqu_au"):
        fin = _date(facture["valide_jusqu_au"])
        p.champ(165, 279.5, "Valable jusqu'au :", f"{fin:%d / %m / %Y}")
    p.champ(301, 279.5, "Devise :", "Franc Guinéen (GNF)")
    if facture.get("objet"):
        objet = simpleSplit("Objet : " + facture["objet"], "Helvetica-Oblique", 7.4, 530)
        for i, ligne in enumerate(objet[:2]):
            p.texte(31, 305 + i * 9.5, ligne, "Helvetica-Oblique", 7.4, GRIS)

    # Lignes
    cols = [31, 86.7, 302.8, 348, 433.5, 558]
    haut = 318 + (9.5 if len(facture.get("objet") or "") > 120 else 0)
    c.setFillColor(NOIR)
    c.rect(cols[0], H - haut - 22, cols[-1] - cols[0], 22, stroke=0, fill=1)
    for i, (entete, ancre) in enumerate(
        [
            ("Code", "centre"),
            ("Désignation", "gauche"),
            ("Qté", "centre"),
            ("PU (GNF)", "droite"),
            ("Montant (GNF)", "droite"),
        ]
    ):
        x = {
            "centre": (cols[i] + cols[i + 1]) / 2,
            "gauche": cols[i] + 6,
            "droite": cols[i + 1] - 6,
        }[ancre]
        p.texte(x, haut + 14, entete, "Helvetica-Bold", 7.6, white, ancre)
    y = haut + 22
    for ligne in facture["lignes"]:
        designation = simpleSplit(ligne["designation"], "Helvetica", 7.6, cols[2] - cols[1] - 12)[
            :3
        ]
        hauteur = max(31.5, 12 + 9.5 * len(designation))
        p.cadre(cols[0], y, cols[-1] - cols[0], y + hauteur, bord=NOIR)
        for x in cols[1:-1]:
            c.setStrokeColor(NOIR)
            c.line(x, H - y, x, H - y - hauteur)
        milieu = y + hauteur / 2 + 2.6
        p.texte((cols[0] + cols[1]) / 2, milieu, ligne["code"], taille=7.6, ancre="centre")
        debut = milieu - (len(designation) - 1) * 4.75
        for i, morceau in enumerate(designation):
            p.texte(cols[1] + 6, debut + i * 9.5, morceau, taille=7.6)
        p.texte((cols[2] + cols[3]) / 2, milieu, str(ligne["quantite"]), taille=7.6, ancre="centre")
        p.texte(cols[4] - 6, milieu, gnf(ligne["pu_gnf"]), taille=7.6, ancre="droite")
        p.texte(cols[5] - 6, milieu, gnf(ligne["montant_gnf"]), taille=7.6, ancre="droite")
        y += hauteur

    # Totaux
    t = max(y + 22, 424)
    brut = facture["montant_brut"]
    remise = brut - net
    lignes_totaux = [("Montant Brut", f"{gnf(brut)} GNF")]
    if remise > 0:
        taux = f"{float(facture.get('remise_pct') or 0):g}".replace(".", ",")
        lignes_totaux.append((f"Remise ({taux} %)", f"- {gnf(remise)} GNF"))
    lignes_totaux += [("Total HT", f"{gnf(net)} GNF"), ("TVA (18%)", "0 GNF (exonéré)")]
    decalage = 12.8 * (len(lignes_totaux) - 3)
    p.cadre(358, t, 200, t + 81 + decalage, bord=OR, fond=GRIS_CLAIR)
    for i, (etiquette, valeur) in enumerate(lignes_totaux):
        p.texte(367.5, t + 17 + i * 12.8, etiquette, "Times-Roman", 8, GRIS)
        larg = c.stringWidth(etiquette, "Times-Roman", 8)
        p.texte(367.5 + larg + 9, t + 17 + i * 12.8, valeur, "Times-Roman", 8)
    p.texte(367.5, t + 58 + decalage, "NET À PAYER", "Times-Bold", 8.6, VERT)
    p.texte(367.5, t + 71 + decalage, f"{gnf(net)} GNF", "Times-Bold", 10.8, VERT)
    t += decalage
    p.texte(
        31,
        t + 98,
        "Arrêtée à la somme de : " + montant_en_lettres(net),
        "Helvetica-Oblique",
        7.6,
        GRIS,
    )

    # Paiement
    b = t + 120
    p.cadre(31, b, 527, b + 68, fond=HexColor("#fafbfb"))
    p.texte(41.5, b + 15, "PAIEMENT", "Helvetica-Bold", 7.8, VERT)
    modes_utilises = {x["mode"] for x in actifs}
    x = 41.5
    for mode, libelle in MODES.items():
        p.case(x, b + 34.5, mode in modes_utilises)
        p.texte(x + 9.5, b + 34.5, libelle, taille=7.8)
        x += 9.5 + c.stringWidth(libelle, "Helvetica", 7.8) + 13.5
    if proforma:
        p.texte(41.5, b + 50, "Conditions de paiement :", "Times-Bold", 8.6)
        cond = simpleSplit(conditions or "Selon la formule choisie.", "Times-Roman", 8.2, 400)
        for i, morceau in enumerate(cond[:2]):
            p.texte(140, b + 50 + i * 10, morceau, "Times-Roman", 8.2)
    else:
        p.texte(41.5, b + 50, "Montant payé :", "Times-Bold", 8.6)
        p.texte(100, b + 50, f"{gnf(paye)} GNF", "Times-Roman", 8.6)
        p.texte(181.5, b + 50, "Reste à payer :", "Times-Bold", 8.6)
        p.texte(240, b + 50, f"{gnf(net - paye)} GNF", "Times-Bold", 8.6, VERT)
        detail = detail_paiements(actifs)
        if detail:
            p.texte(41.5, b + 60, detail[:150], "Times-Italic", 6.3, GRIS)

    # Signatures
    s = b + 81
    if proforma:
        p.texte(
            31,
            s,
            "Bon pour accord : date, signature et cachet du client.",
            "Helvetica-Oblique",
            6.3,
            GRIS,
        )
    else:
        p.texte(
            31,
            s,
            "Le client reconnaît avoir reçu le produit et/ou le service facturé ci-dessus.",
            "Helvetica-Oblique",
            6.3,
            GRIS,
        )
    p.texte(37, s + 42, "Signature du client", "Helvetica-Bold", 7.6)
    p.trait(37, s + 86, 167, NOIR, 0.5)
    p.texte(
        301, s + 32, "Cachet & Signature du Gérant : " + EMETTEUR["gerant"], "Helvetica-Bold", 7.6
    )
    if emise:  # jamais de cachet ni de signature sans approbation
        p.image(dossier_images / "cachet_signature.png", 300, s + 36, 157, s + 96)
    else:
        c.saveState()
        c.setFillColor(HexColor("#c0392b"))
        c.setFillAlpha(0.12)
        c.setFont("Helvetica-Bold", 46)
        c.translate(A4[0] / 2, H / 2)
        c.rotate(35)
        c.drawCentredString(0, 0, "BROUILLON – NON VALABLE")
        c.restoreState()

    # Pied de page
    p.trait(31, 776.5, 567, OR, 0.8)
    p.texte(A4[0] / 2, 801.5, EMETTEUR["nom"], "Helvetica-Bold", 7, VERT, "centre")
    p.texte(
        A4[0] / 2,
        811,
        f"{EMETTEUR['slogan']} — {EMETTEUR['adresse_longue']}",
        taille=5.6,
        couleur=GRIS,
        ancre="centre",
    )
    p.texte(
        A4[0] / 2,
        819.5,
        f"Contact : {EMETTEUR['telephones']} · Email : {EMETTEUR['email']}",
        taille=5.6,
        couleur=GRIS,
        ancre="centre",
    )
    p.texte(
        A4[0] / 2,
        827.5,
        f"{produit.get('name', '')} – Développé par TRILLIONX",
        "Helvetica-Oblique",
        5.6,
        OR,
        "centre",
    )
    c.showPage()
    c.save()
    return tampon.getvalue()


def texte_cherchable(facture: dict[str, Any], produit: dict[str, Any]) -> str:
    """Texte indexé dans l'archive (recherche plein texte)."""
    lignes = " ; ".join(f"{x['code']} {x['designation']}" for x in facture["lignes"])
    return " ".join(
        str(v)
        for v in (
            facture.get("numero"),
            "proforma" if facture["nature"] == "proforma" else "facture définitive",
            produit.get("name"),
            facture.get("reference_projet"),
            facture.get("client_responsable"),
            facture["client_nom"],
            facture.get("client_adresse"),
            facture.get("client_ville_pays"),
            facture.get("client_telephone"),
            facture.get("objet"),
            lignes,
            f"{gnf(facture['net_a_payer'])} GNF",
        )
        if v
    )
