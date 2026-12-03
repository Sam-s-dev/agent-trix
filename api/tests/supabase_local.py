"""Outils partagés des tests d'intégration contre une base Supabase LOCALE DE TEST.

Par défaut, la base séparée `tests-db/` (npm run db:test:start, ports 553xx) : les tests
n'écrivent jamais dans la base de travail de l'équipe. TRIX_TESTS_WORKDIR=. vise la base
principale (cas de la CI, où elle est neuve à chaque passage).
Aucune clé n'est écrite dans le code : elles sont lues dans l'environnement ou demandées à
`supabase status` (protection anti-secrets).
"""

import json
import os
import re
import shutil
import subprocess
import uuid
from functools import lru_cache
from pathlib import Path

import httpx2
import pyotp
import pytest
from fastapi.testclient import TestClient

from app.core.config import get_settings
from app.core.mailer import SmtpMailer, get_mailer
from app.core.supabase import Supabase, get_supabase
from app.main import create_app
from app.routes.invitations import limite_invitations
from tests.conftest import make_settings

RACINE = Path(__file__).resolve().parents[2]
DOSSIER_BASE = os.environ.get("TRIX_TESTS_WORKDIR", "tests-db")
MDP = "Tr1llionX!Test-2026"


@lru_cache
def _statut() -> dict[str, str] | None:
    npx = shutil.which("npx")
    if not npx or not (RACINE / DOSSIER_BASE / "supabase").is_dir():
        return None
    try:
        sortie = subprocess.run(  # noqa: S603 — commande fixe, aucun argument extérieur
            [npx, "supabase", "status", "-o", "json", "--workdir", DOSSIER_BASE],
            cwd=RACINE,
            capture_output=True,
            text=True,
            timeout=120,
            check=True,
        ).stdout
        return json.loads(sortie[sortie.index("{") : sortie.rindex("}") + 1])
    except (OSError, subprocess.SubprocessError, ValueError):
        return None


def mailpit() -> str:
    """Boîte de test des e-mails (interface web) de la base visée."""
    return os.environ.get("MAILPIT_URL") or (_statut() or {}).get(
        "MAILPIT_URL", "http://127.0.0.1:55324"
    )


def port_smtp() -> int:
    """Convention de configuration : le SMTP de test est sur le port suivant celui de Mailpit."""
    return int(mailpit().rsplit(":", 1)[1]) + 1


@lru_cache
def cles() -> tuple[str, str, str] | None:
    noms = ("SUPABASE_URL", "SUPABASE_PUBLISHABLE_KEY", "SUPABASE_SECRET_KEY")
    valeurs = tuple(os.environ.get(nom, "") for nom in noms)
    if not all(valeurs):
        statut = _statut()
        if not statut:
            return None
        try:
            valeurs = (statut["API_URL"], statut["PUBLISHABLE_KEY"], statut["SECRET_KEY"])
        except KeyError:
            return None
    try:
        sante = httpx2.get(
            f"{valeurs[0]}/auth/v1/health", headers={"apikey": valeurs[1]}, timeout=2
        )
    except httpx2.HTTPError:
        return None
    return valeurs if sante.is_success else None  # type: ignore[return-value]


SI_SUPABASE_LOCAL = pytest.mark.skipif(
    cles() is None, reason="Base de test arrêtée (npm run db:test:start)"
)


def _url() -> str:
    return cles()[0]  # type: ignore[index]


def _publishable() -> str:
    return cles()[1]  # type: ignore[index]


# ------------------------------------------------------------------------------- outils
def nouvel_email() -> str:
    return f"test-{uuid.uuid4().hex[:12]}@trillionx.test"


def h(jeton: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {jeton}"}


def connexion(email: str, mdp: str = MDP) -> httpx2.Response:
    return httpx2.post(
        f"{_url()}/auth/v1/token?grant_type=password",
        headers={"apikey": _publishable()},
        json={"email": email, "password": mdp},
    )


def jeton_aal2(jeton_aal1: str) -> str:
    """Inscrit un facteur TOTP puis le vérifie avec un vrai code : renvoie un jeton aal2."""
    entetes = {"apikey": _publishable(), "Authorization": f"Bearer {jeton_aal1}"}
    facteur = httpx2.post(
        f"{_url()}/auth/v1/factors",
        headers=entetes,
        json={"factor_type": "totp", "friendly_name": uuid.uuid4().hex[:8]},
    ).json()
    defi = httpx2.post(f"{_url()}/auth/v1/factors/{facteur['id']}/challenge", headers=entetes)
    session = httpx2.post(
        f"{_url()}/auth/v1/factors/{facteur['id']}/verify",
        headers=entetes,
        json={
            "challenge_id": defi.json()["id"],
            "code": pyotp.TOTP(facteur["totp"]["secret"]).now(),
        },
    ).json()
    return session["access_token"]


def creer_membre(sb: Supabase, role: str) -> tuple[str, str]:
    email = nouvel_email()
    user_id = sb.admin_creer_utilisateur(email, MDP, "Test")
    sb.system.insert(
        "members", {"id": user_id, "email": email, "full_name": "Test", "role_id": role}
    )
    return user_id, email


def membre(sb: Supabase, role: str, double_verification: bool = False) -> dict[str, str]:
    """Crée un membre actif et renvoie son identifiant et un jeton de connexion."""
    user_id, email = creer_membre(sb, role)
    jeton = connexion(email).json()["access_token"]
    return {
        "id": user_id,
        "email": email,
        "jeton": jeton_aal2(jeton) if double_verification else jeton,
    }


def jeton_recu_par_email(destinataire: str) -> str:
    recherche = httpx2.get(
        f"{mailpit()}/api/v1/search", params={"query": f'to:"{destinataire}"'}
    ).json()
    assert recherche["messages"], "aucun e-mail reçu"
    message = httpx2.get(f"{mailpit()}/api/v1/message/{recherche['messages'][0]['ID']}").json()
    trouve = re.search(r"#jeton=([A-Za-z0-9_-]+)", message["Text"])
    assert trouve, "lien d'invitation absent de l'e-mail"
    return trouve.group(1)


# ------------------------------------------------------------------------------- fixtures
@pytest.fixture
def sb() -> Supabase:
    url, publishable, secret = cles()  # type: ignore[misc]
    return Supabase(url, publishable, secret)


@pytest.fixture
def settings_local():
    url, publishable, secret = cles()  # type: ignore[misc]
    return make_settings(
        supabase_url=url,
        supabase_publishable_key=publishable,
        supabase_secret_key=secret,
        smtp_host="127.0.0.1",
        smtp_port=port_smtp(),
        smtp_security="none",
        web_app_url="http://localhost:5173",
    )


@pytest.fixture
def api(sb, settings_local) -> TestClient:
    app = create_app(settings_local)
    app.dependency_overrides[get_supabase] = lambda: sb
    app.dependency_overrides[get_settings] = lambda: settings_local
    app.dependency_overrides[get_mailer] = lambda: SmtpMailer(settings_local)
    limite_invitations.reinitialiser()
    return TestClient(app)
