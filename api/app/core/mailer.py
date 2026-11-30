"""Envoi d'e-mails par SMTP : un service externe en production, la boîte de test en local."""

import smtplib
import ssl
from dataclasses import dataclass
from email.message import EmailMessage
from functools import lru_cache
from typing import Protocol

from app.core.config import Settings, get_settings


@dataclass(frozen=True)
class Email:
    destinataire: str
    sujet: str
    texte: str
    html: str


class EnvoiImpossible(Exception):
    """L'e-mail n'a pas pu être remis au serveur d'envoi."""


class Mailer(Protocol):
    def envoyer(self, email: Email) -> None: ...


class SmtpMailer:
    def __init__(self, settings: Settings) -> None:
        if not settings.smtp_host:
            raise EnvoiImpossible("SMTP non configuré")
        self._s = settings

    def envoyer(self, email: Email) -> None:
        message = EmailMessage()
        message["From"] = self._s.smtp_from
        message["To"] = email.destinataire
        message["Subject"] = email.sujet
        message.set_content(email.texte)
        message.add_alternative(email.html, subtype="html")

        contexte = ssl.create_default_context()
        try:
            if self._s.smtp_security == "ssl":
                serveur = smtplib.SMTP_SSL(
                    self._s.smtp_host, self._s.smtp_port, timeout=10, context=contexte
                )
            else:
                serveur = smtplib.SMTP(self._s.smtp_host, self._s.smtp_port, timeout=10)
            with serveur:
                if self._s.smtp_security == "starttls":
                    serveur.starttls(context=contexte)
                if self._s.smtp_username and self._s.smtp_password:
                    serveur.login(self._s.smtp_username, self._s.smtp_password.get_secret_value())
                serveur.send_message(message)
        except (OSError, smtplib.SMTPException) as exc:
            raise EnvoiImpossible(type(exc).__name__) from exc


@lru_cache
def _mailer_partage() -> SmtpMailer:
    return SmtpMailer(get_settings())


def get_mailer() -> Mailer:
    return _mailer_partage()
