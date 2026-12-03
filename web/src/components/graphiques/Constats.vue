<script setup lang="ts">
import { Alert02Icon, ChartIncreaseIcon, InformationCircleIcon, SparklesIcon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";

import LogoTrix from "@/components/LogoTrix.vue";
import type { Constat } from "@/lib/analyses";
import { demanderATrix } from "@/lib/assistant";

defineProps<{ constats: Constat[]; demande: string }>();
const ICONES = { positif: ChartIncreaseIcon, alerte: Alert02Icon, info: InformationCircleIcon };
</script>

<template>
  <section class="carte constats">
    <div class="aurore"></div>
    <header>
      <LogoTrix :taille="34" vivant />
      <div class="titres">
        <h3>Ce que TRIX remarque</h3>
        <p>Constats calculés à partir de vos chiffres.</p>
      </div>
      <button type="button" class="btn btn-primaire btn-petit" @click="demanderATrix(demande)">
        <HugeiconsIcon :icon="SparklesIcon" :size="16" /> Analyse de TRIX
      </button>
    </header>
    <p v-if="!constats.length" class="vide">Pas encore assez de données : les constats apparaîtront avec vos premières opportunités.</p>
    <ul v-else>
      <li v-for="(c, i) in constats" :key="c.titre" class="apparait" :class="c.genre" :style="{ '--i': i + 1 }">
        <span class="pictogramme"><HugeiconsIcon :icon="ICONES[c.genre]" :size="16" /></span>
        <div>
          <p class="titre">{{ c.titre }}</p>
          <p class="texte">{{ c.texte }}</p>
        </div>
      </li>
    </ul>
  </section>
</template>

<style scoped>
.constats {
  position: relative;
  padding: 18px 20px;
  overflow: hidden;
  background: linear-gradient(135deg, #fff, var(--bleu-50));
  border-color: var(--bordure-bleue);
}
.constats > *:not(.aurore) {
  position: relative;
}
header {
  display: flex;
  align-items: center;
  gap: 12px;
  margin-bottom: 12px;
}
.titres {
  flex: 1;
}
h3 {
  margin: 0;
  font-size: 16px;
}
.titres p {
  margin: 0;
  font-size: 12px;
  color: var(--texte-discret);
}
ul {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(240px, 1fr));
  gap: 10px;
  margin: 0;
  padding: 0;
  list-style: none;
}
li {
  display: flex;
  gap: 10px;
  padding: 12px;
  border-radius: 12px;
  background: rgb(255 255 255 / 0.85);
  border: 1px solid var(--bordure);
}
.pictogramme {
  display: grid;
  place-items: center;
  width: 28px;
  height: 28px;
  border-radius: 8px;
  flex-shrink: 0;
  background: var(--bleu-50);
  color: var(--primaire);
}
.positif .pictogramme {
  background: var(--succes-fond);
  color: var(--succes);
}
.alerte .pictogramme {
  background: var(--alerte-fond);
  color: var(--alerte);
}
.titre {
  margin: 0;
  font-size: 13px;
  font-weight: 700;
}
.texte {
  margin: 2px 0 0;
  font-size: 13px;
  color: var(--texte-doux);
}
.vide {
  margin: 0;
  color: var(--texte-discret);
  font-size: 14px;
}
</style>
