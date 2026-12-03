"""Données publiques (page de connexion), lues avec le rôle « anon » : la RLS n'ouvre que le nom
et l'identifiant des outils marqués visibles. Limite de débit par adresse."""

from typing import Annotated

from fastapi import APIRouter, Depends
from pydantic import BaseModel

from app.core.limite_debit import LimiteDebit
from app.core.supabase import Supabase, get_supabase

router = APIRouter(prefix="/public", tags=["public"])
limite_public = LimiteDebit(max_requetes=60, fenetre_secondes=60)


class OutilVitrine(BaseModel):
    id: str
    nom: str


@router.get("/outils", dependencies=[Depends(limite_public)])
def outils(sb: Annotated[Supabase, Depends(get_supabase)]) -> list[OutilVitrine]:
    """Les outils affichés sur la page de connexion, dans l'ordre défini dans les données."""
    lignes = sb.anonyme.select("outils", {"select": "id,nom", "order": "position"})
    return [OutilVitrine(**ligne) for ligne in lignes]
