"""Intégration (Supabase local) : invitation, e-mail, création du compte, droits, suspension."""

import pytest

from app.core.mailer import EnvoiImpossible, get_mailer
from tests.supabase_local import (
    MDP,
    SI_SUPABASE_LOCAL,
    api,  # noqa: F401 — fixture
    connexion,
    creer_membre,
    h,
    jeton_aal2,
    jeton_recu_par_email,
    membre,
    nouvel_email,
    sb,  # noqa: F401 — fixture
    settings_local,  # noqa: F401 — fixture
)

pytestmark = SI_SUPABASE_LOCAL


@pytest.fixture
def admin(sb) -> dict:  # noqa: F811
    """Administrateur avec deux jetons : sans (aal1) et avec (aal2) double vérification."""
    m = membre(sb, "administrateur")
    return {**m, "aal1": m["jeton"], "aal2": jeton_aal2(m["jeton"])}


def test_parcours_invitation_complet(api, admin, sb):  # noqa: F811
    invite = nouvel_email()

    # 1. L'administrateur (doublement vérifié) invite un commercial.
    r = api.post(
        "/admin/invitations",
        headers=h(admin["aal2"]),
        json={"email": invite.upper(), "role_id": "commercial"},
    )
    assert r.status_code == 201, r.text
    assert r.json()["statut"] == "en_attente" and r.json()["email"] == invite

    # 2. L'e-mail arrive dans la boîte de test avec le lien.
    jeton = jeton_recu_par_email(invite)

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
    reponse = connexion(invite)
    assert reponse.is_success
    jeton_commercial = reponse.json()["access_token"]
    r = api.post(
        "/admin/invitations",
        headers=h(jeton_commercial),
        json={"email": nouvel_email(), "role_id": "administrateur"},
    )
    assert r.status_code == 403
    membres = api.get("/admin/membres", headers=h(jeton_commercial)).json()
    assert [m["email"] for m in membres] == [invite]  # ne voit que sa propre fiche

    # 7. Suspension : la connexion est bloquée ; réactivation : elle revient.
    membre_id = membres[0]["id"]
    r = api.patch(
        f"/admin/membres/{membre_id}", headers=h(admin["aal2"]), json={"status": "suspendu"}
    )
    assert r.status_code == 200 and r.json()["status"] == "suspendu"
    assert not connexion(invite).is_success
    r = api.patch(f"/admin/membres/{membre_id}", headers=h(admin["aal2"]), json={"status": "actif"})
    assert r.status_code == 200
    assert connexion(invite).is_success


def test_administrateur_sans_double_verification_refuse(api, admin):  # noqa: F811
    r = api.post(
        "/admin/invitations",
        headers=h(admin["aal1"]),
        json={"email": nouvel_email(), "role_id": "commercial"},
    )
    assert r.status_code == 403


def test_adresse_deja_membre_refusee(api, admin, sb):  # noqa: F811
    _, email = creer_membre(sb, "support")
    r = api.post(
        "/admin/invitations",
        headers=h(admin["aal2"]),
        json={"email": email, "role_id": "commercial"},
    )
    assert r.status_code == 409


def test_administrateur_ne_se_modifie_pas_lui_meme(api, admin):  # noqa: F811
    r = api.patch(
        f"/admin/membres/{admin['id']}", headers=h(admin["aal2"]), json={"role_id": "commercial"}
    )
    assert r.status_code == 403
    assert "propre rôle" in r.json()["detail"]


def test_echec_envoi_email_annule_invitation(api, admin):  # noqa: F811
    class MailerEnPanne:
        def envoyer(self, _):
            raise EnvoiImpossible("panne simulée")

    api.app.dependency_overrides[get_mailer] = lambda: MailerEnPanne()
    invite = nouvel_email()
    r = api.post(
        "/admin/invitations",
        headers=h(admin["aal2"]),
        json={"email": invite, "role_id": "commercial"},
    )
    assert r.status_code == 502
    invitations = api.get("/admin/invitations", headers=h(admin["aal2"])).json()
    assert [i["statut"] for i in invitations if i["email"] == invite] == ["revoquee"]


def test_jeton_invente_refuse(api):  # noqa: F811
    r = api.post("/invitations/verifier", json={"jeton": "x" * 43})
    assert r.status_code == 400
    assert r.json()["detail"] == "Invitation invalide ou expirée."
