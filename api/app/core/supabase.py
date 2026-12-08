"""Accès à Supabase.

Deux façons d'appeler, jamais mélangées :
- `as_user(jeton)` : avec le jeton du membre connecté → les règles RLS s'appliquent (règle d'or) ;
- `system` : avec la clé secrète → réservé aux tâches système explicitement listées ici :
    1. vérifier et accepter une invitation (la personne n'a pas encore de compte) ;
    2. créer le compte d'un invité, bloquer/débloquer la connexion d'un membre ; créer le premier
       administrateur (commande `app.creer_admin`, identifiants lus dans .env) ;
    3. TRIX : enregistrer une action APRÈS classement par le serveur, exécuter les actions
       autorisées par la base, écrire les messages des conversations (après vérification de
       propriété avec le jeton du membre) ;
    4. tâche de fond : file d'actions, rappels et expirations, surveillance (résumé du matin,
       mails importants : signalements uniquement, jamais d'envoi) ;
    5. factures : LIRE les images d'identité (logos, cachet et signature du gérant) dans le
       stockage privé « facture-identite », qu'aucun membre ne peut lire directement. Lecture
       seule ; le cachet n'est dessiné que sur une facture approuvée (quatre yeux).
"""

from dataclasses import dataclass
from functools import lru_cache
from typing import Any

import httpx2

from app.core.config import get_settings

TIMEOUT = httpx2.Timeout(10.0)
BAN_PERMANENT = "876000h"  # environ 100 ans


class SupabaseIndisponible(Exception):
    """Supabase ne répond pas ou n'est pas configuré."""


@dataclass
class ErreurBase(Exception):
    """Erreur renvoyée par la base (code PostgreSQL, ex. 42501 = droit refusé)."""

    status: int
    code: str
    message: str


def _verifier(reponse: httpx2.Response) -> httpx2.Response:
    if reponse.status_code >= 500:
        raise SupabaseIndisponible(f"Supabase a répondu {reponse.status_code}")
    if reponse.status_code >= 400:
        try:
            corps = reponse.json()
        except ValueError:
            corps = {}
        raise ErreurBase(
            status=reponse.status_code,
            code=str(corps.get("code") or corps.get("error_code") or ""),
            message=str(corps.get("message") or corps.get("msg") or ""),
        )
    return reponse


