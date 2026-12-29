"""Point d'entrée de l'API TRIX."""

import logging
import threading
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request, status
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from starlette.middleware.trustedhost import TrustedHostMiddleware

from app.core.config import Settings, get_settings
from app.core.mailer import EnvoiImpossible
from app.core.security_headers import SecurityHeadersMiddleware
from app.core.supabase import SupabaseIndisponible
from app.ia.modele import ModeleIndisponible
from app.integrations.composio_client import ErreurOutil
from app.routes import (
    admin,
    archives,
    conversations,
    crm,
    devis,
    factures,
    generes,
    health,
    integrations,
    invitations,
    memoire,
    modeles,
    moi,
    objectifs,
    prospection,
    public,
    resumes,
    skills,
    trix,
)
from app.worker import boucle

log = logging.getLogger("trix")


def create_app(settings: Settings | None = None) -> FastAPI:
    settings = settings or get_settings()
    docs_enabled = not settings.is_production

    @asynccontextmanager
    async def _cycle_de_vie(_: FastAPI) -> AsyncIterator[None]:
        # Hébergement gratuit à un seul service : la tâche de fond tourne dans l'API.
        arret = threading.Event()
        fil = None
        if settings.tache_de_fond_integree:
            fil = threading.Thread(target=boucle, args=(arret,), name="tache-de-fond", daemon=True)
            fil.start()
        yield
        arret.set()
        if fil:
            fil.join(timeout=5)

    app = FastAPI(
        title="TRIX API",
        version="0.1.0",
        lifespan=_cycle_de_vie,
        debug=False,  # jamais de trace d'erreur renvoyée au client
        docs_url="/docs" if docs_enabled else None,
        redoc_url=None,
        openapi_url="/openapi.json" if docs_enabled else None,
    )

    # Ordre : le dernier ajouté est le plus extérieur.
    app.add_middleware(TrustedHostMiddleware, allowed_hosts=settings.allowed_hosts)
    if settings.cors_origins:
        app.add_middleware(
            CORSMiddleware,
            allow_origins=settings.cors_origins,
            allow_credentials=True,
            allow_methods=["GET", "POST", "PATCH"],  # aucune suppression définitive
            allow_headers=["Authorization", "Content-Type", "Idempotency-Key"],
        )
    # Plus extérieur : même les réponses de rejet reçoivent les en-têtes de sécurité.
    app.add_middleware(
        SecurityHeadersMiddleware, hsts=settings.is_production, docs_enabled=docs_enabled
    )

    @app.exception_handler(SupabaseIndisponible)
    @app.exception_handler(EnvoiImpossible)
    @app.exception_handler(ErreurOutil)  # ex. Composio non configuré
    async def _service_indisponible(_: Request, exc: Exception) -> JSONResponse:
        log.error("Service externe indisponible : %s", exc)
        return JSONResponse(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            content={"detail": "Service momentanément indisponible. Réessayez dans un instant."},
        )

    @app.exception_handler(ModeleIndisponible)
    async def _modele_indisponible(_: Request, exc: Exception) -> JSONResponse:
        log.error("Modèle IA indisponible : %s", exc)
        return JSONResponse(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            content={"detail": "TRIX est momentanément indisponible. Réessayez dans un instant."},
        )

    app.include_router(health.router)
    app.include_router(moi.router)
    app.include_router(public.router)
    app.include_router(memoire.router)
    app.include_router(admin.router)
    app.include_router(invitations.router)
    app.include_router(crm.router)
    app.include_router(trix.router)
    app.include_router(conversations.router)
    app.include_router(modeles.router)
    app.include_router(skills.router)
    app.include_router(archives.router)
    app.include_router(resumes.router)
    app.include_router(generes.router)
    app.include_router(factures.router)
    app.include_router(devis.router)
    app.include_router(prospection.router)
    app.include_router(objectifs.router)
    app.include_router(integrations.router)
    return app


app = create_app()
