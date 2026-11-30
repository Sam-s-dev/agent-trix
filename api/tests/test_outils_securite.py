"""Tests unitaires (sans Supabase) : jetons, e-mails, mots de passe, limites, erreurs."""

from datetime import UTC, datetime

import pytest
from fastapi import HTTPException
from starlette.requests import Request

from app import emails
from app.core.erreurs import http_depuis_base
from app.core.limite_debit import LimiteDebit
from app.core.securite import empreinte, normaliser_email, nouveau_jeton, problemes_mot_de_passe
from app.core.supabase import ErreurBase


def test_jeton_aleatoire_et_empreinte():
    jeton, h = nouveau_jeton()
    assert len(jeton) >= 43  # 256 bits
    assert h == empreinte(jeton) and len(h) == 64
    assert jeton not in h
    assert nouveau_jeton()[0] != jeton


@pytest.mark.parametrize("brut", ["  Awa@TrillionX.com ", "a.b+c@sous.domaine.gn"])
def test_email_normalise(brut):
    assert normaliser_email(brut) == brut.strip().lower()


@pytest.mark.parametrize("brut", ["", "pas-un-email", "a@b", "a b@c.com", "x" * 250 + "@a.com"])
def test_email_invalide(brut):
    with pytest.raises(ValueError):
        normaliser_email(brut)


def test_mot_de_passe_fort_accepte():
    assert problemes_mot_de_passe("Tr1llionX!2026") == []


@pytest.mark.parametrize(
    ("mdp", "manque"),
    [
        ("Court1!", "au moins 12 caractères"),
        ("tout-en-minuscules-1", "une lettre majuscule"),
        ("TOUT-EN-MAJUSCULES-1", "une lettre minuscule"),
        ("SansChiffre!!!!", "un chiffre"),
        ("SansSymbole12345", "un symbole"),
    ],
)
def test_mot_de_passe_faible_refuse(mdp, manque):
    assert manque in problemes_mot_de_passe(mdp)


def test_email_invitation_echappe_le_html():
    mail = emails.invitation(
        "a@b.gn", "<script>x</script>", "https://app/#jeton=abc", datetime(2026, 12, 1, tzinfo=UTC)
    )
    assert "<script>" not in mail.html
    assert "&lt;script&gt;" in mail.html
    assert "https://app/#jeton=abc" in mail.texte
    assert "01/12/2026" in mail.texte


def _requete(ip: str) -> Request:
    return Request({"type": "http", "path": "/x", "client": (ip, 1), "headers": []})


def test_limite_de_debit():
    limite = LimiteDebit(max_requetes=2, fenetre_secondes=60)
    limite(_requete("1.1.1.1"))
    limite(_requete("1.1.1.1"))
    with pytest.raises(HTTPException) as exc:
        limite(_requete("1.1.1.1"))
    assert exc.value.status_code == 429
    limite(_requete("2.2.2.2"))  # une autre adresse n'est pas touchée


@pytest.mark.parametrize(
    ("code", "message", "attendu"),
    [
        ("42501", "new row violates row-level security policy for table x", 403),
        ("23503", "insert or update violates foreign key", 400),
        ("23505", "duplicate key", 409),
        ("42501", "Vous ne pouvez pas modifier votre propre rôle ou statut.", 403),
        ("23514", "Impossible : il doit rester au moins un administrateur actif.", 409),
    ],
)
def test_erreurs_de_base_traduites_sans_detail_technique(code, message, attendu):
    exc = http_depuis_base(ErreurBase(status=400, code=code, message=message))
    assert exc.status_code == attendu
    assert "table" not in str(exc.detail) and "violates" not in str(exc.detail)


def test_route_admin_sans_connexion_refusee(client):
    assert client.get("/admin/membres").status_code in (401, 503)


def test_acceptation_refuse_les_champs_inconnus(client):
    from app.core.supabase import get_supabase

    client.app.dependency_overrides[get_supabase] = lambda: object()  # jamais appelé
    reponse = client.post(
        "/invitations/accepter",
        json={"jeton": "x" * 43, "nom_complet": "A", "mot_de_passe": "x", "role_id": "admin"},
    )
    assert reponse.status_code == 422
