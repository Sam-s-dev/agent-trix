"""Modèles de messages approuvés et vérification des conversations Gmail.

Un envoi fondé sur un modèle approuvé peut être « moyen » (il part seul après le délai
d'annulation) si toutes les autres règles sont respectées. Pour que ce soit sûr :
- le texte vient du modèle tel qu'approuvé : l'empreinte est revérifiée avant chaque envoi ;
- les variables sont remplies PAR LE SERVEUR à partir du CRM et du profil, jamais par le modèle
  IA ni par le client : personne ne peut glisser de texte libre dans un message « approuvé » ;
- le destinataire doit être un contact que le demandeur voit dans le CRM.

Une réponse dans une conversation Gmail compte comme « conversation existante » seulement si le
serveur constate, dans Gmail, que chaque destinataire participe déjà à ce fil.
"""

import hashlib
import re
from typing import Any

from app.agent.service import ActionRefusee, _connexion_entreprise, proposer_action
from app.core.auth import MembreConnecte
from app.core.securite import normaliser_email
from app.core.supabase import Supabase
from app.integrations import composio_client
from app.integrations.composio_client import ErreurOutil, OutilIndisponible

VARIABLES = ("prenom", "nom_complet", "entreprise", "mon_prenom")
_VARIABLE = re.compile(r"\{\{(\w+)\}\}")
_FIL = re.compile(r"^[0-9a-fA-F]{6,40}$")
_EMAIL = re.compile(r"[A-Za-z0-9._%+'-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
_CHAMPS_PARTICIPANTS = {"sender", "from", "to", "cc", "recipient", "recipients", "delivered-to"}

CHAMPS_MODELE = (
    "id,space_id,name,kind,subject,body,status,content_hash,created_by,approved_by,approved_at,"
    "archived_at,created_at,updated_at"
)


def empreinte(kind: str, subject: str, body: str) -> str:
    """Identique à private.empreinte_modele (base de données)."""
    return hashlib.sha256(f"{kind}\n{subject}\n{body}".encode()).hexdigest()


def variables_inconnues(*textes: str) -> list[str]:
    return sorted({v for t in textes for v in _VARIABLE.findall(t) if v not in VARIABLES})


def _valeur_sure(valeur: str | None) -> str:
    """Une valeur du CRM insérée dans le texte : une seule ligne, sans balise ni variable."""
    propre = re.sub(r"\s+", " ", valeur or "").strip()
    propre = propre.replace("{{", "").replace("}}", "").replace("<", "").replace(">", "")
    return propre[:100]


def rendre(texte: str, valeurs: dict[str, str]) -> str:
    def remplacer(m: re.Match[str]) -> str:
        valeur = valeurs.get(m.group(1), "")
        if not valeur:
            raise ActionRefusee(
                f"Information manquante dans le CRM pour ce message : {m.group(1)}.", 422
            )
        return valeur

    return _VARIABLE.sub(remplacer, texte)


# ------------------------------------------------------------------------------- fil Gmail
def participants_du_fil(donnees: Any) -> set[str]:
    """Adresses lues dans les champs d'en-tête (expéditeur, destinataires), jamais dans le corps."""
    trouvees: set[str] = set()

    def parcourir(valeur: Any, champ: str = "") -> None:
        if isinstance(valeur, dict):
            # En-tête au format Gmail : {"name": "From", "value": "Awa <awa@x.gn>"}
            nom = str(valeur.get("name", "")).lower()
            if nom in _CHAMPS_PARTICIPANTS and isinstance(valeur.get("value"), str):
                trouvees.update(a.lower() for a in _EMAIL.findall(valeur["value"]))
            for cle, v in valeur.items():
                parcourir(v, str(cle).lower())
        elif isinstance(valeur, list):
            for v in valeur:
                parcourir(v, champ)
        elif isinstance(valeur, str) and champ in _CHAMPS_PARTICIPANTS:
            trouvees.update(a.lower() for a in _EMAIL.findall(valeur))

    parcourir(donnees)
    return trouvees


def verifier_fil(sb: Supabase, thread_id: str, adresses: list[str]) -> bool:
    """Vrai seulement si Gmail confirme que chaque destinataire participe déjà à ce fil."""
    if not adresses or not _FIL.fullmatch(thread_id or ""):
        return False
    try:
        connexion = _connexion_entreprise(sb, "gmail")
        donnees = composio_client.get_composio().executer(
            "GMAIL_FETCH_MESSAGE_BY_THREAD_ID",
            {"thread_id": thread_id, "user_id": "me"},
            connexion["composio_connected_account_id"],
            connexion["composio_user_id"],
        )
    except (ErreurOutil, OutilIndisponible):
        return False  # doute → l'envoi demandera une approbation
    return set(adresses) <= participants_du_fil(donnees)


# ------------------------------------------------------------------------------- envoi
def envoyer_modele(
    sb: Supabase,
    membre: MembreConnecte,
    *,
    modele_id: str,
    destinataire: str,
    idempotency_key: str,
    thread_id: str | None = None,
    resume: str | None = None,
    declenche_par_contenu_externe: bool = False,
) -> tuple[dict[str, Any], Any]:
    db = sb.as_user(membre.jeton)
    lignes = db.select("message_templates", {"select": CHAMPS_MODELE, "id": f"eq.{modele_id}"})
    if not lignes:
        raise ActionRefusee("Modèle introuvable.", 404)
    modele = lignes[0]
    if modele["status"] != "approuve" or modele["archived_at"]:
        raise ActionRefusee("Ce modèle n'est pas approuvé : il ne peut pas être utilisé.", 409)
    if empreinte(modele["kind"], modele["subject"], modele["body"]) != modele["content_hash"]:
        raise ActionRefusee("Ce modèle a changé depuis son approbation.", 409)

    try:
        adresse = normaliser_email(destinataire)
    except ValueError as err:
        raise ActionRefusee("Destinataire invalide.", 422) from err
    contacts = db.select(
        "contacts",
        {
            "select": "full_name,company:companies(name)",
            "email": f"eq.{adresse}",
            "archived_at": "is.null",
            "limit": "1",
        },
    )
    if not contacts:
        raise ActionRefusee(
            "Ce destinataire n'est pas parmi vos contacts du CRM : ajoutez-le d'abord.", 422
        )
    contact = contacts[0]
    fiche = db.select("members", {"select": "full_name", "id": f"eq.{membre.id}"})
    nom_complet = _valeur_sure(contact["full_name"])
    valeurs = {
        "prenom": nom_complet.split(" ")[0] if nom_complet else "",
        "nom_complet": nom_complet,
        "entreprise": _valeur_sure((contact.get("company") or {}).get("name")),
        "mon_prenom": _valeur_sure(fiche[0]["full_name"]).split(" ")[0] if fiche else "",
    }
    objet = rendre(modele["subject"], valeurs)
    corps = rendre(modele["body"], valeurs)

    conversation_existante = False
    if modele["kind"] == "reponse":
        if not thread_id or not _FIL.fullmatch(thread_id):
            raise ActionRefusee("Indiquez la conversation Gmail à laquelle répondre.", 422)
        outil = "GMAIL_REPLY_TO_THREAD"
        payload = {"thread_id": thread_id, "recipient_email": adresse, "message_body": corps}
        conversation_existante = verifier_fil(sb, thread_id, [adresse])
    else:
        outil = "GMAIL_SEND_EMAIL"
        payload = {"recipient_email": adresse, "subject": objet, "body": corps}

    return proposer_action(
        sb,
        membre,
        outil=outil,
        espace=modele["space_id"],
        resume=(resume or f"Modèle « {modele['name']} » pour {adresse}")[:300],
        raison=f"Modèle approuvé {modele['id']}",
        payload=payload,
        idempotency_key=idempotency_key,
        modele_approuve=True,
        conversation_existante=conversation_existante,
        declenche_par_contenu_externe=declenche_par_contenu_externe,
    )
