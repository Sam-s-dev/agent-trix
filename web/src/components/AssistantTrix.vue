<script setup lang="ts">
import {
  Add01Icon,
  AiBrain01Icon,
  Alert02Icon,
  ArrowLeft01Icon,
  Cancel01Icon,
  Clock01Icon,
  SentIcon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, nextTick, ref, watch } from "vue";
import { useRoute, useRouter } from "vue-router";

import LogoTrix from "@/components/LogoTrix.vue";
import { nomOutil, STATUTS } from "@/lib/actions";
import { api, ErreurApi } from "@/lib/api";
import { assistant } from "@/lib/assistant";
import { ilYa, rendreMarkdown } from "@/lib/format";
import { json } from "@/lib/requete";
import { actualiserChiffres, session } from "@/lib/session";
import { toast } from "@/lib/toasts";

interface Conversation {
  id: string;
  space_id: string;
  title: string;
  updated_at: string;
}
interface Message {
  id: number | string;
  role: "membre" | "trix" | "outil";
  content: string;
  tool_name?: string | null;
  suspicious?: boolean;
  actions?: { id: string; outil: string; niveau: string; statut: string; resume: string }[];
}
interface Reponse {
  reponse: string;
  actions: { id: string; outil: string; niveau: string; statut: string; resume: string }[];
  alerte_manipulation: boolean;
  souvenirs: string[];
}

const route = useRoute();
const router = useRouter();
const ouvert = ref(false);
const vue = ref<"discussion" | "historique">("discussion");
const conversations = ref<Conversation[]>([]);
const courante = ref<Conversation | null>(null);
const messages = ref<Message[]>([]);
const saisie = ref("");
const enCours = ref(false);
const zone = ref<HTMLElement | null>(null);
const champ = ref<HTMLTextAreaElement | null>(null);

const SUGGESTIONS = [
  "Résume mes derniers mails",
  "Quelles opportunités dois-je relancer ?",
  "Retiens que je préfère les rendez-vous le matin",
];

const espaceCourant = computed(() => {
  const id = String(route.params.espace ?? "");
  const ids = session.navigation.map((e) => e.id);
  return ids.includes(id) ? id : ids.includes("tableau_de_bord") ? "tableau_de_bord" : ids[0];
});

async function defiler() {
  await nextTick();
  zone.value?.scrollTo({ top: zone.value.scrollHeight, behavior: "smooth" });
}

async function ouvrir() {
  ouvert.value = !ouvert.value;
  if (ouvert.value) {
    const id = sessionStorage.getItem("trix-conversation");
    if (id && !courante.value) await reprendre(id);
    await nextTick();
    champ.value?.focus();
  }
}

async function chargerHistorique() {
  vue.value = "historique";
  conversations.value = await api<Conversation[]>("/trix/conversations").catch(() => []);
}

async function reprendre(id: string) {
  try {
    const liste = await api<Message[]>(`/trix/conversations/${id}/messages`);
    const toutes = conversations.value.length ? conversations.value : await api<Conversation[]>("/trix/conversations");
    courante.value = toutes.find((c) => c.id === id) ?? null;
    if (!courante.value) return nouvelle();
    messages.value = liste;
    sessionStorage.setItem("trix-conversation", id);
    vue.value = "discussion";
    await defiler();
  } catch {
    nouvelle();
  }
}

function nouvelle() {
  courante.value = null;
  messages.value = [];
  sessionStorage.removeItem("trix-conversation");
  vue.value = "discussion";
  nextTick(() => champ.value?.focus());
}

async function envoyer(texte = saisie.value) {
  texte = texte.trim();
  if (!texte || enCours.value || !espaceCourant.value) return;
  saisie.value = "";
  enCours.value = true;
  messages.value.push({ id: `m-${Date.now()}`, role: "membre", content: texte });
  await defiler();
  try {
    if (!courante.value) {
      courante.value = await api<Conversation>("/trix/conversations", json({ espace: espaceCourant.value }));
      sessionStorage.setItem("trix-conversation", courante.value.id);
    }
    const r = await api<Reponse>(`/trix/conversations/${courante.value.id}/messages`, json({ texte }));
    messages.value.push({ id: `t-${Date.now()}`, role: "trix", content: r.reponse, actions: r.actions, suspicious: r.alerte_manipulation });
    r.souvenirs.forEach((s) => toast(`TRIX a retenu : « ${s} »`, "trix", 6000));
    if (r.actions.length) actualiserChiffres();
  } catch (e) {
    const message = e instanceof ErreurApi ? e.message : "TRIX ne répond pas. Réessayez dans un instant.";
    messages.value.push({ id: `e-${Date.now()}`, role: "trix", content: message, suspicious: true });
  } finally {
    enCours.value = false;
    await defiler();
    champ.value?.focus();
  }
}

