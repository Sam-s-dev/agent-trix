<script setup lang="ts">
// Chiffre qui « défile » jusqu'à sa valeur (respecte la réduction des animations).
import { onMounted, ref, watch } from "vue";

const props = defineProps<{ valeur: number; format?: (n: number) => string }>();
const affiche = ref(0);
const reduit = window.matchMedia("(prefers-reduced-motion: reduce)").matches;

function animer(depart: number, arrivee: number) {
  if (reduit || depart === arrivee) return void (affiche.value = arrivee);
  const debut = performance.now();
  const duree = 1000;
  const etape = (t: number) => {
    const p = Math.min(1, (t - debut) / duree);
    const lisse = 1 - Math.pow(1 - p, 4);
    affiche.value = Math.round(depart + (arrivee - depart) * lisse);
    if (p < 1) requestAnimationFrame(etape);
  };
  requestAnimationFrame(etape);
}

onMounted(() => animer(0, props.valeur));
watch(
  () => props.valeur,
  (n, a) => animer(a ?? 0, n),
);
</script>

<template>
  <span>{{ format ? format(affiche) : affiche.toLocaleString("fr-FR") }}</span>
</template>
