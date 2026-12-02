"""TRIX surveille seul (tâche de fond).

- Résumé du matin : une fois par jour, à l'heure réglée (heure de Conakry = GMT), chaque membre
  reçoit ce qui l'attend : décisions à prendre, opportunités sans suivi, échecs, connexions.
  Calculé par la base selon le rôle de chacun.
- Mails importants : toutes les 15 minutes, les mails non lus venant d'un contact du CRM sont
  signalés au responsable du contact (expéditeur et objet seulement).

Garanties : rien n'est envoyé ni modifié ; aucun contenu n'est transmis au modèle IA ; le bouton
pause arrête tout ; chaque signalement est unique et journalisé. Ces opérations utilisent la clé
système (tâche listée dans core/supabase.py).
"""

import logging
import re
from datetime import UTC, datetime, timedelta
from typing import Any

from app.agent.service import _connexion_entreprise
from app.core.securite import normaliser_email
from app.core.supabase import ErreurBase, Supabase, SupabaseIndisponible
from app.integrations import composio_client
from app.integrations.composio_client import ErreurOutil, OutilIndisponible

log = logging.getLogger("trix.surveillance")

INTERVALLE_MAILS = timedelta(minutes=15)
REQUETE_MAILS = "is:unread newer_than:1d -category:promotions -category:social"
MAX_MAILS = 20
_EMAIL = re.compile(r"[A-Za-z0-9._%+'-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
_CONTROLE = re.compile(r"[\x00-\x1f\x7f]+")


def _dernier_passage(sb: Supabase, kind: str) -> datetime | None:
    lignes = sb.system.select(
        "trix_surveillance", {"select": "derniere_execution", "kind": f"eq.{kind}"}
    )
    return datetime.fromisoformat(lignes[0]["derniere_execution"]) if lignes else None


def _texte_sur(valeur: Any, longueur: int) -> str:
    """Un texte venu de l'extérieur, affiché à un humain : une ligne, sans caractère de contrôle."""
    return _CONTROLE.sub(" ", str(valeur or "")).strip()[:longueur]


def expediteur(message: dict[str, Any]) -> str | None:
    brut = message.get("sender") or message.get("from") or ""
    for en_tete in (message.get("payload") or {}).get("headers") or []:
        if str(en_tete.get("name", "")).lower() == "from":
            brut = en_tete.get("value") or brut
    trouve = _EMAIL.search(str(brut))
    if not trouve:
        return None
    try:
        return normaliser_email(trouve.group(0))
    except ValueError:
        return None


def resume_du_matin(sb: Supabase, reglages: dict[str, Any], maintenant: datetime) -> int | None:
    if maintenant.hour < reglages["resume_quotidien_heure"]:
        return None
    dernier = _dernier_passage(sb, "resume")
    if dernier and dernier.date() == maintenant.date():
        return None
    envoyes = sb.system.rpc("surveillance_resume_quotidien", {})
    sb.system.rpc("surveillance_marquer", {"p_kind": "resume", "p_details": {"envoyes": envoyes}})
    return envoyes


def mails_importants(sb: Supabase, reglages: dict[str, Any], maintenant: datetime) -> int | None:
    if not reglages["surveillance_mails"]:
        return None
    dernier = _dernier_passage(sb, "mail")
    if dernier and maintenant - dernier < INTERVALLE_MAILS:
        return None
    try:
        connexion = _connexion_entreprise(sb, "gmail")
    except ErreurOutil:
        return None  # Gmail non connecté : rien à surveiller
    try:
        donnees = composio_client.get_composio().executer(
            "GMAIL_FETCH_EMAILS",
            {"query": REQUETE_MAILS, "max_results": MAX_MAILS, "user_id": "me"},
            connexion["composio_connected_account_id"],
            connexion["composio_user_id"],
        )
    except (ErreurOutil, OutilIndisponible) as exc:
        log.warning("Surveillance des mails impossible : %s", exc)
        return None

    messages = [m for m in (donnees.get("messages") or [])[:MAX_MAILS] if isinstance(m, dict)]
    par_adresse: dict[str, list[dict[str, Any]]] = {}
    for message in messages:
        adresse = expediteur(message)
        if adresse and message.get("messageId"):
            par_adresse.setdefault(adresse, []).append(message)

    signales = 0
    if par_adresse:
        contacts = sb.system.select(
            "contacts",
            {
                "select": "email,full_name,owner_id",
                "archived_at": "is.null",
                "email": "in.(" + ",".join(f'"{a}"' for a in par_adresse) + ")",
            },
        )
        for contact in contacts:
            for message in par_adresse.get(contact["email"], []):
                objet = _texte_sur(message.get("subject"), 150) or "(sans objet)"
                if sb.system.rpc(
                    "surveillance_signaler",
                    {
                        "p_kind": "mail",
                        "p_ref": _texte_sur(message["messageId"], 200),
                        "p_member": contact["owner_id"],
                        "p_level": "info",
                        "p_title": f"Nouveau mail de {_texte_sur(contact['full_name'], 80)}",
                        "p_body": f"Objet : {objet}",
                    },
                ):
                    signales += 1
    sb.system.rpc(
        "surveillance_marquer",
        {"p_kind": "mail", "p_details": {"lus": len(messages), "signales": signales}},
    )
    return signales


def surveiller(sb: Supabase, maintenant: datetime | None = None) -> dict[str, Any]:
    maintenant = maintenant or datetime.now(UTC)
    try:
        reglages = sb.system.select(
            "agent_settings",
            {"select": "paused,resume_quotidien_heure,surveillance_mails", "id": "eq.1"},
        )[0]
    except (ErreurBase, SupabaseIndisponible, IndexError) as exc:
        log.error("Réglages illisibles : %s", exc)
        return {"erreur": "réglages illisibles"}
    if reglages["paused"]:
        return {"pause": True}  # le bouton pause arrête aussi la surveillance
    return {
        "resume": resume_du_matin(sb, reglages, maintenant),
        "mails": mails_importants(sb, reglages, maintenant),
    }
