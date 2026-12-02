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
    # Vrai : l'outil ne touche l'extérieur QUE s'il a des destinataires (ex. un événement
    # d'agenda sans invité reste interne ; avec des invités, Google leur écrit).
    envoi_si_destinataires: bool = False

    @property
    def toolkit(self) -> str | None:
        return next((tk for prefixe, tk in TOOLKITS.items() if self.nom.startswith(prefixe)), None)


# Préfixe du nom d'outil → boîte à outils Composio (une connexion d'entreprise par boîte).
TOOLKITS = {
    "GMAIL_": "gmail",
    "GOOGLECALENDAR_": "googlecalendar",
    "GOOGLEDRIVE_": "googledrive",
    "GOOGLEDOCS_": "googledocs",
    "GOOGLESHEETS_": "googlesheets",
}


# Champs vérifiés dans les schémas Composio (outils Gmail, version 20261125_00) :
# recipient_email (alias « to »), extra_recipients, cc, bcc ; « recipients » pour le transfert.
_DEST_GMAIL = ("recipient_email", "to", "extra_recipients", "cc", "bcc", "recipients")


def _gmail(nom: str, niveau: Niveau, **kw) -> tuple[str, Outil]:
    if kw.get("envoi_externe"):
        kw.setdefault("champs_destinataires", _DEST_GMAIL)
    return nom, Outil(nom=nom, niveau_base=niveau, **kw)


def _o(nom: str, niveau: Niveau, **kw) -> tuple[str, Outil]:
    return nom, Outil(nom=nom, niveau_base=niveau, **kw)


# Outils Google (étape 9), choisis parmi 261 et vérifiés dans les schémas Composio
# (version 20261125_00). Champs qui touchent l'extérieur : « attendees » (invitations
# d'agenda) et « email_address » (partage Drive). Tout le reste de ces boîtes est interdit.
_GOOGLE: list[tuple[str, Outil]] = [
    # --- Agenda : lecture → petit
    *[
        _o(n, "petit")
        for n in (
            "GOOGLECALENDAR_EVENTS_LIST",
            "GOOGLECALENDAR_EVENTS_GET",
            "GOOGLECALENDAR_FIND_EVENT",
            "GOOGLECALENDAR_FIND_FREE_SLOTS",
            "GOOGLECALENDAR_FREE_BUSY_QUERY",
            "GOOGLECALENDAR_LIST_CALENDARS",
            "GOOGLECALENDAR_GET_CURRENT_DATE_TIME",
        )
    ],
    # Événement : sans invité → petit ; avec invités, Google leur écrit → approbation.
    _o(
        "GOOGLECALENDAR_CREATE_EVENT",
        "petit",
        envoi_externe=True,
        envoi_si_destinataires=True,
        champs_destinataires=("attendees",),
    ),
    # Modifier un événement existant peut prévenir ses invités → toujours une approbation.
    _o("GOOGLECALENDAR_PATCH_EVENT", "grand"),
    _o("GOOGLECALENDAR_UPDATE_EVENT", "grand"),
    # --- Drive
    *[
        _o(n, "petit")
        for n in (
            "GOOGLEDRIVE_FIND_FILE",
            "GOOGLEDRIVE_FIND_FOLDER",
            "GOOGLEDRIVE_LIST_FILES",
            "GOOGLEDRIVE_GET_FILE_METADATA",
            "GOOGLEDRIVE_CREATE_FOLDER",
            "GOOGLEDRIVE_CREATE_FILE_FROM_TEXT",
            "GOOGLEDRIVE_COPY_FILE",
            "GOOGLEDRIVE_MOVE_FILE",
            "GOOGLEDRIVE_TRASH_FILE",  # corbeille : récupérable
            "GOOGLEDRIVE_UNTRASH_FILE",
        )
    ],
    # Partager un fichier = donner accès à quelqu'un → toujours une approbation.
    _o(
        "GOOGLEDRIVE_CREATE_PERMISSION",
        "grand",
        envoi_externe=True,
        champs_destinataires=("email_address",),
    ),
    # --- Docs
    *[
        _o(n, "petit")
        for n in (
            "GOOGLEDOCS_GET_DOCUMENT_BY_ID",
            "GOOGLEDOCS_GET_DOCUMENT_PLAINTEXT",
            "GOOGLEDOCS_SEARCH_DOCUMENTS",
            "GOOGLEDOCS_CREATE_DOCUMENT",
            "GOOGLEDOCS_CREATE_DOCUMENT_MARKDOWN",
            "GOOGLEDOCS_INSERT_TEXT_ACTION",  # ajout seul
        )
    ],
    # Réécrire un document existant → approbation.
    *[
        _o(n, "grand")
        for n in (
            "GOOGLEDOCS_REPLACE_ALL_TEXT",
            "GOOGLEDOCS_UPDATE_DOCUMENT_MARKDOWN",
            "GOOGLEDOCS_UPDATE_EXISTING_DOCUMENT",
        )
    ],
    # --- Sheets
    *[
        _o(n, "petit")
        for n in (
            "GOOGLESHEETS_BATCH_GET",
            "GOOGLESHEETS_VALUES_GET",
            "GOOGLESHEETS_GET_SHEET_NAMES",
            "GOOGLESHEETS_GET_SPREADSHEET_INFO",
            "GOOGLESHEETS_SEARCH_SPREADSHEETS",
            "GOOGLESHEETS_LOOKUP_SPREADSHEET_ROW",
            "GOOGLESHEETS_CREATE_GOOGLE_SHEET1",
            "GOOGLESHEETS_SPREADSHEETS_VALUES_APPEND",  # ajout de lignes
            "GOOGLESHEETS_ADD_SHEET",
        )
    ],
    # Écraser des valeurs existantes → approbation.
    *[
        _o(n, "grand")
        for n in (
            "GOOGLESHEETS_VALUES_UPDATE",
            "GOOGLESHEETS_UPDATE_VALUES_BATCH",
            "GOOGLESHEETS_UPSERT_ROWS",
        )
    ],
    # --- Suppressions définitives et effacements → interdit (refus explicite)
    *[
        _o(n, "interdit")
        for n in (
            "GOOGLECALENDAR_DELETE_EVENT",
            "GOOGLECALENDAR_CLEAR_CALENDAR",
            "GOOGLECALENDAR_CALENDARS_DELETE",
            "GOOGLEDRIVE_DELETE_FILE",
            "GOOGLEDRIVE_GOOGLE_DRIVE_DELETE_FOLDER_OR_FILE_ACTION",
            "GOOGLEDRIVE_EMPTY_TRASH",
            "GOOGLEDRIVE_DELETE_DRIVE",
            "GOOGLEDOCS_DELETE_CONTENT_RANGE",
            "GOOGLEDOCS_DELETE_TAB",
            "GOOGLESHEETS_DELETE_SHEET",
            "GOOGLESHEETS_DELETE_DIMENSION",
            "GOOGLESHEETS_CLEAR_VALUES",
            "GOOGLESHEETS_BATCH_CLEAR_VALUES_BY_DATA_FILTER",
            "GOOGLESHEETS_SPREADSHEETS_VALUES_BATCH_CLEAR",
        )
    ],
]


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
        *_GOOGLE,
    ]
)
