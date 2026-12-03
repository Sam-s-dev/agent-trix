<script setup lang="ts">
// Jauge demi-cercle (un pourcentage). Sans donnée : jauge vide et mention claire.
import { computed } from "vue";

const props = defineProps<{ valeur: number | null; libelle: string }>();
const R = 80;
const LONG = Math.PI * R;
const portion = computed(() => Math.min(100, Math.max(0, props.valeur ?? 0)) / 100);
</script>

<template>
  <div class="jauge">
    <svg viewBox="0 0 200 116" role="img" :aria-label="`${libelle} : ${valeur ?? 'aucune donnée'} %`">
      <defs>
        <linearGradient id="degrade-jauge" x1="0" x2="1">
          <stop offset="0%" stop-color="#1d4ed8" />
          <stop offset="100%" stop-color="#38bdf8" />
        </linearGradient>
      </defs>
      <path d="M20,100 A80,80 0 0 1 180,100" fill="none" stroke="#eef2f7" stroke-width="16" stroke-linecap="round" />
      <path
        d="M20,100 A80,80 0 0 1 180,100"
        fill="none"
        stroke="url(#degrade-jauge)"
        stroke-width="16"
        stroke-linecap="round"
        class="remplissage"
        :stroke-dasharray="`${portion * LONG} ${LONG}`"
      />
      <text x="100" y="92" text-anchor="middle" class="valeur">{{ valeur === null ? "—" : `${valeur} %` }}</text>
    </svg>
    <p>{{ valeur === null ? "Pas encore d'affaire conclue" : libelle }}</p>
  </div>
</template>

<style scoped>
.jauge {
  text-align: center;
}
svg {
  width: 100%;
  max-width: 200px;
}
.remplissage {
  animation: remplir-jauge 1.3s var(--sortie) backwards;
}
@keyframes remplir-jauge {
  from {
    stroke-dasharray: 0 999;
  }
}
.valeur {
  font-size: 26px;
  font-weight: 800;
  fill: var(--texte);
}
p {
  margin: -4px 0 0;
  font-size: 12px;
  color: var(--texte-discret);
}
</style>
