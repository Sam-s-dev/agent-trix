<script setup lang="ts">
// Anneau (répartition) : couleurs catégorielles validées, TOUJOURS avec libellés et valeurs
// (jamais la couleur seule). Survol : la part se détache.
import { computed, ref } from "vue";

import { SERIES } from "@/lib/graphiques";

const props = defineProps<{
  parts: { nom: string; valeur: number }[];
  format: (n: number) => string;
  titreCentre: string;
}>();

const survol = ref<number | null>(null);
const R = 70;
const EP = 20;
const CIRC = 2 * Math.PI * R;

// Au-delà de 7 parts, le reste est regroupé dans « Autres » (jamais de couleur inventée).
const regroupees = computed(() => {
  const tri = [...props.parts].sort((a, b) => b.valeur - a.valeur);
  if (tri.length <= 7) return tri;
  return [...tri.slice(0, 6), { nom: "Autres", valeur: tri.slice(6).reduce((s, p) => s + p.valeur, 0) }];
});
const total = computed(() => regroupees.value.reduce((s, p) => s + p.valeur, 0));
const arcs = computed(() => {
  let cumul = 0;
  return regroupees.value.map((p, i) => {
    const part = total.value ? p.valeur / total.value : 0;
    const arc = { ...p, couleur: SERIES[i]!, longueur: Math.max(0, part * CIRC - 2), decalage: -cumul * CIRC, pct: Math.round(part * 100) };
    cumul += part;
    return arc;
  });
});
</script>

<template>
  <div class="anneau">
    <svg viewBox="0 0 200 200" role="img" :aria-label="`Répartition : ${titreCentre}`">
      <circle cx="100" cy="100" :r="R" fill="none" stroke="#eef2f7" :stroke-width="EP" />
      <circle
        v-for="(a, i) in arcs"
        :key="a.nom"
        cx="100"
        cy="100"
        :r="R"
        fill="none"
        :stroke="a.couleur"
        :stroke-width="survol === i ? EP + 6 : EP"
        :stroke-dasharray="`${a.longueur} ${CIRC}`"
        :stroke-dashoffset="a.decalage"
        transform="rotate(-90 100 100)"
        class="arc"
        :style="{ animationDelay: `${i * 90}ms`, opacity: survol === null || survol === i ? 1 : 0.35 }"
        @pointerenter="survol = i"
        @pointerleave="survol = null"
      />
      <text x="100" y="94" text-anchor="middle" class="centre-valeur">
        {{ survol !== null ? `${arcs[survol]!.pct} %` : format(total) }}
      </text>
      <text x="100" y="114" text-anchor="middle" class="centre-libelle">
        {{ survol !== null ? arcs[survol]!.nom : titreCentre }}
      </text>
    </svg>
    <ul class="legende">
      <li v-for="(a, i) in arcs" :key="a.nom" :class="{ actif: survol === i }" @pointerenter="survol = i" @pointerleave="survol = null">
        <i :style="{ background: a.couleur }"></i>
        <span class="nom">{{ a.nom }}</span>
        <span class="valeur">{{ format(a.valeur) }}</span>
        <span class="pct">{{ a.pct }} %</span>
      </li>
    </ul>
  </div>
</template>

<style scoped>
.anneau {
  display: grid;
  grid-template-columns: 180px minmax(0, 1fr);
  align-items: center;
  gap: 18px;
}
svg {
  width: 180px;
  height: 180px;
}
.arc {
  transition:
    stroke-width var(--moyen) var(--rebond),
    opacity var(--moyen);
  animation: dessiner-arc 1s var(--sortie) backwards;
  cursor: pointer;
}
@keyframes dessiner-arc {
  from {
    stroke-dasharray: 0 999;
  }
}
.centre-valeur {
  font-size: 17px;
  font-weight: 700;
  fill: var(--texte);
}
.centre-libelle {
  font-size: 10px;
  fill: var(--texte-discret);
}
.legende {
  margin: 0;
  padding: 0;
  list-style: none;
  display: flex;
  flex-direction: column;
  gap: 4px;
}
.legende li {
  display: grid;
  grid-template-columns: 10px minmax(0, 1fr) auto 40px;
  align-items: center;
  gap: 8px;
  padding: 5px 8px;
  border-radius: 8px;
  font-size: 13px;
  transition: background var(--rapide);
}
.legende li.actif {
  background: var(--bleu-50);
}
.legende i {
  width: 10px;
  height: 10px;
  border-radius: 3px;
}
.nom {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.valeur {
  font-weight: 600;
  font-variant-numeric: tabular-nums;
}
.pct {
  text-align: right;
  color: var(--texte-discret);
  font-variant-numeric: tabular-nums;
}
@media (max-width: 560px) {
  .anneau {
    grid-template-columns: 1fr;
    justify-items: center;
  }
}
</style>
