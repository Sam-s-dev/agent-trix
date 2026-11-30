"""Textes des e-mails (français, simples, sans promesse)."""

from datetime import datetime
from html import escape

from app.core.mailer import Email


def invitation(destinataire: str, nom_role: str, lien: str, expire_le: datetime) -> Email:
    echeance = expire_le.strftime("%d/%m/%Y à %H:%M (UTC)")
    texte = (
        f"Bonjour,\n\n"
        f"Vous êtes invité à rejoindre l'espace TRILLIONX avec le rôle {nom_role}.\n"
        f"Cliquez sur ce lien pour créer votre compte :\n{lien}\n\n"
        f"Ce lien est personnel et valable jusqu'au {echeance}.\n"
        f"Si vous n'attendiez pas cette invitation, ignorez simplement ce message.\n\n"
        f"TRIX · TRILLIONX"
    )
    html = (
        "<p>Bonjour,</p>"
        f"<p>Vous êtes invité à rejoindre l'espace TRILLIONX avec le rôle "
        f"<strong>{escape(nom_role)}</strong>.</p>"
        f'<p><a href="{escape(lien, quote=True)}">Créer mon compte</a></p>'
        f"<p>Ce lien est personnel et valable jusqu'au {escape(echeance)}.<br>"
        "Si vous n'attendiez pas cette invitation, ignorez simplement ce message.</p>"
        "<p>TRIX · TRILLIONX</p>"
    )
    return Email(
        destinataire=destinataire,
        sujet="Invitation à rejoindre l'espace TRILLIONX",
        texte=texte,
        html=html,
    )
