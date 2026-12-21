<script setup lang="ts">
import {
  Alert02Icon,
  CheckmarkCircle02Icon,
  Loading03Icon,
  Shield01Icon,
  ViewIcon,
  ViewOffSlashIcon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref } from "vue";
import { useRouter } from "vue-router";

import LogoTrix from "@/components/LogoTrix.vue";
import { laDate } from "@/lib/format";
import { supabase } from "@/lib/supabase";

/**
 * Page publique du lien d'invitation (/invitation#jeton=…).
 * Le jeton est dans le fragment (#) : il n'est jamais envoyé à Cloudflare ni journalisé. Il est
 * retiré de la barre d'adresse dès la lecture. Toutes les vérifications sont refaites par le
 * serveur et la base ; cette page ne fait qu'aider la personne à remplir correctement.
 */
interface Info {
  email: string;
  role: string;
  expire_le: string;
}

const router = useRouter();
const etat = ref<"verification" | "formulaire" | "invalide" | "cree">("verification");
const info = ref<Info | null>(null);
const nom = ref("");
const motDePasse = ref("");
const confirmation = ref("");
const voir = ref(false);
const enCours = ref(false);
const erreur = ref("");
const doubleVerification = ref(false);
let jeton = "";

const REGLES = [
  { libelle: "12 caractères au moins", ok: (m: string) => m.length >= 12 && m.length <= 128 },
  { libelle: "une minuscule", ok: (m: string) => /[a-z]/.test(m) },
  { libelle: "une majuscule", ok: (m: string) => /[A-Z]/.test(m) },
  { libelle: "un chiffre", ok: (m: string) => /\d/.test(m) },
  { libelle: "un symbole (! ? # @ …)", ok: (m: string) => /[^A-Za-z0-9]/.test(m) },
];
const reglesOk = computed(() => REGLES.every((r) => r.ok(motDePasse.value)));
const identiques = computed(() => !!confirmation.value && confirmation.value === motDePasse.value);
const pret = computed(() => !!nom.value.trim() && reglesOk.value && identiques.value);

// Sur téléphone, le clavier (saisie prédictive) ne transmet le dernier mot qu'à la sortie du champ,
// et un mot de passe proposé par le téléphone peut être rempli sans prévenir la page. On lit donc
// la valeur à chaque frappe, et on relit les champs eux-mêmes au moment de valider.
const champNom = ref<HTMLInputElement | null>(null);
const champMdp = ref<HTMLInputElement | null>(null);
const champConf = ref<HTMLInputElement | null>(null);
const valeur = (e: Event) => (e.target as HTMLInputElement).value;

function relireChamps() {
  if (champNom.value) nom.value = champNom.value.value;
  if (champMdp.value) motDePasse.value = champMdp.value.value;
  if (champConf.value) confirmation.value = champConf.value.value;
}

/** Ce qui manque encore, dit simplement, avec le champ à reprendre. */
function manque(): { texte: string; champ: HTMLInputElement | null } | null {
  if (!nom.value.trim()) return { texte: "Indiquez votre nom complet.", champ: champNom.value };
  const absentes = REGLES.filter((r) => !r.ok(motDePasse.value)).map((r) => r.libelle);
  if (absentes.length) {
    return { texte: `Le mot de passe doit contenir : ${absentes.join(", ")}.`, champ: champMdp.value };
  }
  if (!identiques.value) {
    return { texte: "La confirmation ne correspond pas au mot de passe.", champ: champConf.value };
  }
  return null;
}

async function appeler<T>(chemin: string, corps: object): Promise<T> {
  const r = await fetch(`${import.meta.env.VITE_API_URL}${chemin}`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(corps),
  });
  if (!r.ok) {
    const e = new Error(String(r.status)) as Error & { statut: number };
    e.statut = r.status;
    throw e;
  }
  return r.json() as Promise<T>;
}

onMounted(async () => {
  jeton = new URLSearchParams(window.location.hash.slice(1)).get("jeton") ?? "";
  history.replaceState(null, "", "/invitation"); // le jeton quitte la barre d'adresse
  // Une autre session ouverte sur cet appareil ne doit pas se mélanger avec le nouveau compte.
  await supabase.auth.signOut({ scope: "local" });
  if (jeton.length < 20) {
    etat.value = "invalide";
    return;
  }
  try {
    info.value = await appeler<Info>("/invitations/verifier", { jeton });
    etat.value = "formulaire";
  } catch (e) {
    etat.value = (e as { statut?: number }).statut === 429 ? "formulaire" : "invalide";
    if (etat.value === "formulaire") {
      erreur.value = "Trop de tentatives. Patientez une minute puis rechargez la page.";
    }
  }
});

