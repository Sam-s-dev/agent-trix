"""Tâche de fond de TRIX : exécute les actions dues (après délai ou approbation), traite les
rappels, escalades et expirations, et surveille (résumé du matin, mails importants).
Lancement : `uv run python -m app.worker`.
"""

import logging
import signal
import threading

from app.agent.service import traiter_file
from app.agent.surveillance import surveiller
from app.core.supabase import SupabaseIndisponible, get_supabase

INTERVALLE_SECONDES = 30
log = logging.getLogger("trix.worker")


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(name)s %(message)s")
    arret = threading.Event()
    signal.signal(signal.SIGINT, lambda *_: arret.set())
    signal.signal(signal.SIGTERM, lambda *_: arret.set())
    log.info("Tâche de fond démarrée (toutes les %s s).", INTERVALLE_SECONDES)
    while not arret.is_set():
        try:
            sb = get_supabase()
            bilan = traiter_file(sb)
            if bilan.get("traitees"):
                log.info("Bilan : %s", bilan)
            veille = surveiller(sb)
            if any(v for k, v in veille.items() if k != "pause"):
                log.info("Surveillance : %s", veille)
        except SupabaseIndisponible as exc:
            log.error("Supabase indisponible : %s", exc)
        arret.wait(INTERVALLE_SECONDES)
    log.info("Tâche de fond arrêtée.")


if __name__ == "__main__":
    main()
