"""Outils Google (étape 9), sans base ni réseau : liste blanche, niveaux, versions figées."""

import pytest

from app.agent.outils import OUTILS, TOOLKITS
from app.agent.politique import Contexte, Destinataire, classer
from app.agent.service import ActionRefusee, extraire_destinataires
from app.agent.trix import OUTILS_TRIX, ArgumentsInvalides, valider_arguments
from tests.conftest import make_settings

CONNU = Destinataire("awa@client.gn", connu=True, consentement="oui")


def test_tout_envoi_declare_ses_champs_destinataires():
    for nom, outil in OUTILS.items():
        if outil.envoi_externe:
            assert outil.champs_destinataires, nom


def test_chaque_outil_autorise_a_une_version_figee():
    s = make_settings()
    for nom, outil in OUTILS.items():
        if outil.toolkit and outil.niveau_base != "interdit":
            version = (
                s.composio_version_gmail
                if outil.toolkit == "gmail"
                else s.composio_versions.get(outil.toolkit)
            )
            assert version, nom
    assert set(TOOLKITS.values()) - {"gmail"} <= set(s.composio_versions)


def test_version_non_figee_refusee():
    from app.integrations.composio_client import ComposioClient, ErreurOutil

    client = ComposioClient.__new__(ComposioClient)
    client._s = make_settings(composio_versions={})
    with pytest.raises(ErreurOutil, match="non figée"):
        client._version("GOOGLECALENDAR_EVENTS_LIST")
    with pytest.raises(ErreurOutil):
        client._version("OUTIL_INCONNU")


class _FauxComptes:
    def __init__(self, erreur: Exception | None = None) -> None:
        self.erreur = erreur
        self.options: dict = {}

    def link(self, utilisateur, auth_config, **options):
        self.options = options
        if self.erreur:
            raise self.erreur

        class Demande:
            id = "cr_1"
            redirect_url = "https://accounts.google.com/o/oauth2/v2/auth?x=1"

        return Demande()


def _client_lien(comptes: _FauxComptes):
    from types import SimpleNamespace

    from app.integrations.composio_client import ComposioClient

    client = ComposioClient.__new__(ComposioClient)
    client._c = SimpleNamespace(connected_accounts=comptes)
    client._transitoires = (TimeoutError,)
    return client


def test_reconnexion_possible_quand_un_compte_existe_deja():
    # Bug en ligne : un compte Google déjà relié (version locale) bloquait toute connexion.
    comptes = _FauxComptes()
    _, lien = _client_lien(comptes).lien_connexion("trillionx-entreprise", "ac_1", "https://x")
    assert lien.startswith("https://accounts.google.com/")
    assert comptes.options["allow_multiple"] is True


def test_refus_composio_devient_un_message_lisible():
    from app.integrations.composio_client import ErreurOutil

    for erreur in (RuntimeError("détail interne"), TimeoutError()):
        with pytest.raises(ErreurOutil) as exc:
            _client_lien(_FauxComptes(erreur)).lien_connexion("u", "ac_1", "https://x")
        assert "détail interne" not in str(exc.value)


def test_evenement_sans_invite_reste_interne():
    assert classer("GOOGLECALENDAR_CREATE_EVENT", Contexte()).niveau == "petit"
    # Avec un invité, Google lui écrit : approbation, même s'il est connu et consentant.
    avec = classer(
        "GOOGLECALENDAR_CREATE_EVENT", Contexte(destinataires=(CONNU,), modele_approuve=True)
    )
    assert avec.niveau == "grand"
    refus = Destinataire("non@client.gn", connu=True, consentement="non")
    assert classer("GOOGLECALENDAR_CREATE_EVENT", Contexte(destinataires=(refus,))).niveau == (
        "interdit"
    )


@pytest.mark.parametrize(
    ("outil", "niveau"),
    [
        ("GOOGLEDRIVE_CREATE_PERMISSION", "grand"),  # partage
        ("GOOGLECALENDAR_PATCH_EVENT", "grand"),
        ("GOOGLEDOCS_REPLACE_ALL_TEXT", "grand"),
        ("GOOGLESHEETS_VALUES_UPDATE", "grand"),
        ("GOOGLEDRIVE_TRASH_FILE", "petit"),  # corbeille, récupérable
        ("GOOGLESHEETS_SPREADSHEETS_VALUES_APPEND", "petit"),
        ("GOOGLECALENDAR_DELETE_EVENT", "interdit"),
        ("GOOGLEDRIVE_DELETE_FILE", "interdit"),
        ("GOOGLEDRIVE_EMPTY_TRASH", "interdit"),
        ("GOOGLESHEETS_CLEAR_VALUES", "interdit"),
        ("GOOGLESHEETS_EXECUTE_SQL", "interdit"),  # absent de la liste blanche
        ("GOOGLEDRIVE_UPLOAD_FROM_URL", "interdit"),
    ],
)
def test_niveaux_google(outil, niveau):
    assert classer(outil, Contexte(destinataires=(CONNU,))).niveau == niveau


def test_invites_et_partage_extraits_par_le_serveur():
    assert extraire_destinataires(
        "GOOGLECALENDAR_CREATE_EVENT",
        {"attendees": ["A@client.gn", {"email": "b@client.gn", "optional": True}]},
    ) == ["a@client.gn", "b@client.gn"]
    assert extraire_destinataires(
        "GOOGLEDRIVE_CREATE_PERMISSION", {"email_address": "x@y.gn", "role": "reader"}
    ) == ["x@y.gn"]
    with pytest.raises(ActionRefusee):
        extraire_destinataires("GOOGLECALENDAR_CREATE_EVENT", {"attendees": [{"nom": "x"}]})


def test_trix_ne_voit_aucun_outil_google_dangereux():
    noms = set(OUTILS_TRIX)
    # Jamais de suppression définitive ni de corbeille vidée : la corbeille seule, récupérable.
    assert not any(m in n for n in noms for m in ("DELETE", "CLEAR", "EMPTY_TRASH"))
    assert {n for n in noms if "TRASH" in n} <= {"GMAIL_MOVE_TO_TRASH", "GOOGLEDRIVE_TRASH_FILE"}
    # Donner accès à un fichier : toujours une approbation, jamais la propriété.
    assert OUTILS["GOOGLEDRIVE_CREATE_PERMISSION"].niveau_base == "grand"
    assert OUTILS_TRIX["GOOGLEDRIVE_CREATE_PERMISSION"].fixes["transfer_ownership"] is False
    # Agenda principal et fuseau imposés par le serveur, jamais choisis par le modèle.
    creer = OUTILS_TRIX["GOOGLECALENDAR_CREATE_EVENT"]
    assert creer.fixes["calendar_id"] == "primary"
    assert "calendar_id" not in creer.parametres["properties"]


def test_validation_des_listes():
    creer = OUTILS_TRIX["GOOGLECALENDAR_CREATE_EVENT"]
    base = '{"summary":"Démo","start_datetime":"2026-12-03T10:00:00","resume":"Démo client",'
    assert valider_arguments(creer, base + '"attendees":["a@b.gn"]}')["attendees"] == ["a@b.gn"]
    for mauvais in (
        '"attendees":["pas-une-adresse"]',
        '"attendees":"a@b.gn"',
        '"attendees":[' + ",".join(['"a@b.gn"'] * 11) + "]",
        '"start_datetime2":"x"',
    ):
        with pytest.raises(ArgumentsInvalides):
            valider_arguments(creer, base + mauvais + "}")
    with pytest.raises(ArgumentsInvalides):
        valider_arguments(creer, '{"summary":"x","start_datetime":"demain 10h","resume":"abc"}')
