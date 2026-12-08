// Service worker de TRIX : rend l'application installable et rapide à rouvrir.
// Sécurité : seuls les fichiers de l'INTERFACE (même origine) sont mis en cache. Jamais les
// réponses de l'API, de Supabase ni d'aucun autre site : aucune donnée de l'entreprise ni aucun
// jeton ne reste sur l'appareil par ce biais.
const VERSION = "trix-v1";
const COQUILLE = ["/", "/manifest.webmanifest", "/favicon.png", "/icone-192.png", "/icone-512.png"];

self.addEventListener("install", (evenement) => {
  evenement.waitUntil(caches.open(VERSION).then((cache) => cache.addAll(COQUILLE)));
  self.skipWaiting();
});

self.addEventListener("activate", (evenement) => {
  evenement.waitUntil(
    caches
      .keys()
      .then((cles) => Promise.all(cles.filter((c) => c !== VERSION).map((c) => caches.delete(c))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener("fetch", (evenement) => {
  const requete = evenement.request;
  const url = new URL(requete.url);
  if (requete.method !== "GET" || url.origin !== self.location.origin) return;

  // Pages : le réseau d'abord (toujours la dernière version), l'interface en cache hors ligne.
  if (requete.mode === "navigate") {
    evenement.respondWith(
      fetch(requete)
        .then((reponse) => {
          const copie = reponse.clone();
          if (reponse.ok) caches.open(VERSION).then((cache) => cache.put("/", copie));
          return reponse;
        })
        .catch(() => caches.match("/")),
    );
    return;
  }

  // Fichiers construits (nom unique par version) : le cache d'abord.
  if (url.pathname.startsWith("/assets/")) {
    evenement.respondWith(
      caches.match(requete).then(
        (enCache) =>
          enCache ||
          fetch(requete).then((reponse) => {
            if (reponse.ok) {
              const copie = reponse.clone();
              caches.open(VERSION).then((cache) => cache.put(requete, copie));
            }
            return reponse;
          }),
      ),
    );
  }
});
