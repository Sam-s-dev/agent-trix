"""Point d'entrée de l'API TRIX."""

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from starlette.middleware.trustedhost import TrustedHostMiddleware

from app.core.config import Settings, get_settings
from app.core.security_headers import SecurityHeadersMiddleware
from app.routes import health


def create_app(settings: Settings | None = None) -> FastAPI:
    settings = settings or get_settings()
    docs_enabled = not settings.is_production

    app = FastAPI(
        title="TRIX API",
        version="0.1.0",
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
            allow_methods=["GET", "POST", "PATCH", "DELETE"],
            allow_headers=["Authorization", "Content-Type", "Idempotency-Key"],
        )
    # Plus extérieur : même les réponses de rejet reçoivent les en-têtes de sécurité.
    app.add_middleware(
        SecurityHeadersMiddleware, hsts=settings.is_production, docs_enabled=docs_enabled
    )

    app.include_router(health.router)
    return app


app = create_app()
