<script setup lang="ts">
// Ce que TRIX a fait ou prépare pour moi (et pour ceux dont je peux approuver les demandes).
import { Cancel01Icon, Robot01Icon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { onBeforeUnmount, onMounted, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import { type ActionTrix, NIVEAUX, nomOutil, STATUTS } from "@/lib/actions";
import { api } from "@/lib/api";
import { dateEtHeure, ilYa } from "@/lib/format";
import { essayer, json } from "@/lib/requete";
import { session } from "@/lib/session";

const actions = ref<ActionTrix[]>([]);
const chargement = ref(true);
let minuterie: number | undefined;

async function charger() {
  actions.value = (await essayer(() => api<ActionTrix[]>("/trix/actions?limite=100"))) ?? [];
  chargement.value = false;
}
onMounted(() => {
  charger();
  minuterie = window.setInterval(charger, 15_000); // « en direct »
});
onBeforeUnmount(() => window.clearInterval(minuterie));

async function annuler(a: ActionTrix) {
  if (await essayer(() => api(`/trix/actions/${a.id}/annuler`, json({})), "Envoi annulé : rien ne partira.")) {
    await charger();
  }
}
</script>

<template>
  <div class="cadre">
    <div v-if="chargement" class="fil">
      <div v-for="i in 4" :key="i" class="squelette" style="height: 70px"></div>
    </div>
    <section v-else-if="!actions.length" class="carte">
      <EtatVide :icone="Robot01Icon" titre="TRIX n'a encore rien fait" texte="Ses lectures, brouillons et envois apparaîtront ici, en direct." />
    </section>
    <TransitionGroup v-else tag="ol" name="liste" class="fil">
      <li v-for="(a, i) in actions" :key="a.id" class="etape apparait" :style="{ '--i': Math.min(i, 12) }">
        <span class="noeud" :class="STATUTS[a.status]?.classe"></span>
        <div class="carte bloc">
          <div class="ligne">
            <div>
              <p class="outil">{{ nomOutil(a.tool) }}</p>
              <p class="resume">{{ a.summary }}</p>
            </div>
            <span class="pastille-etat" :class="STATUTS[a.status]?.classe">{{ STATUTS[a.status]?.libelle ?? a.status }}</span>
          </div>
          <p class="meta">
            Niveau {{ NIVEAUX[a.level] }} · {{ ilYa(a.created_at) }}
            <template v-if="a.status === 'programmee' && a.execute_after"> · part le {{ dateEtHeure(a.execute_after) }}</template>
            <template v-if="a.error"> · {{ a.error }}</template>
          </p>
          <button
            v-if="a.status === 'programmee' && a.requested_by === session.profil?.id"
            type="button"
            class="btn btn-danger btn-petit"
            @click="annuler(a)"
          >
            <HugeiconsIcon :icon="Cancel01Icon" :size="16" /> Annuler l'envoi
          </button>
        </div>
      </li>
    </TransitionGroup>
  </div>
</template>

<style scoped>
.cadre {
  max-width: 860px;
}
.fil {
  position: relative;
  display: flex;
  flex-direction: column;
  gap: 12px;
  margin: 0;
  padding: 0 0 0 26px;
  list-style: none;
}
.fil::before {
  content: "";
  position: absolute;
  left: 7px;
  top: 8px;
  bottom: 8px;
  width: 2px;
  background: linear-gradient(var(--bleu-200), transparent);
}
.etape {
  position: relative;
}
.noeud {
  position: absolute;
  left: -25px;
  top: 18px;
  width: 14px;
  height: 14px;
  border-radius: 50%;
  background: var(--bleu-500);
  border: 3px solid var(--blanc);
  box-shadow: 0 0 0 1px var(--bleu-200);
}
.noeud.succes {
  background: var(--succes);
}
.noeud.alerte {
  background: var(--alerte);
}
.noeud.danger {
  background: var(--danger);
}
.noeud.neutre {
  background: #cbd5e1;
}
.bloc {
  padding: 14px 16px;
}
.ligne {
  display: flex;
  justify-content: space-between;
  gap: 12px;
}
.outil {
  margin: 0;
  font-size: 12px;
  font-weight: 600;
  color: var(--primaire);
}
.resume {
  margin: 2px 0 0;
  font-weight: 600;
}
.meta {
  margin: 8px 0 0;
  font-size: 12px;
  color: var(--texte-discret);
}
.bloc .btn {
  margin-top: 10px;
}
</style>
