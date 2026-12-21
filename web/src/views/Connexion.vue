<script setup lang="ts">
import {
  Alert02Icon,
  ArrowLeft01Icon,
  ArrowRight01Icon,
  Loading03Icon,
  LockPasswordIcon,
  Mail01Icon,
  SecurityCheckIcon,
  Shield01Icon,
  SmartPhone01Icon,
  ViewIcon,
  ViewOffSlashIcon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { nextTick, ref } from "vue";
import { useRouter } from "vue-router";

import LogoTrix from "@/components/LogoTrix.vue";
import OrbiteOutils from "@/components/OrbiteOutils.vue";
import { api, ErreurApi, type Profil } from "@/lib/api";
import { supabase } from "@/lib/supabase";

type Etape = "identifiants" | "code" | "activation";

const router = useRouter();
const etape = ref<Etape>("identifiants");
// Après la création du compte par invitation, l'adresse est déjà remplie.
const email = ref(sessionStorage.getItem("trix-email-invite") ?? "");
sessionStorage.removeItem("trix-email-invite");
const motDePasse = ref("");
const voirMotDePasse = ref(false);
const code = ref("");
const enCours = ref(false);
const erreur = ref("");
const facteurId = ref("");
const qrCode = ref("");
const secret = ref("");
const champCode = ref<HTMLInputElement | null>(null);
// Un téléphone peut remplir e-mail et mot de passe enregistrés sans prévenir la page : on relit les champs.
const champEmail = ref<HTMLInputElement | null>(null);
const champMdp = ref<HTMLInputElement | null>(null);

// Un seul message, quel que soit le problème : on ne révèle pas si une adresse existe.
const IDENTIFIANTS_INCORRECTS = "Adresse e-mail ou mot de passe incorrect.";

async function allerA(suivante: Etape) {
  etape.value = suivante;
  code.value = "";
  erreur.value = "";
  await nextTick();
  champCode.value?.focus();
}

async function terminer() {
  try {
    await api<Profil>("/moi");
    await router.replace({ name: "accueil" });
  } catch (e) {
    await supabase.auth.signOut();
    etape.value = "identifiants";
    erreur.value =
      e instanceof ErreurApi && e.statut === 403
        ? "Votre compte n'a pas accès à TRIX. Contactez votre administrateur."
        : "Le serveur TRIX ne répond pas. Réessayez dans un instant.";
  }
}

async function seConnecter() {
  if (enCours.value) return;
  if (champEmail.value) email.value = champEmail.value.value;
  if (champMdp.value) motDePasse.value = champMdp.value.value;
  if (!email.value.trim() || !motDePasse.value) {
    erreur.value = "Saisissez votre adresse e-mail et votre mot de passe.";
    (email.value.trim() ? champMdp.value : champEmail.value)?.focus();
    return;
  }
  erreur.value = "";
  enCours.value = true;
  try {
    const { error } = await supabase.auth.signInWithPassword({
      email: email.value.trim(),
      password: motDePasse.value,
    });
    if (error) {
      erreur.value =
        error.status === 429
          ? "Trop de tentatives. Patientez quelques minutes avant de réessayer."
          : IDENTIFIANTS_INCORRECTS;
      return;
    }
    motDePasse.value = "";

    const { data: niveau } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
    const { data: facteurs } = await supabase.auth.mfa.listFactors();
    const verifie = facteurs?.totp.find((f) => f.status === "verified");
    if (verifie && niveau?.currentLevel !== "aal2") {
      facteurId.value = verifie.id;
      return allerA("code");
    }

    // Rôle qui exige la double vérification, pas encore activée : la base refuse l'accès
    // tant que la double vérification n'est pas faite (403) → on propose de l'activer.
    try {
      await api<Profil>("/moi");
      await router.replace({ name: "accueil" });
    } catch (e) {
      if (e instanceof ErreurApi && e.statut === 403 && !verifie) {
        await preparerActivation();
      } else {
        await terminer();
      }
    }
  } finally {
    enCours.value = false;
  }
}

async function preparerActivation() {
  // Supprime une éventuelle activation commencée mais jamais terminée.
  const { data } = await supabase.auth.mfa.listFactors();
  for (const f of data?.all ?? []) {
    if (f.status === "unverified") await supabase.auth.mfa.unenroll({ factorId: f.id });
  }
  const { data: inscription, error } = await supabase.auth.mfa.enroll({
    factorType: "totp",
    friendlyName: `TRIX ${new Date().toISOString().slice(0, 10)}`,
  });
  if (error || !inscription) {
    erreur.value = "Impossible de préparer la double vérification. Réessayez.";
    return;
  }
  facteurId.value = inscription.id;
  qrCode.value = inscription.totp.qr_code;
  secret.value = inscription.totp.secret;
  await allerA("activation");
}

async function verifierCode() {
  if (enCours.value) return;
  if (champCode.value) code.value = champCode.value.value.replace(/\D/g, "").slice(0, 6);
  if (!/^\d{6}$/.test(code.value)) {
    erreur.value = "Le code contient 6 chiffres.";
    return;
  }
  erreur.value = "";
  enCours.value = true;
  try {
    const { error } = await supabase.auth.mfa.challengeAndVerify({
      factorId: facteurId.value,
      code: code.value,
    });
    if (error) {
      erreur.value = "Code incorrect ou expiré. Utilisez le code affiché en ce moment.";
      code.value = "";
      return;
    }
    secret.value = "";
    qrCode.value = "";
    await terminer();
  } finally {
    enCours.value = false;
  }
}

async function retour() {
  await supabase.auth.signOut();
  secret.value = "";
  qrCode.value = "";
  await allerA("identifiants");
}

function filtrerCode(e: Event) {
  code.value = (e.target as HTMLInputElement).value.replace(/\D/g, "").slice(0, 6);
}
</script>

<template>
  <main class="page">
    <div class="visuel">
      <OrbiteOutils />
    </div>

    <div class="cote-formulaire">
      <div class="bloc-connexion">
        <header class="marque">
          <LogoTrix :taille="44" />
          <div>
            <p class="nom">TRIX</p>
            <p class="sous-nom">TRILLIONX</p>
          </div>
        </header>

        <!-- ------------------------------------------------ identifiants -->
        <form v-if="etape === 'identifiants'" novalidate @submit.prevent="seConnecter">
          <h1>Connexion</h1>
          <p class="intro">Accédez à votre espace de travail TRILLIONX.</p>

          <label class="champ">
            <span>Adresse e-mail</span>
            <div class="saisie">
              <HugeiconsIcon :icon="Mail01Icon" :size="18" class="icone" aria-hidden="true" />
              <input
                ref="champEmail"
                v-model="email"
                type="email"
                autocomplete="username"
                inputmode="email"
                placeholder="prenom.nom@trillionx.com"
                required
                autofocus
              />
            </div>
          </label>

          <label class="champ">
            <span>Mot de passe</span>
            <div class="saisie">
              <HugeiconsIcon :icon="LockPasswordIcon" :size="18" class="icone" aria-hidden="true" />
              <input
                ref="champMdp"
                v-model="motDePasse"
                :type="voirMotDePasse ? 'text' : 'password'"
                autocomplete="current-password"
                required
              />
              <button
                type="button"
                class="oeil"
                :aria-label="voirMotDePasse ? 'Masquer le mot de passe' : 'Afficher le mot de passe'"
                @click="voirMotDePasse = !voirMotDePasse"
              >
                <HugeiconsIcon :icon="voirMotDePasse ? ViewOffSlashIcon : ViewIcon" :size="18" />
              </button>
            </div>
          </label>

          <p v-if="erreur" class="erreur" role="alert">
            <HugeiconsIcon :icon="Alert02Icon" :size="18" aria-hidden="true" />{{ erreur }}
          </p>

          <button class="principal" type="submit" :disabled="enCours">
            <HugeiconsIcon v-if="enCours" :icon="Loading03Icon" :size="18" class="tourne" />
            <template v-else>
              Se connecter <HugeiconsIcon :icon="ArrowRight01Icon" :size="18" />
            </template>
          </button>

          <p class="aide">Mot de passe oublié ? Contactez votre administrateur.</p>
        </form>

        <!-- ------------------------------------------------ code -->
        <form v-else-if="etape === 'code'" novalidate @submit.prevent="verifierCode">
          <div class="pictogramme"><HugeiconsIcon :icon="SecurityCheckIcon" :size="26" /></div>
          <h1>Double vérification</h1>
          <p class="intro">
            Saisissez le code à 6 chiffres affiché dans votre application d'authentification.
          </p>
          <label class="champ">
            <span class="visuellement-cache">Code à 6 chiffres</span>
            <input
              ref="champCode"
              :value="code"
              class="code"
              inputmode="numeric"
              autocomplete="one-time-code"
              maxlength="6"
              placeholder="000000"
              @input="filtrerCode"
            />
          </label>
          <p v-if="erreur" class="erreur" role="alert">
            <HugeiconsIcon :icon="Alert02Icon" :size="18" aria-hidden="true" />{{ erreur }}
          </p>
          <button class="principal" type="submit" :disabled="enCours">
            <HugeiconsIcon v-if="enCours" :icon="Loading03Icon" :size="18" class="tourne" />
            <template v-else>Vérifier</template>
          </button>
          <button type="button" class="secondaire" @click="retour">
            <HugeiconsIcon :icon="ArrowLeft01Icon" :size="16" /> Utiliser un autre compte
          </button>
        </form>

        <!-- ------------------------------------------------ activation -->
        <form v-else novalidate @submit.prevent="verifierCode">
          <div class="pictogramme"><HugeiconsIcon :icon="Shield01Icon" :size="26" /></div>
          <h1>Activez la double vérification</h1>
          <p class="intro">
            Votre rôle protège des données sensibles. Scannez ce code avec une application
            d'authentification (Google Authenticator, Microsoft Authenticator…), puis saisissez le
            code affiché.
          </p>
          <div class="qr">
            <img :src="qrCode" alt="Code QR à scanner avec votre application d'authentification" />
          </div>
          <details class="cle">
            <summary>
              <HugeiconsIcon :icon="SmartPhone01Icon" :size="16" /> Impossible de scanner ?
            </summary>
            <p>Saisissez cette clé dans votre application :</p>
            <code>{{ secret }}</code>
          </details>
          <label class="champ">
            <span class="visuellement-cache">Code à 6 chiffres</span>
            <input
              ref="champCode"
              :value="code"
              class="code"
              inputmode="numeric"
              autocomplete="one-time-code"
              maxlength="6"
              placeholder="000000"
              @input="filtrerCode"
            />
          </label>
          <p v-if="erreur" class="erreur" role="alert">
            <HugeiconsIcon :icon="Alert02Icon" :size="18" aria-hidden="true" />{{ erreur }}
          </p>
          <button class="principal" type="submit" :disabled="enCours">
            <HugeiconsIcon v-if="enCours" :icon="Loading03Icon" :size="18" class="tourne" />
            <template v-else>Activer et continuer</template>
          </button>
          <button type="button" class="secondaire" @click="retour">
            <HugeiconsIcon :icon="ArrowLeft01Icon" :size="16" /> Annuler
          </button>
        </form>
      </div>

      <footer class="pied">
        <HugeiconsIcon :icon="Shield01Icon" :size="14" aria-hidden="true" />
        Accès réservé à l'équipe TRILLIONX · Connexion chiffrée
      </footer>
    </div>
  </main>
</template>

<style scoped>
.page {
  display: grid;
  grid-template-columns: minmax(0, 1.15fr) minmax(420px, 1fr);
  min-height: 100vh;
  padding: 16px;
  gap: 16px;
  background: var(--blanc);
}

.visuel {
  min-height: calc(100vh - 32px);
}

.cote-formulaire {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  padding: 32px 24px;
}

.bloc-connexion {
  width: 100%;
  max-width: 400px;
}

/* Entrée en cascade : marque, titre, champs, bouton. */
.bloc-connexion > *,
.bloc-connexion form > * {
  animation: apparaitre 0.7s var(--sortie) backwards;
}
.bloc-connexion form > *:nth-child(1) { animation-delay: 80ms; }
.bloc-connexion form > *:nth-child(2) { animation-delay: 140ms; }
.bloc-connexion form > *:nth-child(3) { animation-delay: 200ms; }
.bloc-connexion form > *:nth-child(4) { animation-delay: 260ms; }
.bloc-connexion form > *:nth-child(5) { animation-delay: 320ms; }
.bloc-connexion form > *:nth-child(6) { animation-delay: 380ms; }
.bloc-connexion form > *:nth-child(7) { animation-delay: 440ms; }

.visuel {
  /* sans filtre : un flou, même terminé, aplatirait l'orbite 3D */
  animation: apparaitre-plat 0.9s var(--sortie) backwards;
}

.marque {
  display: flex;
  align-items: center;
  gap: 12px;
  margin-bottom: 40px;
}

.monogramme {
  display: grid;
  place-items: center;
  width: 40px;
  height: 40px;
  border-radius: 11px;
  background: linear-gradient(135deg, var(--primaire), var(--accent));
  color: #fff;
  font-weight: 700;
  font-size: 18px;
  box-shadow: 0 6px 16px rgb(29 78 216 / 0.25);
}

.nom {
  margin: 0;
  font-weight: 700;
  font-size: 17px;
  letter-spacing: 0.02em;
}

.sous-nom {
  margin: 0;
  font-size: 11px;
  font-weight: 600;
  letter-spacing: 0.16em;
  color: var(--texte-discret);
}

h1 {
  margin: 0 0 6px;
  font-size: 28px;
  font-weight: 700;
  letter-spacing: -0.02em;
}

.intro {
  margin: 0 0 28px;
  color: var(--texte-doux);
}

.champ {
  display: block;
  margin-bottom: 18px;
}

.champ > span {
  display: block;
  margin-bottom: 6px;
  font-size: 13px;
  font-weight: 600;
  color: var(--texte);
}

.saisie {
  position: relative;
  display: flex;
  align-items: center;
}

.saisie .icone {
  position: absolute;
  left: 14px;
  color: var(--texte-discret);
  pointer-events: none;
}

input {
  width: 100%;
  height: 48px;
  padding: 0 14px 0 42px;
  border: 1px solid var(--bordure);
  border-radius: var(--rayon);
  background: var(--blanc);
  color: var(--texte);
  outline: none;
  transition:
    border-color 0.15s,
    box-shadow 0.15s;
}

input::placeholder {
  color: #94a3b8;
}

input:focus {
  border-color: var(--primaire);
  box-shadow: var(--focus);
}

.oeil {
  position: absolute;
  right: 6px;
  display: grid;
  place-items: center;
  width: 36px;
  height: 36px;
  border: 0;
  border-radius: 8px;
  background: transparent;
  color: var(--texte-discret);
  cursor: pointer;
}

.oeil:hover {
  background: var(--surface);
  color: var(--texte);
}

.saisie input[type="password"],
.saisie input[autocomplete="current-password"] {
  padding-right: 48px;
}

input.code {
  padding: 0;
  text-align: center;
  font-size: 26px;
  font-weight: 600;
  letter-spacing: 0.5em;
  height: 60px;
}

.principal {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 8px;
  width: 100%;
  height: 48px;
  margin-top: 6px;
  border: 0;
  border-radius: var(--rayon);
  background: var(--degrade);
  background-size: 160% 160%;
  color: #fff;
  font-weight: 600;
  cursor: pointer;
  box-shadow: 0 8px 20px rgb(29 78 216 / 0.25);
  transition:
    background-position 0.4s var(--sortie),
    box-shadow 0.25s,
    transform 0.15s var(--rebond);
}

.principal:hover:not(:disabled) {
  background-position: 100% 50%;
  box-shadow: 0 12px 28px rgb(29 78 216 / 0.35);
}

.principal:active:not(:disabled) {
  transform: translateY(1px);
}

.principal:disabled {
  opacity: 0.55;
  cursor: not-allowed;
}

.principal:focus-visible,
.secondaire:focus-visible,
.oeil:focus-visible {
  outline: none;
  box-shadow: var(--focus);
}

.secondaire {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  width: 100%;
  margin-top: 12px;
  padding: 10px;
  border: 0;
  border-radius: var(--rayon);
  background: transparent;
  color: var(--texte-doux);
  font-weight: 500;
  cursor: pointer;
}

.secondaire:hover {
  background: var(--surface);
  color: var(--texte);
}

.erreur {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  margin: 0 0 16px;
  padding: 10px 12px;
  border-radius: 10px;
  background: var(--danger-fond);
  color: var(--danger);
  font-size: 14px;
}

.aide {
  margin: 20px 0 0;
  text-align: center;
  font-size: 13px;
  color: var(--texte-discret);
}

.pictogramme {
  display: grid;
  place-items: center;
  width: 52px;
  height: 52px;
  margin-bottom: 18px;
  border-radius: 14px;
  background: rgb(29 78 216 / 0.08);
  color: var(--primaire);
}

.qr {
  display: grid;
  place-items: center;
  padding: 16px;
  margin-bottom: 12px;
  border: 1px solid var(--bordure);
  border-radius: var(--rayon);
  background: var(--surface);
}

.qr img {
  width: 180px;
  height: 180px;
}

.cle {
  margin-bottom: 18px;
  font-size: 13px;
  color: var(--texte-doux);
}

.cle summary {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  cursor: pointer;
  color: var(--primaire);
  font-weight: 500;
}

.cle code {
  display: block;
  padding: 8px 10px;
  border-radius: 8px;
  background: var(--surface);
  font-size: 13px;
  word-break: break-all;
}

.pied {
  display: flex;
  align-items: center;
  gap: 6px;
  margin-top: 48px;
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

@media (max-width: 900px) {
  .page {
    grid-template-columns: 1fr;
    padding: 12px;
  }
  .visuel {
    min-height: 300px;
    height: 42vh;
  }
  .cote-formulaire {
    padding: 28px 12px 24px;
  }
  .marque {
    margin-bottom: 28px;
  }
}
</style>