function clavier(e: KeyboardEvent) {
  if (e.key === "Enter" && !e.shiftKey) {
    e.preventDefault();
    envoyer();
  }
}

watch(saisie, async () => {
  await nextTick();
  if (champ.value) {
    champ.value.style.height = "auto";
    champ.value.style.height = `${Math.min(champ.value.scrollHeight, 140)}px`;
  }
});

// Une demande venue d'un écran (ex. « Analyse de TRIX ») : ouvrir et l'envoyer.
watch(
  () => assistant.demande,
  async (demande) => {
    if (!demande) return;
    assistant.demande = null;
    if (!ouvert.value) await ouvrir();
    vue.value = "discussion";
    await envoyer(demande);
  },
);

function voirMemoire() {
  ouvert.value = false;
  router.push({ name: "sous-espace", params: { espace: "notifications_journal", sous: "noj_preferences" } });
}
</script>

<template>
  <button type="button" class="orbe" :class="{ ouvert }" :aria-label="ouvert ? 'Fermer TRIX' : 'Parler à TRIX'" @click="ouvrir">
    <span class="halo" aria-hidden="true"></span>
    <HugeiconsIcon v-if="ouvert" :icon="Cancel01Icon" :size="26" />
    <LogoTrix v-else :taille="46" rond vivant />
  </button>

  <Transition name="panneau">
    <aside v-if="ouvert" class="panneau-trix" aria-label="Conversation avec TRIX">
      <header>
        <button v-if="vue === 'historique'" type="button" class="btn btn-fantome btn-icone" aria-label="Retour" @click="vue = 'discussion'">
          <HugeiconsIcon :icon="ArrowLeft01Icon" :size="18" />
        </button>
        <LogoTrix v-else :taille="36" vivant />
        <div class="titre">
          <p class="nom">{{ vue === "historique" ? "Vos conversations" : "TRIX" }}</p>
          <p class="sous">{{ vue === "historique" ? "TRIX se souvient de chacune" : courante?.title ?? "Votre assistant TRILLIONX" }}</p>
        </div>
        <button type="button" class="btn btn-fantome btn-icone" title="Mémoire de TRIX" aria-label="Mémoire de TRIX" @click="voirMemoire">
          <HugeiconsIcon :icon="AiBrain01Icon" :size="18" />
        </button>
        <button type="button" class="btn btn-fantome btn-icone" title="Historique" aria-label="Historique" @click="chargerHistorique">
          <HugeiconsIcon :icon="Clock01Icon" :size="18" />
        </button>
        <button type="button" class="btn btn-fantome btn-icone" title="Nouvelle conversation" aria-label="Nouvelle conversation" @click="nouvelle">
          <HugeiconsIcon :icon="Add01Icon" :size="18" />
        </button>
        <button type="button" class="btn btn-fantome btn-icone fermer-mobile" aria-label="Fermer TRIX" @click="ouvert = false">
          <HugeiconsIcon :icon="Cancel01Icon" :size="20" />
        </button>
      </header>

      <Transition name="fondu" mode="out-in">
        <div v-if="vue === 'historique'" key="h" class="historique">
          <p v-if="!conversations.length" class="vide">Aucune conversation pour l'instant.</p>
          <button v-for="(c, i) in conversations" :key="c.id" type="button" class="conv apparait" :style="{ '--i': Math.min(i, 12) }" @click="reprendre(c.id)">
            <span class="conv-titre">{{ c.title }}</span>
            <span class="conv-date">{{ ilYa(c.updated_at) }}</span>
          </button>
        </div>

        <div v-else key="d" ref="zone" class="discussion">
          <div v-if="!messages.length" class="accueil">
            <span class="grand-avatar"><LogoTrix :taille="76" vivant /></span>
            <p class="bonjour">Bonjour {{ session.profil?.full_name.split(" ")[0] }}</p>
            <p class="aide">Je lis, je prépare et je vous propose. Les envois importants attendent toujours votre accord.</p>
            <div class="suggestions">
              <button v-for="(s, i) in SUGGESTIONS" :key="s" type="button" class="suggestion apparait" :style="{ '--i': i + 2 }" @click="envoyer(s)">{{ s }}</button>
            </div>
          </div>

          <TransitionGroup name="bulle">
            <template v-for="m in messages" :key="m.id">
              <div v-if="m.role === 'membre'" class="bulle moi">{{ m.content }}</div>
              <div v-else-if="m.role === 'trix' && m.content" class="bloc-trix">
                <LogoTrix :taille="26" rond class="mini" />
                <div class="bulle trix" :class="{ alerte: m.suspicious }">
                  <p v-if="m.suspicious" class="avertissement"><HugeiconsIcon :icon="Alert02Icon" :size="16" /> Attention</p>
                  <div class="md" v-html="rendreMarkdown(m.content)"></div>
                </div>
                <div v-if="m.actions?.length" class="actions">
                  <span v-for="a in m.actions" :key="a.id" class="action">
                    {{ nomOutil(a.outil) }}
                    <span class="pastille-etat" :class="STATUTS[a.statut]?.classe">{{ STATUTS[a.statut]?.libelle ?? a.statut }}</span>
                  </span>
                </div>
              </div>
              <span v-else-if="m.role === 'outil' && m.tool_name" class="outil-utilise">{{ nomOutil(m.tool_name) }}</span>
            </template>
          </TransitionGroup>

          <div v-if="enCours" class="ecrit" aria-live="polite">
            <span></span><span></span><span></span>
            <em>TRIX réfléchit…</em>
          </div>
        </div>
      </Transition>

      <form v-if="vue === 'discussion'" class="saisie" @submit.prevent="envoyer()">
        <textarea
          ref="champ"
          v-model="saisie"
          rows="1"
          maxlength="4000"
          placeholder="Écrivez à TRIX…"
          :disabled="enCours"
          @keydown="clavier"
        ></textarea>
        <button type="submit" class="envoi" :disabled="enCours || !saisie.trim()" aria-label="Envoyer">
          <HugeiconsIcon :icon="SentIcon" :size="18" />
        </button>
      </form>
    </aside>
  </Transition>
