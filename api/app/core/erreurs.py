"""Traduction des erreurs de la base en réponses HTTP claires, sans détail technique."""

from fastapi import HTTPException, status

from app.core.supabase import ErreurBase

ROLE_INSUFFISANT = "Votre rôle ne permet pas cette action."

# Messages écrits par nos propres règles (triggers) : sûrs à montrer tels quels.
_MESSAGES_METIER = {
    "Vous ne pouvez pas modifier votre propre rôle ou statut.": status.HTTP_403_FORBIDDEN,
    "Impossible : il doit rester au moins un administrateur actif.": status.HTTP_409_CONFLICT,
    "Un membre retiré ne peut pas être réactivé. Envoyez une nouvelle invitation à une autre "
    "adresse.": status.HTTP_409_CONFLICT,
}


def http_depuis_base(err: ErreurBase) -> HTTPException:
    if err.message in _MESSAGES_METIER:
        return HTTPException(_MESSAGES_METIER[err.message], err.message)
    if err.code == "42501" or err.status in (401, 403):
        return HTTPException(status.HTTP_403_FORBIDDEN, ROLE_INSUFFISANT)
    if err.code == "23503":
        return HTTPException(status.HTTP_400_BAD_REQUEST, "Référence inconnue (rôle ou membre).")
    if err.code == "23505":
        return HTTPException(status.HTTP_409_CONFLICT, "Cet élément existe déjà.")
    return HTTPException(status.HTTP_400_BAD_REQUEST, "Requête refusée par les règles de TRIX.")