class Supabase:
    def __init__(
        self,
        url: str,
        publishable_key: str,
        secret_key: str,
        client: httpx2.Client | None = None,
    ) -> None:
        self.url = url.rstrip("/")
        self._publishable = publishable_key
        self._secret = secret_key
        self._http = client or httpx2.Client(timeout=TIMEOUT)

    def _requete(self, methode: str, chemin: str, entetes: dict[str, str], **kwargs: Any):
        try:
            reponse = self._http.request(methode, f"{self.url}{chemin}", headers=entetes, **kwargs)
        except httpx2.HTTPError as exc:
            raise SupabaseIndisponible(type(exc).__name__) from exc
        return _verifier(reponse)

    # ---------------------------------------------------------------- côté membre (RLS)
    def utilisateur(self, jeton: str) -> dict[str, Any] | None:
        """Valide le jeton auprès de Supabase Auth. None si invalide, expiré ou session révoquée."""
        try:
            reponse = self._requete(
                "GET",
                "/auth/v1/user",
                {"apikey": self._publishable, "Authorization": f"Bearer {jeton}"},
            )
        except ErreurBase:
            return None
        return reponse.json()

    def as_user(self, jeton: str) -> "RestClient":
        return RestClient(self, {"apikey": self._publishable, "Authorization": f"Bearer {jeton}"})

    # Stockage de fichiers, toujours avec le jeton du membre : la RLS du stockage décide.
    def stockage_deposer(
        self, jeton: str, seau: str, chemin: str, contenu: bytes, type_mime: str
    ) -> None:
        self._requete(
            "POST",
            f"/storage/v1/object/{seau}/{chemin}",
            {
                "apikey": self._publishable,
                "Authorization": f"Bearer {jeton}",
                "Content-Type": type_mime,
                # Jamais d'écrasement : une nouvelle version = un nouveau fichier.
                "x-upsert": "false",
            },
            content=contenu,
        )

    def stockage_lien(self, jeton: str, seau: str, chemin: str, secondes: int) -> str:
        """Lien de téléchargement signé et éphémère (la RLS vérifie le droit de lecture)."""
        reponse = self._requete(
            "POST",
            f"/storage/v1/object/sign/{seau}/{chemin}",
            {"apikey": self._publishable, "Authorization": f"Bearer {jeton}"},
            json={"expiresIn": secondes},
        )
        return f"{self.url}/storage/v1{reponse.json()['signedURL']}"

    @property
    def anonyme(self) -> "RestClient":
        """Sans connexion (rôle « anon ») : uniquement ce que la RLS ouvre au public."""
        return RestClient(self, {"apikey": self._publishable})

    # ---------------------------------------------------------------- côté système (listé)
    @property
    def system(self) -> "RestClient":
        return RestClient(self, {"apikey": self._secret})

    def identite_facture(self, nom: str) -> bytes:
        """Tâche système 5 : lit une image d'identité des factures (lecture seule)."""
        reponse = self._requete(
            "GET",
            f"/storage/v1/object/facture-identite/{nom}",
            {"apikey": self._secret, "Authorization": f"Bearer {self._secret}"},
        )
        return reponse.content

    def admin_creer_utilisateur(self, email: str, mot_de_passe: str, nom: str) -> str:
        reponse = self._requete(
            "POST",
            "/auth/v1/admin/users",
            {"apikey": self._secret},
            json={
                "email": email,
                "password": mot_de_passe,
                # La possession de l'adresse est prouvée par le jeton d'invitation reçu par e-mail.
                "email_confirm": True,
                "user_metadata": {"full_name": nom},
            },
        )
        return reponse.json()["id"]

    def admin_supprimer_utilisateur(self, user_id: str) -> None:
        """Uniquement pour annuler un compte que NOUS venons de créer et qui n'a pas abouti."""
        self._requete("DELETE", f"/auth/v1/admin/users/{user_id}", {"apikey": self._secret})

    def admin_bloquer(self, user_id: str, bloque: bool) -> None:
        """Bloquer coupe toutes les sessions (rafraîchissement) et empêche la connexion."""
        self._requete(
            "PUT",
            f"/auth/v1/admin/users/{user_id}",
            {"apikey": self._secret},
            json={"ban_duration": BAN_PERMANENT if bloque else "none"},
        )


class RestClient:
    """Petit client PostgREST (API de la base)."""

    def __init__(self, sb: Supabase, entetes: dict[str, str]) -> None:
        self._sb = sb
        self._entetes = entetes

    def _appel(self, methode: str, table: str, *, params=None, json=None, retour=False):
        entetes = dict(self._entetes)
        if retour:
            entetes["Prefer"] = "return=representation"
        reponse = self._sb._requete(methode, f"/rest/v1/{table}", entetes, params=params, json=json)
        return reponse.json() if reponse.content else None

    def select(self, table: str, params: dict[str, str]) -> list[dict[str, Any]]:
        return self._appel("GET", table, params=params) or []

    def insert(self, table: str, ligne: dict[str, Any]) -> list[dict[str, Any]]:
        return self._appel("POST", table, json=ligne, retour=True) or []

    def update(
        self, table: str, filtres: dict[str, str], valeurs: dict[str, Any]
    ) -> list[dict[str, Any]]:
        return self._appel("PATCH", table, params=filtres, json=valeurs, retour=True) or []

    def rpc(self, fonction: str, arguments: dict[str, Any]) -> Any:
        return self._appel("POST", f"rpc/{fonction}", json=arguments)


@lru_cache
def _client_partage() -> Supabase | None:
    s = get_settings()
    if not (s.supabase_url and s.supabase_publishable_key and s.supabase_secret_key):
        return None
    return Supabase(
        s.supabase_url, s.supabase_publishable_key, s.supabase_secret_key.get_secret_value()
    )


def get_supabase() -> Supabase:
    client = _client_partage()
    if client is None:
        raise SupabaseIndisponible("Supabase n'est pas configuré")
    return client