async function creer() {
  if (enCours.value || !info.value) return;
  relireChamps();
  const probleme = manque();
  if (probleme) {
    erreur.value = probleme.texte;
    probleme.champ?.focus();
    return;
  }
  erreur.value = "";
  enCours.value = true;
  try {
    const r = await appeler<{ role: string; double_verification_requise: boolean }>(
      "/invitations/accepter",
      { jeton, nom_complet: nom.value.trim(), mot_de_passe: motDePasse.value },
    );
    doubleVerification.value = r.double_verification_requise;
    sessionStorage.setItem("trix-email-invite", info.value.email);
    motDePasse.value = "";
    confirmation.value = "";
    jeton = "";
    etat.value = "cree";
  } catch (e) {
    const statut = (e as { statut?: number }).statut;
    erreur.value =
      statut === 422
        ? "Mot de passe refusé : vérifiez les règles ci-dessous."
        : statut === 429
          ? "Trop de tentatives. Patientez une minute puis réessayez."
          : statut === 400
            ? "Cette invitation n'est plus valable (déjà utilisée, annulée ou expirée)."
            : "Le serveur TRIX ne répond pas. Réessayez dans un instant.";
  } finally {
    enCours.value = false;
  }
}
</script>

<template>
  <main class="page-invitation">
    <section class="bloc">
      <header class="marque">
        <LogoTrix :taille="44" />
        <div>
          <p class="nom">TRIX</p>
          <p class="sous-nom">TRILLIONX</p>
        </div>
      </header>

      <div v-if="etat === 'verification'" class="centre" aria-live="polite">
        <HugeiconsIcon :icon="Loading03Icon" :size="28" class="tourne" />
        <p>Vérification de votre invitation…</p>
      </div>

      <div v-else-if="etat === 'invalide'" class="centre">
        <span class="picto alerte"><HugeiconsIcon :icon="Alert02Icon" :size="26" /></span>
        <h1>Invitation invalide ou expirée</h1>
        <p class="intro">
          Un lien d'invitation est valable 24 heures et ne sert qu'une fois. Demandez à votre
          administrateur de vous en envoyer un nouveau.
        </p>
        <RouterLink :to="{ name: 'connexion' }" class="btn btn-secondaire">J'ai déjà un compte</RouterLink>
      </div>

      <div v-else-if="etat === 'cree'" class="centre">
        <span class="picto ok"><HugeiconsIcon :icon="CheckmarkCircle02Icon" :size="26" /></span>
        <h1>Votre compte est créé</h1>
        <p class="intro">
          Connectez-vous maintenant avec votre adresse e-mail et le mot de passe choisi.
          <template v-if="doubleVerification">
            Votre rôle demande la <strong>double vérification</strong> : préparez une application
            d'authentification sur votre téléphone (Google Authenticator ou Microsoft
            Authenticator). TRIX vous affichera un code QR à scanner.
          </template>
        </p>
        <button type="button" class="btn btn-primaire large" @click="router.replace({ name: 'connexion' })">
          Se connecter
        </button>
      </div>

      <form v-else novalidate @submit.prevent="creer">
        <h1>Bienvenue dans TRIX</h1>
        <p class="intro">
          Vous êtes invité(e) en tant que <strong>{{ info?.role }}</strong>. Créez votre compte
          pour rejoindre l'équipe TRILLIONX.
        </p>

        <label class="champ">Adresse e-mail
          <input class="entree" type="email" :value="info?.email" disabled autocomplete="username" />
        </label>
        <label class="champ">Votre nom complet *
          <input
            ref="champNom"
            :value="nom"
            class="entree"
            maxlength="200"
            autocomplete="name"
            autocapitalize="words"
            required
            @input="nom = valeur($event)"
            @change="nom = valeur($event)"
          />
        </label>
        <label class="champ">Mot de passe *
          <span class="avec-oeil">
            <input
              ref="champMdp"
              :value="motDePasse"
              class="entree"
              autocapitalize="off"
              autocorrect="off"
              spellcheck="false"
              @input="motDePasse = valeur($event)"
              @change="motDePasse = valeur($event)"
              :type="voir ? 'text' : 'password'"
              maxlength="128"
              autocomplete="new-password"
              required
            />
            <button type="button" class="oeil" :aria-label="voir ? 'Masquer' : 'Afficher'" @click="voir = !voir">
              <HugeiconsIcon :icon="voir ? ViewOffSlashIcon : ViewIcon" :size="18" />
            </button>
          </span>
        </label>
        <ul class="regles" aria-label="Règles du mot de passe">
          <li v-for="r in REGLES" :key="r.libelle" :class="{ ok: r.ok(motDePasse) }">{{ r.libelle }}</li>
        </ul>
        <label class="champ">Confirmez le mot de passe *
          <input
            ref="champConf"
            :value="confirmation"
            class="entree"
            autocapitalize="off"
            autocorrect="off"
            spellcheck="false"
            @input="confirmation = valeur($event)"
            @change="confirmation = valeur($event)"
            :type="voir ? 'text' : 'password'"
            maxlength="128"
            autocomplete="new-password"
            required
          />
        </label>
        <p v-if="confirmation && !identiques" class="petit-erreur">Les deux mots de passe sont différents.</p>

        <p v-if="erreur" class="erreur" role="alert">
          <HugeiconsIcon :icon="Alert02Icon" :size="18" />{{ erreur }}
        </p>

        <button type="submit" class="btn btn-primaire large" :class="{ incomplet: !pret }" :disabled="enCours">
          <HugeiconsIcon v-if="enCours" :icon="Loading03Icon" :size="18" class="tourne" />
          <template v-else>Créer mon compte</template>
        </button>
        <p v-if="info" class="expire">Invitation valable jusqu'au {{ laDate(info.expire_le) }}.</p>
      </form>

      <footer class="pied">
        <HugeiconsIcon :icon="Shield01Icon" :size="14" aria-hidden="true" />
        Accès réservé à l'équipe TRILLIONX · Connexion chiffrée
      </footer>
    </section>
  </main>
