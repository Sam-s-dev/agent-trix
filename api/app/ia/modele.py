"""Couche d'adaptation du modèle IA (décision D6 : Groq au départ, Claude possible ensuite).

Le reste de TRIX ne parle qu'à l'interface `ModeleIA` : changer de fournisseur ne touche que
ce fichier. Le modèle ne fait que PROPOSER (texte, appels d'outils) ; il ne décide jamais du
niveau d'une action ni de son exécution.

Deux usages :
- `repondre` : le cerveau (modèle principal, puis modèle de secours s'il ne répond pas) ;
- `score_manipulation` : le détecteur de tentatives de manipulation, appliqué aux contenus
  externes (mails…) avant que le modèle ne les lise. Renvoie None s'il est indisponible.
"""

import json
import logging
import re
import ssl
import time
from dataclasses import dataclass
from functools import lru_cache
from typing import Any, Protocol

import httpx2
import truststore

from app.core.config import AIProvider, Settings, get_settings

log = logging.getLogger("trix.ia")

URL_GROQ = "https://api.groq.com/openai/v1/chat/completions"
MAX_JETONS_REPONSE = 1024
ATTENTE_MAX = 30  # secondes d'attente acceptées quand Groq demande de patienter (429)
# Le détecteur lit au plus 512 jetons : le texte est découpé en morceaux.
TAILLE_MORCEAU_GARDE = 1500
MAX_MORCEAUX_GARDE = 8


class ModeleIndisponible(Exception):
    """Aucun modèle n'a répondu (quota, panne, délai)."""


@dataclass(frozen=True)
class AppelOutil:
    id: str
    nom: str
    arguments: str  # JSON brut produit par le modèle : à valider, jamais à croire


@dataclass(frozen=True)
class Reponse:
    texte: str
    appels: tuple[AppelOutil, ...]
    jetons: int
    modele: str


class ModeleIA(Protocol):
    def repondre(
        self,
        messages: list[dict[str, Any]],
        outils: list[dict[str, Any]],
        max_jetons: int = MAX_JETONS_REPONSE,
    ) -> Reponse: ...

    def score_manipulation(self, texte: str) -> float | None: ...


def _attente(r: Any) -> float | None:
    """Délai demandé par Groq (en-tête retry-after), s'il est court ; sinon None."""
    try:
        secondes = float(r.headers.get("retry-after", ""))
    except ValueError:
        return None
    # Limite par minute de l'offre gratuite : Groq indique souvent 10 à 30 s. Mieux vaut que
    # le membre patiente un peu (« TRIX réfléchit… ») que de recevoir une erreur.
    return secondes if 0 < secondes <= ATTENTE_MAX else None


def _nature_erreur(r: Any) -> str:
    """Type et code d'une erreur Groq (jamais le message), réduits à des caractères sûrs."""
    try:
        erreur = r.json().get("error") or {}
    except ValueError:
        return "inconnue"
    brut = f"{erreur.get('type') or '?'}/{erreur.get('code') or '?'}"
    return re.sub(r"[^a-z0-9_/?-]", "", brut.lower())[:80]


def decouper(texte: str) -> list[str]:
    morceaux = [
        texte[i : i + TAILLE_MORCEAU_GARDE] for i in range(0, len(texte), TAILLE_MORCEAU_GARDE)
    ]
    return morceaux[:MAX_MORCEAUX_GARDE]


class Groq:
    def __init__(self, settings: Settings) -> None:
        if not settings.groq_api_key:
            raise ModeleIndisponible("GROQ_API_KEY manquante.")
        verify: ssl.SSLContext | bool = True
        if settings.certificats_systeme:
            verify = truststore.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        self._http = httpx2.Client(
            timeout=httpx2.Timeout(60.0, connect=10.0),
            verify=verify,
            headers={"Authorization": f"Bearer {settings.groq_api_key.get_secret_value()}"},
        )
        self._modeles = [m for m in (settings.ai_model, settings.ai_model_secours) if m]
        self._garde = settings.ai_model_garde

    def _appel(self, corps: dict[str, Any]) -> dict[str, Any]:
        try:
            r = self._http.post(URL_GROQ, json=corps)
            # Limite de débit de l'offre gratuite : si Groq indique une courte attente, on
            # patiente une fois (12 s au plus) avant de basculer sur le modèle de secours.
            attente = _attente(r)
            if r.status_code == 429 and attente is not None:
                time.sleep(attente)
                r = self._http.post(URL_GROQ, json=corps)
        except httpx2.HTTPError as exc:
            raise ModeleIndisponible(type(exc).__name__) from exc
        if r.status_code == 429 or r.status_code >= 500:
            raise ModeleIndisponible(f"HTTP {r.status_code}")
        if r.status_code >= 400:
            # Message d'erreur du fournisseur : jamais renvoyé ni journalisé (il peut citer le
            # contenu). Seuls son type et son code, courts, vont au journal pour diagnostiquer.
            log.error("Groq a refusé la demande (%s, %s)", r.status_code, _nature_erreur(r))
            raise ModeleIndisponible(f"HTTP {r.status_code}")
        return r.json()

    def repondre(
        self,
        messages: list[dict[str, Any]],
        outils: list[dict[str, Any]],
        max_jetons: int = MAX_JETONS_REPONSE,
    ) -> Reponse:
        derniere: Exception | None = None
        for modele in self._modeles:
            corps: dict[str, Any] = {
                "model": modele,
                "messages": messages,
                "max_completion_tokens": max(1, min(max_jetons, 4096)),
                "temperature": 0.2,
            }
            if outils:
                corps["tools"] = outils
            try:
                j = self._appel(corps)
            except ModeleIndisponible as exc:
                log.warning("Modèle %s indisponible : %s", modele, exc)
                derniere = exc
                continue
            message = j["choices"][0]["message"]
            appels = tuple(
                AppelOutil(
                    id=str(a.get("id") or ""),
                    nom=str(a["function"]["name"]),
                    arguments=str(a["function"].get("arguments") or "{}"),
                )
                for a in message.get("tool_calls") or []
            )
            return Reponse(
                texte=str(message.get("content") or ""),
                appels=appels,
                jetons=int((j.get("usage") or {}).get("total_tokens") or 0),
                modele=modele,
            )
        raise ModeleIndisponible(str(derniere or "aucun modèle configuré"))

    def score_manipulation(self, texte: str) -> float | None:
        if not texte.strip():
            return 0.0
        if not self._garde:
            return None
        score = 0.0
        for morceau in decouper(texte):
            try:
                j = self._appel(
                    {"model": self._garde, "messages": [{"role": "user", "content": morceau}]}
                )
                score = max(score, float(j["choices"][0]["message"]["content"]))
            except (ModeleIndisponible, ValueError, KeyError, TypeError, json.JSONDecodeError):
                return None
        return score


def creer_modele(settings: Settings) -> ModeleIA:
    if settings.ai_provider is AIProvider.GROQ:
        return Groq(settings)
    # Claude : l'interface est prête ; le branchement se fera quand vous le déciderez.
    raise ModeleIndisponible("Fournisseur pas encore branché : utilisez AI_PROVIDER=groq.")


@lru_cache
def _modele_partage() -> ModeleIA:
    return creer_modele(get_settings())


def get_modele() -> ModeleIA:
    return _modele_partage()
