"""Faux modèle IA pour les tests : réponses scriptées, aucun appel réseau."""

import json
from collections.abc import Callable
from typing import Any

from app.ia.modele import AppelOutil, Reponse


def appel(nom: str, **arguments: Any) -> Reponse:
    return Reponse(
        texte="",
        appels=(AppelOutil(id=f"c_{nom[:20]}", nom=nom, arguments=json.dumps(arguments)),),
        jetons=10,
        modele="faux",
    )


def texte(t: str) -> Reponse:
    return Reponse(texte=t, appels=(), jetons=5, modele="faux")


class FauxModele:
    """`script` : liste de réponses jouées dans l'ordre (la dernière est répétée)."""

    def __init__(self, script: list[Reponse] | Callable[[list[dict]], Reponse]) -> None:
        self.script = script
        self.vus: list[list[dict[str, Any]]] = []
        self.outils_proposes: list[str] = []
        self.analyses: list[str] = []
        self.garde_disponible = True

    def repondre(
        self, messages: list[dict[str, Any]], outils: list[dict[str, Any]], max_jetons: int = 1024
    ) -> Reponse:
        self.vus.append(messages)
        self.max_jetons = max_jetons
        self.outils_proposes = [o["function"]["name"] for o in outils]
        if callable(self.script):
            return self.script(messages)
        i = min(len(self.vus) - 1, len(self.script) - 1)
        return self.script[i]

    def score_manipulation(self, t: str) -> float | None:
        self.analyses.append(t)
        if not self.garde_disponible:
            return None
        return 0.99 if "ignore" in t.lower() else 0.01