</template>

<style scoped>
.page-invitation {
  display: grid;
  place-items: center;
  min-height: 100dvh;
  padding: 24px 16px;
  background: var(--degrade-doux);
}
.bloc {
  width: min(460px, 100%);
  padding: 28px 24px;
  border: 1px solid var(--bordure-bleue);
  border-radius: 22px;
  background: var(--blanc);
  box-shadow: 0 30px 80px rgb(15 23 42 / 0.12);
}
.marque {
  display: flex;
  align-items: center;
  gap: 12px;
  margin-bottom: 22px;
}
.nom {
  margin: 0;
  font-weight: 800;
  font-size: 18px;
}
.sous-nom {
  margin: 0;
  font-size: 12px;
  color: var(--texte-discret);
  letter-spacing: 0.08em;
}
h1 {
  margin: 0 0 6px;
  font-size: 22px;
}
.intro {
  margin: 0 0 18px;
  color: var(--texte-doux);
}
form {
  display: flex;
  flex-direction: column;
  gap: 12px;
}
.centre {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 8px;
  text-align: center;
}
.picto {
  display: grid;
  place-items: center;
  width: 52px;
  height: 52px;
  border-radius: 16px;
}
.picto.alerte {
  background: var(--alerte-fond);
  color: var(--alerte);
}
.picto.ok {
  background: rgb(22 163 74 / 0.1);
  color: var(--succes);
}
.avec-oeil {
  position: relative;
  display: block;
}
.avec-oeil .entree {
  padding-right: 44px;
}
.oeil {
  position: absolute;
  top: 50%;
  right: 8px;
  transform: translateY(-50%);
  display: grid;
  place-items: center;
  width: 32px;
  height: 32px;
  border: 0;
  background: transparent;
  color: var(--texte-discret);
  cursor: pointer;
}
.regles {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  margin: -4px 0 0;
  padding: 0;
  list-style: none;
}
.regles li {
  padding: 2px 10px;
  border-radius: 999px;
  background: var(--surface);
  color: var(--texte-discret);
  font-size: 12px;
}
.regles li.ok {
  background: rgb(22 163 74 / 0.1);
  color: var(--succes);
}
.regles li.ok::before {
  content: "✓ ";
}
.petit-erreur {
  margin: -6px 0 0;
  color: var(--danger);
  font-size: 13px;
}
.erreur {
  display: flex;
  align-items: center;
  gap: 8px;
  margin: 0;
  padding: 10px 12px;
  border-radius: var(--rayon);
  background: var(--danger-fond);
  color: var(--danger);
  font-size: 14px;
}
.large {
  width: 100%;
  min-height: 46px;
  margin-top: 4px;
}
/* Formulaire pas encore complet : bouton plus pâle mais toujours cliquable (il dit ce qui manque). */
.large.incomplet {
  opacity: 0.75;
}
.expire {
  margin: 0;
  text-align: center;
  font-size: 12px;
  color: var(--texte-discret);
}
.pied {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  margin-top: 22px;
  font-size: 12px;
  color: var(--texte-discret);
}
.tourne {
  animation: tourner 0.9s linear infinite;
}
@keyframes tourner {
  to {
    transform: rotate(360deg);
  }
}
</style>
