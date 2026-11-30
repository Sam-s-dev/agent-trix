"""Tests d'intégration contre le Supabase LOCAL (npm run db:start).

Parcours réel : double vérification TOTP, invitation, e-mail reçu dans la boîte de test,
création du compte, droits, suspension. Ignorés automatiquement si Supabase local est arrêté.
"""

import json
import os
import re
import shutil
import subprocess
import uuid
from pathlib import Path

import httpx2
import pyotp
import pytest
from fastapi.testclient import TestClient

from app.core.config import get_settings
from app.core.mailer import EnvoiImpossible, SmtpMailer, get_mailer
from app.core.supabase import Supabase, get_supabase
from app.main import create_app
from app.routes.invitations import limite_invitations
from tests.conftest import make_settings

RACINE = Path(__file__).resolve().parents[2]
MAILPIT = "http://127.0.0.1:54324"
MDP = "Tr1llionX!Test-2026"


def _cles_locales() -> tuple[str, str, str] | None:
    """Clés du Supabase LOCAL : lues dans l'environnement, sinon demandées à `supabase status`.

    Aucune clé n'est jamais écrite dans le code (protection anti-secrets).
    """
    noms = ("SUPABASE_URL", "SUPABASE_PUBLISHABLE_KEY", "SUPABASE_SECRET_KEY")
    valeurs = tuple(os.environ.get(nom, "") for nom in noms)
    if all(valeurs):
        return valeurs  # type: ignore[return-value]
    npx = shutil.which("npx")
    if not npx:
        return None
    try:
        sortie = subprocess.run(  # noqa: S603 — commande fixe, aucun argument extérieur
            [npx, "supabase", "status", "-o", "json"],
            cwd=RACINE,
            capture_output=True,
            text=True,
            timeout=120,
            check=True,
        ).stdout
        statut = json.loads(sortie[sortie.index("{") : sortie.rindex("}") + 1])
        valeurs = (statut["API_URL"], statut["PUBLISHABLE_KEY"], statut["SECRET_KEY"])
    except (OSError, subprocess.SubprocessError, ValueError, KeyError):
        return None
    try:
        sante = httpx2.get(
            f"{valeurs[0]}/auth/v1/health", headers={"apikey": valeurs[1]}, timeout=2
        )
    except httpx2.HTTPError:
        return None
    return valeurs if sante.is_success else None


CLES = _cles_locales()
pytestmark = pytest.mark.skipif(CLES is None, reason="Supabase local arrêté (npm run db:start)")
URL, PUBLISHABLE, SECRET = CLES or ("", "", "")


# ------------------------------------------------------------------------------- outils
def _email() -> str:
    return f"test-{uuid.uuid4().hex[:12]}@trillionx.test"


def _connexion(email: str, mdp: str = MDP) -> httpx2.Response:
    return httpx2.post(
        f"{URL}/auth/v1/token?grant_type=password",
        headers={"apikey": PUBLISHABLE},
        json={"email": email, "password": mdp},
    )


def _jeton_aal2(jeton_aal1: str) -> str:
    """Inscrit un facteur TOTP puis le vérifie avec un vrai code : renvoie un jeton aal2."""
    h = {"apikey": PUBLISHABLE, "Authorization": f"Bearer {jeton_aal1}"}
    facteur = httpx2.post(
        f"{URL}/auth/v1/factors",
        headers=h,
        json={"factor_type": "totp", "friendly_name": uuid.uuid4().hex[:8]},
    ).json()
    defi = httpx2.post(f"{URL}/auth/v1/factors/{facteur['id']}/challenge", headers=h).json()
    session = httpx2.post(
        f"{URL}/auth/v1/factors/{facteur['id']}/verify",
        headers=h,
        json={"challenge_id": defi["id"], "code": pyotp.TOTP(facteur["totp"]["secret"]).now()},
    ).json()
    return session["access_token"]


def _creer_membre(sb: Supabase, role: str) -> tuple[str, str]:
    email = _email()
    user_id = sb.admin_creer_utilisateur(email, MDP, "Test")
    sb.system.insert(
        "members", {"id": user_id, "email": email, "full_name": "Test", "role_id": role}
    )
    return user_id, email


def _jeton_recu_par_email(destinataire: str) -> str:
    recherche = httpx2.get(
        f"{MAILPIT}/api/v1/search", params={"query": f'to:"{destinataire}"'}
    ).json()
    assert recherche["messages"], "aucun e-mail reçu"
    message = httpx2.get(f"{MAILPIT}/api/v1/message/{recherche['messages'][0]['ID']}").json()
    trouve = re.search(r"#jeton=([A-Za-z0-9_-]+)", message["Text"])
    assert trouve, "lien d'invitation absent de l'e-mail"
    return trouve.group(1)


# ------------------------------------------------------------------------------- fixtures
@pytest.fixture
def sb() -> Supabase:
    return Supabase(URL, PUBLISHABLE, SECRET)


@pytest.fixture
def settings():
    return make_settings(
        supabase_url=URL,
        supabase_publishable_key=PUBLISHABLE,
        supabase_secret_key=SECRET,
        smtp_host="127.0.0.1",
        smtp_port=54325,
        smtp_security="none",
        web_app_url="http://localhost:5173",
    )


