"""Registre des outils que TRIX peut demander (liste blanche).

Un outil absent de ce registre est INTERDIT. Les actions interdites (suppressions définitives…)
sont listées pour être refusées explicitement, mais n'ont jamais d'exécuteur.
Niveaux de base issus de l'annexe C du dossier (Gmail, vérifié dans la documentation Composio) :
Automatique → petit · À valider → grand · Interdit → interdit.
"""

from dataclasses import dataclass
from typing import Literal

Niveau = Literal["petit", "moyen", "grand", "interdit"]


@dataclass(frozen=True)
class Outil:
    nom: str
    niveau_base: Niveau
    envoi_externe: bool = False  # écrit à quelqu'un hors de l'équipe
    peut_etre_moyen: bool = (
        False  # envoi qui peut partir seul si toutes les conditions sont réunies
    )
    # Champs du contenu qui contiennent des destinataires : le serveur les extrait lui-même,
    # il ne fait jamais confiance à une liste fournie à part.
    champs_destinataires: tuple[str, ...] = ()
    description: str = ""


# Champs vérifiés dans les schémas Composio (outils Gmail, version 20261125_00) :
# recipient_email (alias « to »), extra_recipients, cc, bcc ; « recipients » pour le transfert.
_DEST_GMAIL = ("recipient_email", "to", "extra_recipients", "cc", "bcc", "recipients")


def _gmail(nom: str, niveau: Niveau, **kw) -> tuple[str, Outil]:
    if kw.get("envoi_externe"):
        kw.setdefault("champs_destinataires", _DEST_GMAIL)
    return nom, Outil(nom=nom, niveau_base=niveau, **kw)


OUTILS: dict[str, Outil] = dict(
    [
        # --- Outil de test (développement uniquement : jamais exécuté en production)
        (
            "trix.test_envoi",
            Outil(
                "trix.test_envoi",
                "moyen",
                envoi_externe=True,
                peut_etre_moyen=True,
                champs_destinataires=("destinataires",),
                description="Envoi fictif pour les tests",
            ),
        ),
        # --- Gmail : lecture, tri, brouillons → petit
        *[
            _gmail(n, "petit")
            for n in (
                "GMAIL_ADD_LABEL_TO_EMAIL",
                "GMAIL_BATCH_MODIFY_MESSAGES",
                "GMAIL_CREATE_EMAIL_DRAFT",
                "GMAIL_CREATE_LABEL",
                "GMAIL_DELETE_DRAFT",
                "GMAIL_FETCH_EMAILS",
                "GMAIL_FETCH_MESSAGE_BY_MESSAGE_ID",
                "GMAIL_FETCH_MESSAGE_BY_THREAD_ID",
                "GMAIL_GET_ATTACHMENT",
                "GMAIL_GET_AUTO_FORWARDING",
                "GMAIL_GET_CONTACTS",
                "GMAIL_GET_DRAFT",
                "GMAIL_GET_FILTER",
                "GMAIL_GET_LABEL",
                "GMAIL_GET_LANGUAGE_SETTINGS",
                "GMAIL_GET_PEOPLE",
                "GMAIL_GET_PROFILE",
                "GMAIL_GET_VACATION_SETTINGS",
                "GMAIL_LIST_CSE_IDENTITIES",
                "GMAIL_LIST_CSE_KEYPAIRS",
                "GMAIL_LIST_DRAFTS",
                "GMAIL_LIST_FILTERS",
                "GMAIL_LIST_FORWARDING_ADDRESSES",
                "GMAIL_LIST_HISTORY",
                "GMAIL_LIST_LABELS",
                "GMAIL_LIST_MESSAGES",
                "GMAIL_LIST_SEND_AS",
                "GMAIL_LIST_SMIME_INFO",
                "GMAIL_LIST_THREADS",
                "GMAIL_MODIFY_THREAD_LABELS",
                "GMAIL_MOVE_THREAD_TO_TRASH",
                "GMAIL_MOVE_TO_TRASH",
                "GMAIL_PATCH_LABEL",
                "GMAIL_REMOVE_LABEL",
                "GMAIL_SEARCH_PEOPLE",
                "GMAIL_SETTINGS_GET_IMAP",
                "GMAIL_SETTINGS_GET_POP",
                "GMAIL_SETTINGS_SEND_AS_GET",
                "GMAIL_UNTRASH_MESSAGE",
                "GMAIL_UNTRASH_THREAD",
                "GMAIL_UPDATE_DRAFT",
                "GMAIL_UPDATE_LABEL",
                "GMAIL_WHO_AM_I",
            )
        ],
        # --- Gmail : envois (moyen possible selon les conditions, sinon grand)
        _gmail("GMAIL_REPLY_TO_THREAD", "grand", envoi_externe=True, peut_etre_moyen=True),
        _gmail("GMAIL_SEND_EMAIL", "grand", envoi_externe=True, peut_etre_moyen=True),
        # Envoi d'un brouillon : le contenu ne contient que son identifiant, l'approbateur ne
        # verrait ni le texte ni les destinataires. Interdit tant que le serveur ne lit pas
        # le brouillon pour le montrer (TRIX utilise GMAIL_SEND_EMAIL à la place).
        _gmail("GMAIL_SEND_DRAFT", "interdit", envoi_externe=True),
        _gmail("GMAIL_FORWARD_MESSAGE", "grand", envoi_externe=True),
        # --- Gmail : réglages → grand
        *[
            _gmail(n, "grand")
            for n in (
                "GMAIL_CREATE_FILTER",
                "GMAIL_DELETE_FILTER",
                "GMAIL_IMPORT_MESSAGE",
                "GMAIL_INSERT_MESSAGE",
                "GMAIL_PATCH_SEND_AS",
                "GMAIL_STOP_WATCH",
                "GMAIL_UPDATE_CONTACT",
                "GMAIL_UPDATE_IMAP_SETTINGS",
                "GMAIL_UPDATE_LANGUAGE_SETTINGS",
                "GMAIL_UPDATE_POP_SETTINGS",
                "GMAIL_UPDATE_SEND_AS",
                "GMAIL_UPDATE_VACATION_SETTINGS",
            )
        ],
        # --- Gmail : suppressions définitives → interdit (seule la corbeille est permise)
        *[
            _gmail(n, "interdit")
            for n in (
                "GMAIL_BATCH_DELETE_MESSAGES",
                "GMAIL_DELETE_LABEL",
                "GMAIL_DELETE_MESSAGE",
                "GMAIL_DELETE_THREAD",
            )
        ],
    ]
)
