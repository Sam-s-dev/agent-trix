<script setup lang="ts">
import { Notification03Icon, Tick02Icon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { onMounted, ref } from "vue";
import { useRouter } from "vue-router";

import EtatVide from "@/components/EtatVide.vue";
import { api } from "@/lib/api";
import { ilYa } from "@/lib/format";
import { essayer, json } from "@/lib/requete";
import { actualiserChiffres } from "@/lib/session";

interface Notification {
  id: string;
  level: "info" | "a_valider" | "urgent" | "erreur";
  title: string;
  body: string;
  action_id: string | null;
  created_at: string;
  read_at: string | null;
}
const NIVEAUX = {
  info: { libelle: "Info", classe: "" },
  a_valider: { libelle: "À valider", classe: "alerte" },
  urgent: { libelle: "Urgent", classe: "danger" },
  erreur: { libelle: "Erreur", classe: "danger" },
};

const router = useRouter();
const notifications = ref<Notification[]>([]);
const chargement = ref(true);
const nonLues = () => notifications.value.filter((n) => !n.read_at).length;

async function charger() {
  notifications.value = (await essayer(() => api<Notification[]>("/notifications?limite=100"))) ?? [];
  chargement.value = false;
}
onMounted(charger);

async function lire(n: Notification) {
  if (!n.read_at) {
    n.read_at = new Date().toISOString();
    await essayer(() => api(`/notifications/${n.id}/lue`, json({})));
    actualiserChiffres();
  }
  if (n.level === "a_valider" && n.action_id) {
    await router.push({ name: "sous-espace", params: { espace: "approbations", sous: "app_en_attente" } });
  }
}

async function toutLire() {
  if (await essayer(() => api("/notifications/tout-lire", json({})), "Tout est marqué comme lu.")) {
    const maintenant = new Date().toISOString();
    notifications.value.forEach((n) => (n.read_at ??= maintenant));
    actualiserChiffres();
  }
}
</script>

<template>
  <div class="cadre">
    <div class="barre-outils">
      <p class="compte">{{ nonLues() }} non lue(s)</p>
      <span class="espace-flex"></span>
      <button type="button" class="btn btn-secondaire" :disabled="!nonLues()" @click="toutLire">
        <HugeiconsIcon :icon="Tick02Icon" :size="18" /> Tout marquer comme lu
      </button>
    </div>
    <div v-if="chargement" class="liste">
      <div v-for="i in 4" :key="i" class="squelette" style="height: 74px"></div>
    </div>
    <section v-else-if="!notifications.length" class="carte">
      <EtatVide :icone="Notification03Icon" titre="Aucune notification" texte="TRIX vous préviendra ici : décisions à prendre, résumé du matin, mails importants." />
    </section>
    <TransitionGroup v-else tag="div" name="liste" class="liste">
      <button
        v-for="(n, i) in notifications"
        :key="n.id"
        type="button"
        class="notif apparait"
        :class="{ nonlue: !n.read_at }"
        :style="{ '--i': Math.min(i, 12) }"
        @click="lire(n)"
      >
        <span class="point" aria-hidden="true"></span>
        <div class="contenu">
          <div class="ligne">
            <strong>{{ n.title }}</strong>
            <span class="pastille-etat" :class="NIVEAUX[n.level].classe">{{ NIVEAUX[n.level].libelle }}</span>
          </div>
          <p v-if="n.body" class="corps">{{ n.body }}</p>
          <p class="quand">{{ ilYa(n.created_at) }}</p>
        </div>
      </button>
    </TransitionGroup>
  </div>
</template>

<style scoped>
.cadre {
  max-width: 860px;
}
.compte {
  margin: 0;
  color: var(--texte-doux);
  font-weight: 600;
}
.liste {
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.notif {
  display: flex;
  gap: 14px;
  width: 100%;
  padding: 16px 18px;
  border: 1px solid var(--bordure);
  border-radius: 14px;
  background: var(--blanc);
  text-align: left;
  cursor: pointer;
  transition:
    transform var(--moyen) var(--sortie),
    box-shadow var(--moyen),
    border-color var(--moyen);
}
.notif:hover {
  transform: translateX(4px);
  border-color: var(--bordure-bleue);
  box-shadow: var(--ombre);
}
.point {
  width: 9px;
  height: 9px;
  margin-top: 6px;
  border-radius: 50%;
  background: transparent;
  flex-shrink: 0;
}
.nonlue {
  background: linear-gradient(90deg, var(--bleu-50), #fff 60%);
  border-color: var(--bordure-bleue);
}
.nonlue .point {
  background: var(--primaire);
  box-shadow: 0 0 0 4px rgb(29 78 216 / 0.12);
}
.contenu {
  flex: 1;
  min-width: 0;
}
.ligne {
  display: flex;
  justify-content: space-between;
  gap: 10px;
}
.corps {
  margin: 6px 0 0;
  white-space: pre-line;
  color: var(--texte-doux);
  font-size: 14px;
}
.quand {
  margin: 6px 0 0;
  font-size: 12px;
  color: var(--texte-discret);
}
</style>
