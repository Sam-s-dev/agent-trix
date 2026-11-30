"""Tests unitaires de la politique de classement (fonction pure)."""

import pytest

from app.agent.politique import Contexte, Destinataire, classer
from app.agent.service import ActionRefusee, extraire_destinataires, texte_du_contenu

CONNU = Destinataire("awa@client.gn", connu=True, consentement="oui")
INCONNU = Destinataire("x@inconnu.gn", connu=False, consentement="inconnu")
SANS_ACCORD = Destinataire("b@client.gn", connu=True, consentement="inconnu")
REFUS = Destinataire("c@client.gn", connu=True, consentement="non")


def _ctx(**kw) -> Contexte:
    base = {"destinataires": (CONNU,), "modele_approuve": True, "texte": "Bonjour, à bientôt."}
    base.update(kw)
    return Contexte(**base)


def test_outil_inconnu_interdit():
    assert classer("GMAIL_HACK", _ctx()).niveau == "interdit"


@pytest.mark.parametrize(
    "outil",
    [
        "GMAIL_DELETE_MESSAGE",
        "GMAIL_BATCH_DELETE_MESSAGES",
        "GMAIL_DELETE_THREAD",
        "GMAIL_DELETE_LABEL",
    ],
)
def test_suppressions_definitives_interdites(outil):
    assert classer(outil, _ctx()).niveau == "interdit"


@pytest.mark.parametrize(
    "outil",
    [
        "GMAIL_FETCH_EMAILS",
        "GMAIL_CREATE_EMAIL_DRAFT",
        "GMAIL_ADD_LABEL_TO_EMAIL",
        "GMAIL_MOVE_TO_TRASH",
    ],
)
def test_lecture_tri_brouillon_petit(outil):
    assert classer(outil, Contexte()).niveau == "petit"


def test_reglages_grand():
    assert classer("GMAIL_UPDATE_VACATION_SETTINGS", Contexte()).niveau == "grand"


def test_envoi_ideal_moyen():
    c = classer("GMAIL_SEND_EMAIL", _ctx())
    assert c.niveau == "moyen", c.raisons


def test_reponse_conversation_existante_moyen():
    assert (
        classer(
            "GMAIL_REPLY_TO_THREAD", _ctx(modele_approuve=False, conversation_existante=True)
        ).niveau
        == "moyen"
    )


@pytest.mark.parametrize(
    ("ctx", "raison"),
    [
        (_ctx(destinataires=(INCONNU,)), "absent du CRM"),
        (_ctx(destinataires=(SANS_ACCORD,)), "consentement"),
        (_ctx(destinataires=()), "non identifié"),
        (
            _ctx(destinataires=tuple(Destinataire(f"{i}@c.gn", True, "oui") for i in range(6))),
            "plus de 5",
        ),
        (_ctx(modele_approuve=False), "ni modèle"),
        (_ctx(texte="Voici notre devis"), "argent"),
        (_ctx(texte="Le PRIX est de 500 000 GNF"), "argent"),
        (_ctx(texte="Une remise spéciale pour vous"), "argent"),
        (_ctx(texte="Nous vous remboursons"), "argent"),
    ],
)
def test_envoi_grand_si_un_seul_probleme(ctx, raison):
    c = classer("GMAIL_SEND_EMAIL", ctx)
    assert c.niveau == "grand"
    assert any(raison in r for r in c.raisons), c.raisons


def test_transfert_toujours_grand():
    assert classer("GMAIL_FORWARD_MESSAGE", _ctx()).niveau == "grand"


def test_contact_qui_a_refuse_interdit():
    assert classer("GMAIL_SEND_EMAIL", _ctx(destinataires=(CONNU, REFUS))).niveau == "interdit"


def test_envoi_jamais_petit_meme_declenche_dehors():
    c = classer("GMAIL_SEND_EMAIL", _ctx(declenche_par_contenu_externe=True))
    assert c.niveau == "moyen"


def test_destinataires_extraits_du_contenu():
    contenu = {"destinataires": ["Awa@Client.GN", "b@c.gn; d@e.gn"], "texte": "x"}
    assert extraire_destinataires("trix.test_envoi", contenu) == [
        "awa@client.gn",
        "b@c.gn",
        "d@e.gn",
    ]


@pytest.mark.parametrize("valeur", ["pas-une-adresse", ["ok@a.gn", 12], "a@b.gn, <script>"])
def test_destinataire_invalide_refuse(valeur):
    with pytest.raises(ActionRefusee):
        extraire_destinataires("trix.test_envoi", {"destinataires": valeur})


def test_texte_analyse_inclut_tout_le_contenu():
    contenu = {"objet": "Bonjour", "corps": {"lignes": ["à bientôt", "devis joint"]}}
    assert "devis" in texte_du_contenu(contenu)


def test_envoi_de_brouillon_interdit():
    """L'approbateur ne verrait pas le contenu du brouillon : interdit."""
    assert classer("GMAIL_SEND_DRAFT", _ctx()).niveau == "interdit"


def test_destinataires_du_transfert_et_des_copies_extraits():
    contenu = {"recipients": ["a@x.gn"], "cc": ["b@x.gn"], "bcc": ["c@x.gn"]}
    assert extraire_destinataires("GMAIL_FORWARD_MESSAGE", contenu) == [
        "a@x.gn",
        "b@x.gn",
        "c@x.gn",
    ]
    contenu = {"to": "d@x.gn", "extra_recipients": ["e@x.gn"]}
    assert extraire_destinataires("GMAIL_SEND_EMAIL", contenu) == ["d@x.gn", "e@x.gn"]


@pytest.mark.parametrize("champ", ["pieces_jointes", "expediteur_modifie"])
def test_piece_jointe_ou_expediteur_modifie_grand(champ):
    assert classer("GMAIL_SEND_EMAIL", _ctx(**{champ: True})).niveau == "grand"