</template>

<style scoped>
.orbe {
  position: fixed;
  right: 24px;
  bottom: 24px;
  z-index: 45;
  display: grid;
  place-items: center;
  width: 60px;
  height: 60px;
  border: 0;
  border-radius: 50%;
  background: var(--degrade);
  background-size: 180% 180%;
  color: #fff;
  cursor: pointer;
  box-shadow: 0 12px 30px rgb(29 78 216 / 0.35);
  animation: respirer 6s ease-in-out infinite;
  transition:
    transform 0.3s var(--rebond),
    box-shadow 0.3s;
}
.orbe:hover {
  transform: scale(1.07);
  box-shadow: 0 16px 40px rgb(29 78 216 / 0.45);
}
.orbe:focus-visible {
  outline: none;
  box-shadow: var(--focus), 0 12px 30px rgb(29 78 216 / 0.35);
}
.orbe.ouvert {
  animation: none;
}
.halo {
  position: absolute;
  inset: -6px;
  border-radius: 50%;
  border: 2px solid var(--ciel);
  opacity: 0;
  animation: onde 2.8s var(--sortie) infinite;
}
.orbe.ouvert .halo {
  display: none;
}
@keyframes respirer {
  50% {
    background-position: 100% 50%;
  }
}
@keyframes onde {
  0% {
    transform: scale(0.9);
    opacity: 0.6;
  }
  100% {
    transform: scale(1.45);
    opacity: 0;
  }
}

.panneau-trix {
  position: fixed;
  right: 24px;
  bottom: 96px;
  z-index: 44;
  display: flex;
  flex-direction: column;
  width: min(420px, calc(100vw - 32px));
  height: min(640px, calc(100dvh - 128px));
  border-radius: 22px;
  background: var(--blanc);
  border: 1px solid var(--bordure-bleue);
  box-shadow: 0 30px 80px rgb(15 23 42 / 0.22);
  overflow: hidden;
}
header {
  display: flex;
  align-items: center;
  gap: 6px;
  padding: 14px 12px 12px 16px;
  background: var(--degrade-doux);
  border-bottom: 1px solid var(--bordure-bleue);
}
.avatar-trix {
  display: grid;
  place-items: center;
  width: 36px;
  height: 36px;
  border-radius: 12px;
  background: var(--degrade);
  color: #fff;
  flex-shrink: 0;
}
.titre {
  flex: 1;
  min-width: 0;
  margin-left: 6px;
}
.nom {
  margin: 0;
  font-weight: 700;
}
.sous {
  margin: 0;
  font-size: 12px;
  color: var(--texte-discret);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}

