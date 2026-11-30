"""Limite de débit simple, en mémoire, par adresse IP et par route.

Suffisant pour un seul processus. Avant un déploiement sur plusieurs instances, remplacer le
stockage par la base ou un cache partagé (noté dans le modèle de menaces, P11).
"""

import threading
import time
from collections import defaultdict, deque

from fastapi import HTTPException, Request, status


class LimiteDebit:
    def __init__(self, max_requetes: int, fenetre_secondes: float) -> None:
        self.max = max_requetes
        self.fenetre = fenetre_secondes
        self._appels: dict[str, deque[float]] = defaultdict(deque)
        self._verrou = threading.Lock()

    def __call__(self, request: Request) -> None:
        ip = request.client.host if request.client else "inconnu"
        cle = f"{request.url.path}|{ip}"
        maintenant = time.monotonic()
        with self._verrou:
            appels = self._appels[cle]
            while appels and maintenant - appels[0] > self.fenetre:
                appels.popleft()
            if len(appels) >= self.max:
                raise HTTPException(
                    status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                    detail="Trop de tentatives. Réessayez dans quelques minutes.",
                    headers={"Retry-After": str(int(self.fenetre))},
                )
            appels.append(maintenant)

    def reinitialiser(self) -> None:
        with self._verrou:
            self._appels.clear()
