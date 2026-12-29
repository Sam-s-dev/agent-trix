"""Intégration (Supabase local) : import de prospects (fichier CSV et Excel, collage),
simulation, doublons, annulation, puis qualification BANT avec création d'opportunité."""

import io
import uuid

from openpyxl import Workbook

from tests.supabase_local import (
    SI_SUPABASE_LOCAL,
    api,  # noqa: F401 — fixture
    h,
    membre,
    sb,  # noqa: F401 — fixture
    settings_local,  # noqa: F401 — fixture
)

pytestmark = SI_SUPABASE_LOCAL


def _xlsx(lignes: list[list[object]]) -> bytes:
    classeur = Workbook()
    for ligne in lignes:
        classeur.active.append(ligne)
    tampon = io.BytesIO()
    classeur.save(tampon)
    return tampon.getvalue()


def test_import_et_qualification(api, sb):  # noqa: F811
    com = membre(sb, "commercial")["jeton"]
    autre = membre(sb, "commercial")["jeton"]
    tech = membre(sb, "technique")["jeton"]
    u = uuid.uuid4().hex[:6]

    # Excel : en-têtes reconnus, numéro lu comme nombre.
    contenu = _xlsx(
        [
            ["Nom complet", "Société", "Téléphone", "E-mail"],
            [f"Awa {u}", f"Clinique {u}", 622000000 + int(u[:3], 16), f"awa{u}@exemple.gn"],
        ]
    )
    r = api.post(
        "/prospection/import/analyser",
        headers=h(com),
        files={"fichier": ("liste.xlsx", contenu, "application/octet-stream")},
    )
    assert r.status_code == 200, r.text
    lu = r.json()
    assert lu["correspondance"] == {"full_name": 0, "company": 1, "phone": 2, "email": 3}
    assert lu["lignes"][0][2].isdigit()

    # Collage (tabulations) : séparateur détecté.
    r = api.post(
        "/prospection/import/analyser",
        headers=h(com),
        data={"texte": f"Prénom\tNom\tEmail\nMoussa\tCamara {u}\tmoussa{u}@exemple.gn\n"},
    )
    assert r.status_code == 200, r.text
    assert r.json()["correspondance"] == {"first_name": 0, "last_name": 1, "email": 2}

    # Faux Excel : refusé.
    r = api.post(
        "/prospection/import/analyser",
        headers=h(com),
        files={"fichier": ("x.xlsx", b"pas un zip", "application/octet-stream")},
    )
    assert r.status_code == 422

    lignes = [
        {"full_name": f"Awa {u}", "company": f"Clinique {u}", "email": f"awa{u}@exemple.gn"},
        {"full_name": f"Moussa Camara {u}", "email": f"moussa{u}@exemple.gn"},
        {"full_name": "", "email": f"sansnom{u}@exemple.gn"},
    ]
    corps = {"fichier": "liste.xlsx", "origine": "fichier", "lignes": lignes}
    sim = api.post("/prospection/import", headers=h(com), json=corps).json()
    assert (sim["importes"], sim["erreurs"], sim["import_id"]) == (2, 1, None)
    r = api.post("/prospection/import", headers=h(com), json={**corps, "simulation": False})
    assert r.status_code == 200, r.text
    reel = r.json()
    assert reel["importes"] == 2
    # Réimporter : tout est en doublon.
    assert api.post("/prospection/import", headers=h(com), json=corps).json()["doublons"] == 2
    r = api.post("/prospection/import", headers=h(com), json={**corps, "consentement": "oui"})
    assert r.status_code == 422

    file = api.get("/prospection/qualification", headers=h(com), params={"q": u}).json()
    assert file["total"] == 2
    awa = next(p for p in file["elements"] if p["nom"] == f"Awa {u}")
    produit = api.get("/crm/produits", headers=h(com)).json()[0]["id"]
    r = api.post(
        f"/prospection/prospects/{awa['id']}/qualifier",
        headers=h(com),
        json={
            "resultat": "qualifie",
            "budget": "oui",
            "decideur": "oui",
            "besoin": "oui",
            "delai": "inconnu",
            "produit_vise": produit,
            "creer_opportunite": True,
            "montant_gnf": 3_000_000,
        },
    )
    assert r.status_code == 200, r.text
    assert r.json()["opportunite_id"]
    r = api.post(
        f"/prospection/prospects/{awa['id']}/qualifier",
        headers=h(com),
        json={
            "resultat": "non_qualifie",
            "budget": "non",
            "decideur": "non",
            "besoin": "non",
            "delai": "non",
        },
    )
    assert r.status_code == 409 and "pourquoi" in r.json()["detail"]

    # Cloisonnement, annulation, droits.
    assert (
        api.get("/prospection/qualification", headers=h(autre), params={"q": u}).json()["total"]
        == 0
    )
    assert (
        api.post(f"/prospection/imports/{reel['import_id']}/annuler", headers=h(autre)).status_code
        == 409
    )
    r = api.post(f"/prospection/imports/{reel['import_id']}/annuler", headers=h(com))
    assert r.status_code == 200 and r.json()["archives"] == 1
    assert api.get("/prospection/qualification", headers=h(tech)).status_code == 403
    assert api.get("/prospection/qualification").status_code == 401
