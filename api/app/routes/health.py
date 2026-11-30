from fastapi import APIRouter

router = APIRouter(tags=["santé"])


@router.get("/health")
def health() -> dict[str, str]:
    """Indique que le serveur répond. Ne révèle ni version, ni environnement, ni dépendances."""
    return {"status": "ok"}
