"""Proposer et exécuter les actions de TRIX.

Ordre des contrôles pour une proposition :
  1. l'outil est dans la liste blanche ;
  2. le membre a le droit d'agir dans l'espace (TRIX hérite de son rôle) ;
  3. le serveur classe l'action (politique.py) ;
  4. la base enregistre, applique ses garde-fous (pause, plafonds…) et fixe le statut ;
  5. une action « petite » est exécutée tout de suite ; les autres attendent (délai, approbation).
L'exécution est toujours autorisée par la base au dernier moment (commencer_execution).
"""

import json
import logging
import re
from collections.abc import Callable
from datetime import UTC, datetime
from typing import Any

from app.agent.outils import OUTILS
from app.agent.politique import Classement, Contexte, Destinataire, classer
from app.core.auth import MembreConnecte
from app.core.config import get_settings
from app.core.securite import normaliser_email
from app.core.supabase import ErreurBase, Supabase, SupabaseIndisponible
from app.integrations import composio_client
from app.integrations.composio_client import ErreurOutil, OutilIndisponible

log = logging.getLogger("trix.agent")

CHAMPS_ACTION = (
    "id,requested_by,tool,space_id,summary,reason,payload,payload_hash,level,level_reasons,"
    "status,recipients,external_trigger,execute_after,expires_at,decided_by,decided_at,"
    "decision_comment,attempts,executed_at,error,created_at,updated_at"
)
CHAMPS_ACTION_RESULTAT = CHAMPS_ACTION + ",result"


class ActionRefusee(Exception):
    def __init__(self, message: str, statut_http: int = 403) -> None:
        super().__init__(message)
        self.message = message
        self.statut_http = statut_http


# ------------------------------------------------------------------------------- exécuteurs
Executeur = Callable[[Supabase, dict[str, Any]], dict[str, Any]]
ENVOIS_DE_TEST: list[dict[str, Any]] = []
TAILLE_MAX_RESULTAT = 50_000  # octets gardés dans la base ; au-delà, seulement un résumé


def _executeur_test(_: Supabase, payload: dict[str, Any]) -> dict[str, Any]:
    if get_settings().is_production:
        raise RuntimeError("Outil de test interdit en production.")
    ENVOIS_DE_TEST.append(payload)
    return {"envoye": True, "numero": len(ENVOIS_DE_TEST)}


def _connexion_entreprise(sb: Supabase, toolkit: str) -> dict[str, Any]:
    lignes = sb.system.select(
        "integrations",
        {
            "select": "id,status,composio_connected_account_id,composio_user_id",
            "toolkit": f"eq.{toolkit}",
            "kind": "eq.entreprise",
        },
    )
    if (
        not lignes
        or lignes[0]["status"] != "actif"
        or not lignes[0]["composio_connected_account_id"]
    ):
        raise ErreurOutil(
            f"La connexion {toolkit} n'est pas active. Reconnectez-la pour que TRIX reprenne."
        )
    return lignes[0]


def _executeur_composio(outil: str, toolkit: str) -> Executeur:
    def executer(sb: Supabase, payload: dict[str, Any]) -> dict[str, Any]:
        connexion = _connexion_entreprise(sb, toolkit)
        arguments = dict(payload)
        if toolkit == "gmail":
            # Toujours la boîte connectée elle-même (jamais une délégation vers une autre).
            arguments["user_id"] = "me"
        try:
            donnees = composio_client.get_composio().executer(
                outil,
                arguments,
                connexion["composio_connected_account_id"],
                connexion["composio_user_id"],
            )
        except ErreurOutil as exc:
            if exc.connexion_expiree:
                sb.system.update(
                    "integrations",
                    {"id": f"eq.{connexion['id']}"},
                    {"status": "a_reconnecter", "last_error": str(exc)[:500]},
                )
            raise
        sb.system.update(
            "integrations",
            {"id": f"eq.{connexion['id']}"},
            {"last_activity_at": datetime.now(UTC).isoformat(), "last_error": None},
        )
        return donnees

    return executer


