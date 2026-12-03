<script setup lang="ts">
// Entonnoir du pipeline : une ligne par étape, largeur proportionnelle au montant ;
// taux de passage d'une étape à l'autre (en nombre d'opportunités).
import { computed } from "vue";

const props = defineProps<{
  etapes: { etape: string; nom: string; nombre: number; montant: number; gagne: boolean; perdu: boolean }[];
  format: (n: number) => string;
}>();

const actives = computed(() => props.etapes.filter((e) => !e.perdu));
const max = computed(() => Math.max(1, ...actives.value.map((e) => e.montant)));
function passage(i: number): number | null {
  const avant = actives.value.slice(i).reduce((s, e) => s + e.nombre, 0);
  const apres = actives.value.slice(i + 1).reduce((s, e) => s + e.nombre, 0);
  return avant ? Math.round((apres / avant) * 100) : null;
}
</script>

<template>
  <ol class="entonnoir" aria-label="Entonnoir du pipeline par étape">
    <li v-for="(e, i) in actives" :key="e.etape" :title="`${e.nom} : ${e.nombre} opportunité(s) · ${format(e.montant)}`">
      <span class="nom">{{ e.nom }}</span>
      <span class="piste">
        <span
          class="bande"
          :class="{ gagne: e.gagne }"
          :style="{ width: `${Math.max(4, (e.montant / max) * 100)}%`, animationDelay: `${150 + i * 90}ms`, opacity: 1 - i * 0.09 }"
        ></span>
      </span>
      <span class="valeurs">
        <strong>{{ format(e.montant) }}</strong>
        <small>{{ e.nombre }} opp.</small>
      </span>
      <span v-if="i < actives.length - 1 && passage(i) !== null" class="passage">↓ {{ passage(i) }} % passent l'étape</span>
    </li>
  </ol>
</template>

<style scoped>
.entonnoir {
  margin: 0;
  padding: 0;
  list-style: none;
}
li {
  display: grid;
  grid-template-columns: 96px minmax(0, 1fr) 104px;
  align-items: center;
  gap: 12px;
  padding: 6px 0;
}
.nom {
  font-size: 13px;
  color: var(--texte-doux);
}
.piste {
  display: flex;
  justify-content: center;
  height: 28px;
}
.bande {
  height: 100%;
  border-radius: 8px;
  background: linear-gradient(90deg, var(--bleu-700), var(--bleu-500));
  animation: deplier-bande 0.9s var(--sortie) backwards;
  transition: filter var(--rapide);
}
.bande.gagne {
  background: linear-gradient(90deg, #15803d, #22c55e);
}
li:hover .bande {
  filter: brightness(1.12);
}
@keyframes deplier-bande {
  from {
    transform: scaleX(0);
  }
}
.valeurs {
  display: flex;
  flex-direction: column;
  align-items: flex-end;
  line-height: 1.2;
  font-variant-numeric: tabular-nums;
}
.valeurs strong {
  font-size: 13px;
}
.valeurs small {
  font-size: 11px;
  color: var(--texte-discret);
}
.passage {
  grid-column: 2;
  justify-self: center;
  margin: -2px 0 -4px;
  font-size: 11px;
  color: var(--texte-discret);
}
</style>
