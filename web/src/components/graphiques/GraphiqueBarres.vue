<script setup lang="ts">
// Barres verticales : une ou plusieurs séries, côte à côte ou empilées ; info-bulle au survol.
import { computed, ref } from "vue";

import { graduations, useLargeur } from "@/lib/graphiques";

const props = withDefaults(
  defineProps<{
    etiquettes: { court: string; long: string }[];
    series: { nom: string; couleur: string; valeurs: number[] }[];
    format: (n: number) => string;
    empile?: boolean;
    hauteur?: number;
    libelle: string;
  }>(),
  { empile: false, hauteur: 240 },
);

const boite = ref<HTMLElement | null>(null);
const largeur = useLargeur(boite);
const survol = ref<number | null>(null);
const MARGE = { haut: 16, droite: 8, bas: 28, gauche: 64 };

const totaux = computed(() =>
  props.etiquettes.map((_, i) =>
    props.empile
      ? props.series.reduce((s, serie) => s + (serie.valeurs[i] ?? 0), 0)
      : Math.max(0, ...props.series.map((s) => s.valeurs[i] ?? 0)),
  ),
);
const graduation = computed(() => graduations(Math.max(1, ...totaux.value)));
const plafond = computed(() => graduation.value.at(-1) || 1);
const lx = computed(() => largeur.value - MARGE.gauche - MARGE.droite);
const ly = computed(() => props.hauteur - MARGE.haut - MARGE.bas);
const pas = computed(() => lx.value / Math.max(1, props.etiquettes.length));
const largeurBarre = computed(() => {
  const groupe = Math.min(pas.value * 0.62, 46);
  return props.empile ? groupe : groupe / props.series.length;
});
const y = (v: number) => MARGE.haut + ly.value - (v / plafond.value) * ly.value;
const h = (v: number) => (v / plafond.value) * ly.value;
const pasEtiquettes = computed(() => Math.max(1, Math.ceil(props.etiquettes.length / Math.max(2, lx.value / 56))));

/** Segments d'une colonne (2 px d'espace entre segments empilés). */
function segments(i: number) {
  const centre = MARGE.gauche + pas.value * i + pas.value / 2;
  let cumul = 0;
  return props.series.map((s, k) => {
    const v = s.valeurs[i] ?? 0;
    const hauteur = Math.max(0, h(v) - (props.empile && cumul > 0 ? 2 : 0));
    const seg = props.empile
      ? { x: centre - largeurBarre.value / 2, y: y(cumul + v), hauteur, couleur: s.couleur, v }
      : {
          x: centre - (largeurBarre.value * props.series.length) / 2 + k * largeurBarre.value + 1,
          y: y(v),
          hauteur: h(v),
          couleur: s.couleur,
          v,
        };
    cumul += v;
    return seg;
  });
}
</script>

<template>
  <div ref="boite" class="graphique">
    <div v-if="series.length > 1" class="legende">
      <span v-for="s in series" :key="s.nom"><i :style="{ background: s.couleur }"></i>{{ s.nom }}</span>
    </div>
    <svg :width="largeur" :height="hauteur" role="img" :aria-label="libelle" @pointerleave="survol = null">
      <g class="grille">
        <g v-for="g in graduation" :key="g">
          <line :x1="MARGE.gauche" :x2="largeur - MARGE.droite" :y1="y(g)" :y2="y(g)" />
          <text :x="MARGE.gauche - 10" :y="y(g) + 4" text-anchor="end">{{ format(g) }}</text>
        </g>
      </g>
      <g v-for="(e, i) in etiquettes" :key="e.long" @pointerenter="survol = i">
        <rect class="zone" :class="{ active: survol === i }" :x="MARGE.gauche + pas * i" :y="MARGE.haut" :width="pas" :height="ly" rx="8" />
        <rect
          v-for="(s, k) in segments(i)"
          :key="k"
          class="barre"
          :x="s.x"
          :y="s.y"
          :width="Math.max(2, (empile ? largeurBarre : largeurBarre - 2))"
          :height="s.hauteur"
          :fill="s.couleur"
          rx="4"
          :style="{ animationDelay: `${120 + i * 50}ms` }"
        />
        <text v-show="i % pasEtiquettes === 0" class="axe" :x="MARGE.gauche + pas * i + pas / 2" :y="hauteur - 8" text-anchor="middle">{{ e.court }}</text>
      </g>
    </svg>
    <div
      v-if="survol !== null"
      class="bulle"
      :style="{ left: `${Math.min(Math.max(MARGE.gauche + pas * survol + pas / 2, 90), largeur - 90)}px`, top: `${y(totaux[survol] ?? 0) - 10}px` }"
    >
      <span class="detail">{{ etiquettes[survol]!.long }}</span>
      <span v-for="s in series" :key="s.nom" class="ligne-bulle">
        <i :style="{ background: s.couleur }"></i>{{ s.nom }} : <strong>{{ format(s.valeurs[survol] ?? 0) }}</strong>
      </span>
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
.legende {
  display: flex;
  flex-wrap: wrap;
  gap: 14px;
  margin-bottom: 10px;
  font-size: 12px;
  color: var(--texte-doux);
}
.legende span,
.ligne-bulle {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}
.legende i,
.ligne-bulle i {
  width: 10px;
  height: 10px;
  border-radius: 3px;
}
.grille line {
  stroke: #eef2f7;
}
.grille text,
.axe {
  fill: var(--texte-discret);
  font-size: 11px;
  font-variant-numeric: tabular-nums;
}
.zone {
  fill: transparent;
  transition: fill var(--rapide);
}
.zone.active {
  fill: var(--bleu-50);
}
.barre {
  transform-box: fill-box;
  transform-origin: bottom;
  animation: pousser 0.8s var(--sortie) backwards;
}
@keyframes pousser {
  from {
    transform: scaleY(0);
  }
}
.bulle {
  position: absolute;
  transform: translate(-50%, -100%);
  display: flex;
  flex-direction: column;
  gap: 3px;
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
