<script setup lang="ts">
// Courbe en aire : une série dans le temps, curseur et info-bulle au survol.
import { computed, ref } from "vue";

import { courbe, graduations, useLargeur } from "@/lib/graphiques";

const props = withDefaults(
  defineProps<{
    points: { etiquette: string; detail: string; valeur: number }[];
    format: (n: number) => string;
    hauteur?: number;
    couleur?: string;
    libelle: string;
  }>(),
  { hauteur: 240, couleur: "#1d4ed8" },
);

const boite = ref<HTMLElement | null>(null);
const largeur = useLargeur(boite);
const survol = ref<number | null>(null);
const id = `aire-${Math.random().toString(36).slice(2, 8)}`;
const MARGE = { haut: 16, droite: 12, bas: 28, gauche: 64 };

const max = computed(() => Math.max(1, ...props.points.map((p) => p.valeur)));
const graduation = computed(() => graduations(max.value));
const plafond = computed(() => graduation.value.at(-1) || 1);
const lx = computed(() => largeur.value - MARGE.gauche - MARGE.droite);
const ly = computed(() => props.hauteur - MARGE.haut - MARGE.bas);
const x = (i: number) => MARGE.gauche + (props.points.length < 2 ? lx.value / 2 : (i / (props.points.length - 1)) * lx.value);
const y = (v: number) => MARGE.haut + ly.value - (v / plafond.value) * ly.value;
const coords = computed(() => props.points.map((p, i) => [x(i), y(p.valeur)] as [number, number]));
const ligne = computed(() => courbe(coords.value));
const aire = computed(() =>
  coords.value.length
    ? `${ligne.value} L${coords.value.at(-1)![0]},${MARGE.haut + ly.value} L${coords.value[0]![0]},${MARGE.haut + ly.value} Z`
    : "",
);
const pasEtiquettes = computed(() => Math.max(1, Math.ceil(props.points.length / Math.max(2, lx.value / 70))));

function bouger(e: PointerEvent) {
  const r = (e.currentTarget as SVGElement).getBoundingClientRect();
  const px = e.clientX - r.left;
  if (props.points.length < 2) return void (survol.value = 0);
  const i = Math.round(((px - MARGE.gauche) / lx.value) * (props.points.length - 1));
  survol.value = Math.min(props.points.length - 1, Math.max(0, i));
}
</script>

<template>
  <div ref="boite" class="graphique">
    <svg :width="largeur" :height="hauteur" role="img" :aria-label="libelle" @pointermove="bouger" @pointerleave="survol = null">
      <defs>
        <linearGradient :id="id" x1="0" y1="0" x2="0" y2="1">
          <stop offset="0%" :stop-color="couleur" stop-opacity="0.28" />
          <stop offset="100%" :stop-color="couleur" stop-opacity="0" />
        </linearGradient>
      </defs>
      <g class="grille">
        <g v-for="g in graduation" :key="g">
          <line :x1="MARGE.gauche" :x2="largeur - MARGE.droite" :y1="y(g)" :y2="y(g)" />
          <text :x="MARGE.gauche - 10" :y="y(g) + 4" text-anchor="end">{{ format(g) }}</text>
        </g>
      </g>
      <path :d="aire" :fill="`url(#${id})`" class="aire" />
      <path :d="ligne" :stroke="couleur" pathLength="1" class="ligne" />
      <g class="axe-x">
        <text
          v-for="(p, i) in points"
          v-show="i % pasEtiquettes === 0 || i === points.length - 1"
          :key="p.etiquette + i"
          :x="x(i)"
          :y="hauteur - 8"
          text-anchor="middle"
        >{{ p.etiquette }}</text>
      </g>
      <g v-if="survol !== null && points[survol]">
        <line class="curseur" :x1="x(survol)" :x2="x(survol)" :y1="MARGE.haut" :y2="MARGE.haut + ly" />
        <circle :cx="x(survol)" :cy="y(points[survol]!.valeur)" r="5" :fill="couleur" class="point" />
      </g>
      <rect :x="MARGE.gauche" :y="MARGE.haut" :width="lx" :height="ly" fill="transparent" />
    </svg>
    <div
      v-if="survol !== null && points[survol]"
      class="bulle"
      :style="{ left: `${Math.min(Math.max(x(survol), 90), largeur - 90)}px`, top: `${y(points[survol]!.valeur) - 12}px` }"
    >
      <span class="detail">{{ points[survol]!.detail }}</span>
      <strong>{{ format(points[survol]!.valeur) }}</strong>
    </div>
  </div>
</template>

<style scoped>
.graphique {
  position: relative;
  width: 100%;
}
svg {
  display: block;
  overflow: visible;
}
.grille line {
  stroke: #eef2f7;
}
.grille text,
.axe-x text {
  fill: var(--texte-discret);
  font-size: 11px;
  font-variant-numeric: tabular-nums;
}
.ligne {
  fill: none;
  stroke-width: 2.5;
  stroke-linecap: round;
  stroke-dasharray: 1;
  stroke-dashoffset: 1;
  animation: tracer 1.4s var(--sortie) 0.15s forwards;
}
.aire {
  opacity: 0;
  animation: monter 1s ease 0.6s forwards;
}
@keyframes tracer {
  to {
    stroke-dashoffset: 0;
  }
}
@keyframes monter {
  to {
    opacity: 1;
  }
}
.curseur {
  stroke: var(--bleu-300);
  stroke-dasharray: 3 3;
}
.point {
  stroke: #fff;
  stroke-width: 2.5;
  filter: drop-shadow(0 2px 6px rgb(29 78 216 / 0.4));
}
.bulle {
  position: absolute;
  transform: translate(-50%, -100%);
  display: flex;
  flex-direction: column;
  gap: 2px;
  padding: 8px 12px;
  border-radius: 10px;
  background: var(--texte);
  color: #fff;
  font-size: 12px;
  white-space: nowrap;
  pointer-events: none;
  box-shadow: 0 10px 24px rgb(15 23 42 / 0.25);
}
.detail {
  opacity: 0.7;
  text-transform: capitalize;
}
</style>
