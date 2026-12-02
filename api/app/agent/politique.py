"""Classement d'une action : petit, moyen, grand ou interdit (décision D5).

Fonction PURE et déterministe : jamais le modèle d'IA. La base de données applique ensuite ses
propres garde-fous, qui ne peuvent que relever le niveau.

Règles pour un envoi vers l'extérieur (jamais « petit ») :
  * un destinataire a refusé d'être contacté            → interdit
  * sinon, s'il y a le moindre problème ci-dessous      → grand (approbation obligatoire)
      - destinataire absent du CRM (parmi les contacts que le demandeur peut voir)
      - consentement non confirmé
      - trop de destinataires
      - le texte parle d'argent ou d'engagement
      - pièce jointe, ou adresse d'expéditeur modifiée
      - ni modèle approuvé, ni réponse dans une conversation existante
      - outil qui demande toujours une approbation (ex. transfert)
  * sinon                                               → moyen (part seul après 5 min)
"""

import re
import unicodedata
from dataclasses import dataclass, field

from app.agent.outils import OUTILS, Niveau

# Heuristique qui ne fait que relever le niveau : un faux positif coûte une approbation,
# jamais un envoi risqué.
_MOTS_ARGENT = re.compile(
    r"\b(prix|tarifs?|remises?|reductions?|rabais|devis|factures?|montants?|paiements?|payer|"
    r"rembours\w*|gnf|fcfa|francs?|dollars?|euros?|contrats?|gratuit\w*|promotions?)\b"
)


@dataclass(frozen=True)
class Destinataire:
    adresse: str
    connu: bool
    consentement: str  # 'oui' | 'non' | 'inconnu'


@dataclass(frozen=True)
class Contexte:
    destinataires: tuple[Destinataire, ...] = ()
    declenche_par_contenu_externe: bool = False
    modele_approuve: bool = False
    conversation_existante: bool = False
    texte: str = ""
    max_destinataires_moyen: int = 5
    pieces_jointes: bool = False
    expediteur_modifie: bool = False


@dataclass
class Classement:
    niveau: Niveau
    raisons: list[str] = field(default_factory=list)


def _normaliser(texte: str) -> str:
    return unicodedata.normalize("NFKD", texte).encode("ascii", "ignore").decode().lower()


def classer(nom_outil: str, ctx: Contexte) -> Classement:
    outil = OUTILS.get(nom_outil)
    if outil is None:
        return Classement("interdit", ["outil inconnu (hors liste blanche)"])
    if outil.niveau_base == "interdit":
        return Classement("interdit", ["action interdite (ex. suppression définitive)"])
    if not outil.envoi_externe:
        return Classement(outil.niveau_base, [f"niveau prévu pour cet outil : {outil.niveau_base}"])
    if outil.envoi_si_destinataires and not ctx.destinataires:
        return Classement(outil.niveau_base, ["aucun destinataire : reste interne"])

    refus = [d.adresse for d in ctx.destinataires if d.consentement == "non"]
    if refus:
        return Classement("interdit", [f"{a} a refusé d'être contacté" for a in refus])

    problemes: list[str] = []
    if not ctx.destinataires:
        problemes.append("destinataire non identifié")
    for d in ctx.destinataires:
        if not d.connu:
            problemes.append(f"{d.adresse} est absent du CRM")
        elif d.consentement != "oui":
            problemes.append(f"consentement de {d.adresse} non confirmé")
    if len(ctx.destinataires) > ctx.max_destinataires_moyen:
        problemes.append(f"plus de {ctx.max_destinataires_moyen} destinataires")
    if _MOTS_ARGENT.search(_normaliser(ctx.texte)):
        problemes.append("le message parle d'argent ou d'engagement")
    if ctx.pieces_jointes:
        problemes.append("le message contient une pièce jointe")
    if ctx.expediteur_modifie:
        problemes.append("l'adresse d'expéditeur est modifiée")
    if not (ctx.modele_approuve or ctx.conversation_existante):
        problemes.append("ni modèle approuvé, ni réponse dans une conversation existante")
    if not outil.peut_etre_moyen:
        problemes.append("cet envoi demande toujours une approbation")

    if problemes:
        return Classement("grand", problemes)
    raisons = ["contact connu et consentant, contenu sans engagement"]
    if ctx.declenche_par_contenu_externe:
        raisons.append("déclenché par un contenu externe")
    return Classement("moyen", raisons)