# Tous les outils Composio autorisés (jamais les interdits : ils n'ont pas d'exécuteur).
EXECUTEURS: dict[str, Executeur] = {
    "trix.test_envoi": _executeur_test,
    **{
        nom: _executeur_composio(nom, o.toolkit)
        for nom, o in OUTILS.items()
        if o.toolkit and o.niveau_base != "interdit"
    },
}


# ------------------------------------------------------------------------------- proposer
def extraire_destinataires(outil: str, payload: dict[str, Any]) -> list[str]:
    """Adresses lues DANS le contenu (jamais une liste fournie à part). Adresse invalide → refus."""
    adresses: set[str] = set()
    for champ in OUTILS[outil].champs_destinataires:
        valeur = payload.get(champ)
        if valeur is None:
            continue
        for element in valeur if isinstance(valeur, list) else [valeur]:
            # Google accepte aussi {"email": "…"} (ex. invités d'un événement).
            brut = element.get("email") if isinstance(element, dict) else element
            if not isinstance(brut, str):
                raise ActionRefusee("Destinataire invalide.", 422)
            for morceau in brut.replace(";", ",").split(","):
                if morceau.strip():
                    try:
                        adresses.add(normaliser_email(morceau))
                    except ValueError as err:
                        raise ActionRefusee("Destinataire invalide.", 422) from err
    return sorted(adresses)


def texte_du_contenu(valeur: Any) -> str:
    """Tout le texte du contenu, pour l'analyse (argent, engagement)."""
    if isinstance(valeur, str):
        return valeur
    if isinstance(valeur, dict):
        return " ".join(texte_du_contenu(v) for v in valeur.values())
    if isinstance(valeur, list):
        return " ".join(texte_du_contenu(v) for v in valeur)
    return ""


def _destinataires(
    sb: Supabase, membre: MembreConnecte, adresses: list[str]
) -> tuple[Destinataire, ...]:
    """Connu = présent parmi les contacts QUE LE MEMBRE PEUT VOIR (un commercial n'écrit pas aux
    contacts d'un collègue sans approbation)."""
    if not adresses:
        return ()
    lignes = sb.as_user(membre.jeton).select(
        "contacts",
        {
            "select": "email,consent",
            "archived_at": "is.null",
            "email": "in.(" + ",".join(f'"{a}"' for a in adresses) + ")",
        },
    )
    connus = {ligne["email"]: ligne["consent"] for ligne in lignes}
    return tuple(
        Destinataire(adresse=a, connu=a in connus, consentement=connus.get(a, "inconnu"))
        for a in adresses
    )


