<script setup lang="ts">
import { SecurityCheckIcon, Shield01Icon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { onMounted, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import { api, ErreurApi } from "@/lib/api";
import { dateEtHeure } from "@/lib/format";

interface Ligne {
  id: number;
  occurred_at: string;
  actor_type: string;
  action: string;
  table_name: string | null;
  record_id: string | null;
}
const ACTEURS: Record<string, string> = { membre: "Membre", trix: "TRIX", systeme: "Système" };

const lignes = ref<Ligne[]>([]);
const chargement = ref(true);
const interdit = ref(false);
const verification = ref<{ valide: boolean; lignes: number; premiere_rupture: number | null } | null>(null);
const verifie = ref(false);

onMounted(async () => {
  try {
    lignes.value = await api<Ligne[]>("/journal?limite=100");
  } catch (e) {
    interdit.value = e instanceof ErreurApi && e.statut === 403;
  }
  chargement.value = false;
});

async function verifier() {
  verifie.value = true;
  verification.value = null;
  try {
    verification.value = await api("/journal/verifier");
  } finally {
    verifie.value = false;
  }
}
</script>

<template>
  <div>
    <section class="carte bandeau apparait">
      <div class="aurore"></div>
      <span class="bouclier" :class="{ pulse: verifie }"><HugeiconsIcon :icon="Shield01Icon" :size="24" /></span>
      <div class="texte">
        <h3>Journal infalsifiable</h3>
        <p>Chaque action est enregistrée et chaînée : la moindre modification serait détectée.</p>
      </div>
      <button type="button" class="btn btn-primaire" :disabled="verifie || interdit" @click="verifier">
        <HugeiconsIcon :icon="SecurityCheckIcon" :size="18" /> {{ verifie ? "Vérification…" : "Vérifier l'intégrité" }}
      </button>
    </section>
    <Transition name="zoom">
      <p v-if="verification" class="resultat" :class="verification.valide ? 'ok' : 'ko'">
        {{ verification.valide ? `Intègre : ${verification.lignes} entrées vérifiées, aucune modification.` : `Rupture détectée à l'entrée n° ${verification.premiere_rupture}.` }}
      </p>
    </Transition>

    <section class="carte">
      <div v-if="chargement" style="padding: 12px">
        <div v-for="i in 6" :key="i" class="squelette" style="height: 36px; margin: 8px 0"></div>
      </div>
      <EtatVide v-else-if="interdit" :icone="Shield01Icon" titre="Accès réservé" texte="Le journal d'audit est consultable par les rôles qui en ont le droit." />
      <div v-else class="defilement">
        <table class="tableau-donnees">
          <thead>
            <tr><th>Date</th><th>Auteur</th><th>Action</th><th>Élément</th></tr>
          </thead>
          <tbody>
            <tr v-for="(l, i) in lignes" :key="l.id" class="apparait" :style="{ '--i': Math.min(i, 15) }">
              <td class="cellule-secondaire">{{ dateEtHeure(l.occurred_at) }}</td>
              <td><span class="pastille-etat" :class="l.actor_type === 'trix' ? '' : 'neutre'">{{ ACTEURS[l.actor_type] ?? l.actor_type }}</span></td>
              <td class="cellule-principale">{{ l.action }}</td>
              <td class="cellule-secondaire">{{ l.table_name ?? "—" }}</td>
            </tr>
          </tbody>
        </table>
      </div>
    </section>
  </div>
</template>

<style scoped>
.bandeau {
  position: relative;
  display: flex;
  align-items: center;
  gap: 16px;
  padding: 20px 22px;
  margin-bottom: 14px;
  overflow: hidden;
}
.bandeau > *:not(.aurore) {
  position: relative;
}
.bouclier {
  display: grid;
  place-items: center;
  width: 48px;
  height: 48px;
  border-radius: 14px;
  background: var(--degrade);
  color: #fff;
}
.texte {
  flex: 1;
}
h3 {
  margin: 0;
}
.texte p {
  margin: 2px 0 0;
  color: var(--texte-doux);
  font-size: 14px;
}
.resultat {
  margin: 0 0 14px;
  padding: 12px 16px;
  border-radius: 12px;
  font-weight: 600;
}
.resultat.ok {
  background: var(--succes-fond);
  color: var(--succes);
}
.resultat.ko {
  background: var(--danger-fond);
  color: var(--danger);
}
.defilement {
  overflow-x: auto;
}
</style>
