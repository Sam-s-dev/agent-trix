"""Outils de sécurité : jetons, empreintes, adresses e-mail, mots de passe."""

import hashlib
import re
import secrets

_EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")


def nouveau_jeton() -> tuple[str, str]:
    """Jeton aléatoire (256 bits) et son empreinte SHA-256. Seule l'empreinte est stockée."""
    jeton = secrets.token_urlsafe(32)
    return jeton, empreinte(jeton)


def empreinte(jeton: str) -> str:
    return hashlib.sha256(jeton.encode("utf-8")).hexdigest()


def normaliser_email(valeur: str) -> str:
    email = valeur.strip().lower()
    if len(email) > 254 or not _EMAIL_RE.match(email):
        raise ValueError("Adresse e-mail invalide.")
    return email


def problemes_mot_de_passe(mot_de_passe: str) -> list[str]:
    """Mêmes exigences que Supabase Auth (config.jsonc). Liste vide = mot de passe accepté."""
    problemes = []
    if len(mot_de_passe) < 12:
        problemes.append("au moins 12 caractères")
    if len(mot_de_passe) > 128:
        problemes.append("au plus 128 caractères")
    if not re.search(r"[a-z]", mot_de_passe):
        problemes.append("une lettre minuscule")
    if not re.search(r"[A-Z]", mot_de_passe):
        problemes.append("une lettre majuscule")
    if not re.search(r"\d", mot_de_passe):
        problemes.append("un chiffre")
    if not re.search(r"[^A-Za-z0-9]", mot_de_passe):
        problemes.append("un symbole")
    return problemes