def proposer_action(
    sb: Supabase,
    membre: MembreConnecte,
    *,
    outil: str,
    espace: str,
    resume: str,
    payload: dict[str, Any],
    idempotency_key: str,
    raison: str = "",
    # Les deux indicateurs suivants abaissent le niveau d'un envoi : ils ne doivent venir QUE de
    # vérifications faites par le serveur (modèles approuvés, fil Gmail existant), jamais du client.
    modele_approuve: bool = False,
    conversation_existante: bool = False,
    declenche_par_contenu_externe: bool = False,
) -> tuple[dict[str, Any], Classement]:
    if outil not in OUTILS or (outil.startswith("trix.test") and get_settings().is_production):
        raise ActionRefusee("Cet outil n'est pas autorisé pour TRIX.")
    adresses = extraire_destinataires(outil, payload)

    db = sb.as_user(membre.jeton)
    try:
        acces = db.rpc("mon_acces", {"p_espace": espace})
        reglages = db.select("agent_settings", {"select": "paused,max_destinataires_moyen"})
    except ErreurBase as err:
        raise ActionRefusee("Votre rôle ne permet pas cette action.") from err
    if acces not in ("limite", "total"):
        raise ActionRefusee("Votre rôle ne permet pas cette action.")
    if not reglages:
        raise ActionRefusee("Votre rôle ne permet pas cette action.")
    if reglages[0]["paused"]:
        raise ActionRefusee("TRIX est en pause. Rien n'est envoyé ni modifié.", 409)

    classement = classer(
        outil,
        Contexte(
            destinataires=_destinataires(sb, membre, adresses),
            declenche_par_contenu_externe=declenche_par_contenu_externe,
            modele_approuve=modele_approuve,
            conversation_existante=conversation_existante,
            texte=f"{resume} {texte_du_contenu(payload)}",
            max_destinataires_moyen=reglages[0]["max_destinataires_moyen"],
            pieces_jointes=bool(payload.get("attachment")),
            expediteur_modifie=bool(payload.get("from_email")),
        ),
    )
    ligne = {
        "requested_by": membre.id,
        "tool": outil,
        "space_id": espace,
        "summary": resume,
        "reason": raison,
        "payload": payload,
        "level": classement.niveau,
        "level_reasons": classement.raisons,
        "recipients": adresses,
        "external_trigger": declenche_par_contenu_externe and OUTILS[outil].envoi_externe,
        "idempotency_key": idempotency_key,
    }
    try:
        action = sb.system.insert("agent_actions", ligne)[0]
    except ErreurBase as err:
        if err.code == "23505":  # même demande reçue deux fois : elle n'est jouée qu'une fois
            existante = sb.system.select(
                "agent_actions",
                {"select": CHAMPS_ACTION, "idempotency_key": f"eq.{idempotency_key}"},
            )
            if existante and existante[0]["requested_by"] == membre.id:
                return existante[0], classement
            raise ActionRefusee("Clé d'idempotence déjà utilisée.", 409) from err
        if err.code == "P0001" and "pause" in err.message:
            raise ActionRefusee("TRIX est en pause. Rien n'est envoyé ni modifié.", 409) from err
        raise

    if action["status"] == "prete":
        executer_action(sb, action["id"])
        action = sb.system.select(
            "agent_actions", {"select": CHAMPS_ACTION, "id": f"eq.{action['id']}"}
        )[0]
    return action, classement


# ------------------------------------------------------------------------------- exécuter
def _taille(valeur: Any) -> int:
    return len(json.dumps(valeur, ensure_ascii=False, default=str).encode("utf-8"))


def reduire(valeur: Any, texte_max: int = 2000, liste_max: int = 20) -> Any:
    """Garde la structure d'un gros résultat en raccourcissant les textes et les listes."""
    if isinstance(valeur, str):
        return valeur if len(valeur) <= texte_max else valeur[:texte_max] + " […]"
    if isinstance(valeur, dict):
        return {k: reduire(v, texte_max, liste_max) for k, v in valeur.items()}
    if isinstance(valeur, list):
        return [reduire(v, texte_max, liste_max) for v in valeur[:liste_max]]
    return valeur


_URL = re.compile(r"https?://\S+")
_ESPACES = re.compile(r"\s+")