.discussion,
.historique {
  flex: 1;
  min-height: 0;
  overflow-x: hidden;
  overflow-y: auto;
  overscroll-behavior: contain;
  padding: 16px;
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.accueil {
  display: flex;
  flex-direction: column;
  align-items: center;
  text-align: center;
  margin: auto 0;
  padding: 10px;
}
.grand-avatar {
  display: grid;
  place-items: center;
  margin-bottom: 14px;
  border-radius: 24px;
  box-shadow: 0 0 0 8px var(--bleu-50), var(--ombre-bleue);
  animation: flotter 4s ease-in-out infinite;
}
@keyframes flotter {
  50% {
    transform: translateY(-6px);
  }
}
.bonjour {
  margin: 0;
  font-size: 18px;
  font-weight: 700;
}
.aide {
  margin: 6px 0 16px;
  font-size: 13px;
  color: var(--texte-doux);
}
.suggestions {
  display: flex;
  flex-direction: column;
  gap: 8px;
  width: 100%;
}
.suggestion {
  padding: 10px 14px;
  border: 1px solid var(--bordure-bleue);
  border-radius: 12px;
  background: var(--blanc);
  color: var(--primaire);
  font-size: 13px;
  font-weight: 500;
  text-align: left;
  cursor: pointer;
  transition:
    transform var(--moyen) var(--sortie),
    background var(--rapide);
}
.suggestion:hover {
  background: var(--bleu-50);
  transform: translateX(4px);
}

.bulle {
  max-width: 88%;
  padding: 10px 14px;
  border-radius: 16px;
  font-size: 14px;
  line-height: 1.5;
  min-width: 0;
  overflow-wrap: anywhere;
}
.bloc-trix > .bulle.trix {
  max-width: 100%;
}
.bulle.moi {
  align-self: flex-end;
  background: var(--degrade);
  color: #fff;
  border-bottom-right-radius: 6px;
  white-space: pre-wrap;
}
.bloc-trix {
  display: grid;
  grid-template-columns: 26px minmax(0, 1fr);
  column-gap: 8px;
  row-gap: 6px;
  align-items: start;
}
.bloc-trix > :not(.mini) {
  grid-column: 2;
  justify-self: start;
}
.mini {
  grid-row: 1;
  margin-top: 2px;
}
.bulle.trix {
  background: var(--surface-bleue);
  border: 1px solid var(--bordure-bleue);
  border-bottom-left-radius: 6px;
}
.bulle.trix.alerte {
  background: var(--alerte-fond);
  border-color: #fde68a;
}
.avertissement {
  display: flex;
  align-items: center;
  gap: 6px;
  margin: 0 0 4px;
  font-weight: 700;
  color: var(--alerte);
  font-size: 12px;
}
.md :deep(p) {
  margin: 0 0 6px;
}
.md :deep(p:last-child) {
  margin-bottom: 0;
}
.md :deep(ul),
.md :deep(ol) {
  margin: 4px 0 6px;
  padding-left: 18px;
}
/* Un tableau large défile DANS sa bulle, jamais la page entière. */
.md :deep(.tableau-md) {
  max-width: 100%;
  margin: 6px 0;
  overflow-x: auto;
  overscroll-behavior-x: contain;
  -webkit-overflow-scrolling: touch;
}
.md :deep(td) {
  min-width: 110px;
  overflow-wrap: normal;
  vertical-align: top;
}
.md :deep(table) {
  width: 100%;
  border-collapse: collapse;
  font-size: 12px;
}
.md :deep(th),
.md :deep(td) {
  padding: 4px 6px;
  border: 1px solid var(--bordure-bleue);
  text-align: left;
}
.md :deep(th) {
  background: var(--bleu-50);
}
.md :deep(code) {
  padding: 1px 4px;
  border-radius: 4px;
  background: var(--bleu-50);
  font-size: 12px;
}
.md :deep(.titre-md) {
  font-weight: 700;
}
.actions {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
.action {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 4px 4px 4px 10px;
  border-radius: 999px;
  background: var(--blanc);
  border: 1px solid var(--bordure);
  font-size: 12px;
  color: var(--texte-doux);
}
.outil-utilise {
  align-self: flex-start;
  font-size: 11px;
  color: var(--texte-discret);
  padding-left: 6px;
}
.outil-utilise::before {
  content: "↳ ";
}
.ecrit {
  display: flex;
  align-items: center;
  gap: 4px;
  padding: 10px 14px;
  align-self: flex-start;
  border-radius: 16px;
  background: var(--surface-bleue);
}
.ecrit span {
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: var(--bleu-500);
  animation: rebondir 1.2s infinite ease-in-out;
}
.ecrit span:nth-child(2) {
  animation-delay: 0.15s;
}
.ecrit span:nth-child(3) {
  animation-delay: 0.3s;
}
.ecrit em {
  margin-left: 6px;
  font-size: 12px;
  color: var(--texte-discret);
}
@keyframes rebondir {
  0%,
  80%,
  100% {
    transform: translateY(0);
    opacity: 0.5;
  }
  40% {
    transform: translateY(-5px);
    opacity: 1;
  }
}
.bulle-enter-active {
  transition:
    transform 0.4s var(--rebond),
    opacity 0.25s ease;
}
.bulle-enter-from {
  transform: translateY(10px) scale(0.96);
  opacity: 0;
}

.conv {
  display: flex;
  justify-content: space-between;
  gap: 12px;
  padding: 12px 14px;
  border: 1px solid var(--bordure);
  border-radius: 12px;
  background: var(--blanc);
  text-align: left;
  cursor: pointer;
  transition:
    border-color var(--rapide),
    transform var(--moyen) var(--sortie);
}
.conv:hover {
  border-color: var(--bleu-300);
  transform: translateX(4px);
}
.conv-titre {
  font-weight: 600;
  font-size: 14px;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.conv-date {
  flex-shrink: 0;
  font-size: 12px;
  color: var(--texte-discret);
}
.vide {
  margin: auto;
  color: var(--texte-discret);
}

.saisie {
  display: flex;
  align-items: flex-end;
  gap: 8px;
  padding: 12px;
  border-top: 1px solid var(--bordure);
}
textarea {
  flex: 1;
  min-height: 42px;
  max-height: 140px;
  padding: 10px 14px;
  border: 1px solid var(--bordure);
  border-radius: 14px;
  resize: none;
  outline: none;
  font-size: 14px;
  line-height: 1.45;
  transition:
    border-color var(--rapide),
    box-shadow var(--rapide);
}
textarea:focus {
  border-color: var(--primaire);
  box-shadow: var(--focus);
}
.envoi {
  display: grid;
  place-items: center;
  width: 42px;
  height: 42px;
  border: 0;
  border-radius: 12px;
  background: var(--degrade);
  color: #fff;
  cursor: pointer;
  transition: transform var(--rapide) var(--rebond);
}
.envoi:hover:not(:disabled) {
  transform: rotate(-12deg) scale(1.05);
}
.envoi:disabled {
  opacity: 0.45;
  cursor: not-allowed;
}

.fermer-mobile {
  display: none;
}

/* Téléphone : plein écran, comme une application de discussion. La hauteur suit l'écran
   visible (100dvh) : le champ reste au-dessus du clavier, rien ne bouge sur le côté. */
@media (max-width: 600px) {
  .panneau-trix {
    inset: 0;
    width: 100%;
    height: 100dvh;
    border: 0;
    border-radius: 0;
    box-shadow: none;
    z-index: 60;
  }
  header {
    padding: calc(10px + env(safe-area-inset-top)) 8px 10px 12px;
  }
  .fermer-mobile {
    display: grid;
  }
  .saisie {
    padding: 10px 10px calc(10px + env(safe-area-inset-bottom));
    background: var(--blanc);
  }
  .bulle {
    max-width: 92%;
  }
  .orbe {
    right: 16px;
    bottom: calc(16px + env(safe-area-inset-bottom));
  }
  .orbe.ouvert {
    display: none;
  }
  .suggestion:hover,
  .conv:hover,
  .envoi:hover:not(:disabled) {
    transform: none;
  }
}
</style>
