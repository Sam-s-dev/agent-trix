<script setup lang="ts">
// Indicateur clé : valeur animée, évolution par rapport à la période précédente, mini-courbe.
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed } from "vue";

import CompteurAnime from "@/components/CompteurAnime.vue";
import { courbe } from "@/lib/graphiques";

const props = defineProps<{
  titre: string;
  valeur: number | null;
  format: (n: number) => string;
  icone: object;
  precedent?: number | null;
  detail?: string;
  serie?: number[];
}>();

const evolution = computed(() => {
  if (props.precedent == null || props.valeur == null) return null;
  if (props.precedent === 0) return props.valeur > 0 ? 100 : null; // 0 contre 0 : rien à montrer
  return Math.round(((props.valeur - props.precedent) / props.precedent) * 100);
});
const trace = computed(() => {
  const s = props.serie ?? [];
  if (s.length < 2 || Math.max(...s) === 0) return "";
  const max = Math.max(...s);
  return courbe(s.map((v, i) => [(i / (s.length - 1)) * 100, 30 - (v / max) * 26]));
});
</script>

<template>
  <article v-reflet class="tuile carte carte-vivante">
    <header>
      <span class="icone"><HugeiconsIcon :icon="icone" :size="18" /></span>
      <span class="titre">{{ titre }}</span>
    </header>
    <p class="valeur">
      <template v-if="valeur === null">—</template>
      <CompteurAnime v-else :valeur="valeur" :format="format" />
    </p>
    <div class="bas">
      <span v-if="evolution !== null" class="evolution" :class="evolution >= 0 ? 'hausse' : 'baisse'">
        {{ evolution >= 0 ? "▲" : "▼" }} {{ Math.abs(evolution) }} %
      </span>
      <span class="detail">{{ detail }}</span>
    </div>
    <svg v-if="trace" class="mini" viewBox="0 0 100 32" preserveAspectRatio="none" aria-hidden="true">
      <path :d="trace" pathLength="1" />
    </svg>
  </article>
</template>

<style scoped>
.tuile {
  position: relative;
  padding: 18px 18px 16px;
  overflow: hidden;
  min-height: 136px;
}
header {
  display: flex;
  align-items: center;
  gap: 8px;
}
.icone {
  display: grid;
  place-items: center;
  width: 30px;
  height: 30px;
  border-radius: 9px;
  background: var(--degrade-doux);
  border: 1px solid var(--bordure-bleue);
  color: var(--primaire);
}
.titre {
  font-size: 13px;
  line-height: 1.25;
  font-weight: 600;
  color: var(--texte-doux);
}
.valeur {
  position: relative;
  margin: 12px 0 6px;
  font-size: 24px;
  font-weight: 800;
  letter-spacing: -0.02em;
  font-variant-numeric: tabular-nums;
}
.bas {
  position: relative;
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 12px;
}
.evolution {
  padding: 2px 8px;
  border-radius: 999px;
  font-weight: 700;
}
.hausse {
  background: var(--succes-fond);
  color: var(--succes);
}
.baisse {
  background: var(--danger-fond);
  color: var(--danger);
}
.detail {
  color: var(--texte-discret);
}
.mini {
  display: block;
  width: 100%;
  height: 26px;
  margin-top: 10px;
  overflow: visible;
}
.evolution {
  white-space: nowrap;
}
.mini path {
  fill: none;
  stroke: var(--bleu-400);
  stroke-width: 2;
  vector-effect: non-scaling-stroke;
  stroke-dasharray: 1;
  stroke-dashoffset: 1;
  animation: tracer-mini 1.2s var(--sortie) 0.3s forwards;
}
@keyframes tracer-mini {
  to {
    stroke-dashoffset: 0;
  }
}
</style>