def reduire_mails(resultat: Any) -> Any:
    """Gmail renvoie chaque mail en entier (HTML, en-têtes, pièces : des centaines de Ko). On ne
    garde que l'utile : expéditeur, destinataire, objet, date et un aperçu propre, plus long
    quand il y a peu de mails (lecture d'un fil). Jamais de pièce jointe. Sans effet sur un
    résultat déjà réduit."""
    if not isinstance(resultat, dict) or not isinstance(resultat.get("messages"), list):
        return resultat
    messages = [m for m in resultat["messages"] if isinstance(m, dict)]
    if messages and all("expediteur" in m for m in messages):
        return resultat
    longueur = max(400, 4500 // max(len(messages), 1))
    reduits = []
    for m in messages:
        apercu = m.get("messageText") or (m.get("preview") or {}).get("body") or ""
        apercu = _ESPACES.sub(" ", _URL.sub("[lien]", str(apercu))).strip()
        reduits.append(
            {
                "messageId": m.get("messageId"),
                "threadId": m.get("threadId"),
                "expediteur": m.get("sender"),
                "destinataire": m.get("to"),
                "objet": m.get("subject"),
                "date": m.get("messageTimestamp"),
                "non_lu": "UNREAD" in (m.get("labelIds") or []),
                "pieces_jointes": len(m.get("attachmentList") or []),
                "apercu": apercu[:longueur] + ("…" if len(apercu) > longueur else ""),
            }
        )
    return {"messages": reduits}


def alleger(resultat: Any) -> Any:
    """Réduit un résultat d'outil avant de le conserver, en gardant toujours l'utile : mails
    résumés, puis textes et listes raccourcis de plus en plus fort."""
    resultat = reduire_mails(resultat)
    for texte_max, liste_max in ((2000, 20), (500, 15), (200, 10)):
        if _taille(resultat) <= TAILLE_MAX_RESULTAT:
            return resultat
        resultat = reduire(resultat, texte_max, liste_max)
    if _taille(resultat) <= TAILLE_MAX_RESULTAT:
        return resultat
    cles = sorted(resultat)[:20] if isinstance(resultat, dict) else []
    return {"resume": "résultat volumineux non conservé", "cles": cles}


def executer_action(sb: Supabase, action_id: str) -> str:
    """Exécute une action si la base l'autorise. Renvoie le statut final ou la raison du refus."""
    autorisation = sb.system.rpc("commencer_execution", {"p_action_id": action_id})
    if not autorisation.get("ok"):
        return str(autorisation.get("raison"))

    executeur = EXECUTEURS.get(autorisation["tool"])
    if executeur is None:
        return sb.system.rpc(
            "terminer_execution",
            {
                "p_action_id": action_id,
                "p_succes": False,
                "p_erreur": "Outil pas encore branché.",
                "p_reessayer": False,
            },
        )
    try:
        resultat = executeur(sb, autorisation["payload"])
    except ErreurOutil as exc:
        return sb.system.rpc(
            "terminer_execution",
            {
                "p_action_id": action_id,
                "p_succes": False,
                "p_erreur": str(exc)[:500],
                "p_reessayer": False,
            },
        )
    except OutilIndisponible as exc:
        log.warning("Outil indisponible pour %s : %s", action_id, exc)
        return sb.system.rpc(
            "terminer_execution",
            {
                "p_action_id": action_id,
                "p_succes": False,
                "p_erreur": "L'outil ne répond pas. Nous réessayons.",
                "p_reessayer": True,
            },
        )
    except Exception as exc:  # noqa: BLE001 — aucune erreur d'outil ne doit rester « en cours »
        log.error("Échec de l'action %s : %s", action_id, type(exc).__name__)
        return sb.system.rpc(
            "terminer_execution",
            {
                "p_action_id": action_id,
                "p_succes": False,
                "p_erreur": f"Échec : {type(exc).__name__}",
                "p_reessayer": False,
            },
        )
    resultat = alleger(resultat)
    return sb.system.rpc(
        "terminer_execution", {"p_action_id": action_id, "p_succes": True, "p_resultat": resultat}
    )


def traiter_file(sb: Supabase, lot: int = 50) -> dict[str, Any]:
    """Tâche de fond : exécute les actions dues, puis rappels, escalades et expirations."""
    maintenant = datetime.now(UTC).isoformat()
    try:
        dues = sb.system.select(
            "agent_actions",
            {
                "select": "id",
                "or": "(status.in.(prete,approuvee,a_reessayer),"
                f"and(status.eq.programmee,execute_after.lte.{maintenant}))",
                "order": "created_at",
                "limit": str(lot),
            },
        )
    except (ErreurBase, SupabaseIndisponible) as exc:
        log.error("File d'actions illisible : %s", exc)
        return {"erreur": "file illisible"}
    resultats = [executer_action(sb, ligne["id"]) for ligne in dues]
    echeances = sb.system.rpc("traiter_echeances", {})
    return {"traitees": len(resultats), "echeances": echeances}