@pytest.fixture
def api(sb, settings) -> TestClient:
    app = create_app(settings)
    app.dependency_overrides[get_supabase] = lambda: sb
    app.dependency_overrides[get_settings] = lambda: settings
    app.dependency_overrides[get_mailer] = lambda: SmtpMailer(settings)
    limite_invitations.reinitialiser()
    return TestClient(app)


@pytest.fixture
def admin(sb) -> dict:
    user_id, email = _creer_membre(sb, "administrateur")
    jeton = _connexion(email).json()["access_token"]
    return {"id": user_id, "aal1": jeton, "aal2": _jeton_aal2(jeton)}


def _h(jeton: str) -> dict:
    return {"Authorization": f"Bearer {jeton}"}


# ------------------------------------------------------------------------------- tests
def test_parcours_invitation_complet(api, admin, sb):
    invite = _email()

    # 1. L'administrateur (doublement vérifié) invite un commercial.
    r = api.post(
        "/admin/invitations",
        headers=_h(admin["aal2"]),
        json={"email": invite.upper(), "role_id": "commercial"},
    )
    assert r.status_code == 201, r.text
    assert r.json()["statut"] == "en_attente" and r.json()["email"] == invite

    # 2. L'e-mail arrive dans la boîte de test avec le lien.
    jeton = _jeton_recu_par_email(invite)

    # 3. Vérification du lien.
    r = api.post("/invitations/verifier", json={"jeton": jeton})
    assert r.status_code == 200 and r.json()["role"] == "Commercial"

    # 4. Mot de passe faible refusé, puis compte créé.
    r = api.post(
        "/invitations/accepter",
        json={"jeton": jeton, "nom_complet": "Awa", "mot_de_passe": "faible"},
    )
    assert r.status_code == 422
    r = api.post(
        "/invitations/accepter", json={"jeton": jeton, "nom_complet": "Awa", "mot_de_passe": MDP}
    )
    assert r.status_code == 201, r.text
    assert r.json() == {"role": "Commercial", "double_verification_requise": False}

    # 5. Le lien ne sert qu'une fois.
    r = api.post(
        "/invitations/accepter", json={"jeton": jeton, "nom_complet": "Awa", "mot_de_passe": MDP}
    )
    assert r.status_code == 400

    # 6. Le nouveau membre se connecte, mais ne peut pas inviter.
    connexion = _connexion(invite)
    assert connexion.is_success
    jeton_commercial = connexion.json()["access_token"]
    r = api.post(
        "/admin/invitations",
        headers=_h(jeton_commercial),
        json={"email": _email(), "role_id": "administrateur"},
    )
    assert r.status_code == 403
    membres = api.get("/admin/membres", headers=_h(jeton_commercial)).json()
    assert [m["email"] for m in membres] == [invite]  # ne voit que sa propre fiche

    # 7. Suspension : la connexion est bloquée ; réactivation : elle revient.
    membre_id = membres[0]["id"]
    r = api.patch(
        f"/admin/membres/{membre_id}", headers=_h(admin["aal2"]), json={"status": "suspendu"}
    )
    assert r.status_code == 200 and r.json()["status"] == "suspendu"
    assert not _connexion(invite).is_success
    r = api.patch(
        f"/admin/membres/{membre_id}", headers=_h(admin["aal2"]), json={"status": "actif"}
    )
    assert r.status_code == 200
    assert _connexion(invite).is_success


def test_administrateur_sans_double_verification_refuse(api, admin):
    r = api.post(
        "/admin/invitations",
        headers=_h(admin["aal1"]),
        json={"email": _email(), "role_id": "commercial"},
    )
    assert r.status_code == 403


def test_adresse_deja_membre_refusee(api, admin, sb):
    _, email = _creer_membre(sb, "support")
    r = api.post(
        "/admin/invitations",
        headers=_h(admin["aal2"]),
        json={"email": email, "role_id": "commercial"},
    )
    assert r.status_code == 409


def test_administrateur_ne_se_modifie_pas_lui_meme(api, admin):
    r = api.patch(
        f"/admin/membres/{admin['id']}", headers=_h(admin["aal2"]), json={"role_id": "commercial"}
    )
    assert r.status_code == 403
    assert "propre rôle" in r.json()["detail"]


def test_echec_envoi_email_annule_invitation(api, admin):
    class MailerEnPanne:
        def envoyer(self, _):
            raise EnvoiImpossible("panne simulée")

    api.app.dependency_overrides[get_mailer] = lambda: MailerEnPanne()
    invite = _email()
    r = api.post(
        "/admin/invitations",
        headers=_h(admin["aal2"]),
        json={"email": invite, "role_id": "commercial"},
    )
    assert r.status_code == 502
    invitations = api.get("/admin/invitations", headers=_h(admin["aal2"])).json()
    assert [i["statut"] for i in invitations if i["email"] == invite] == ["revoquee"]


def test_jeton_invente_refuse(api):
    r = api.post("/invitations/verifier", json={"jeton": "x" * 43})
    assert r.status_code == 400
    assert r.json()["detail"] == "Invitation invalide ou expirée."
