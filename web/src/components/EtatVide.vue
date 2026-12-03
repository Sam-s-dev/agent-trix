<script setup lang="ts">
// Écran vide honnête : aucune donnée inventée, une invitation claire à commencer.
import { HugeiconsIcon } from "@hugeicons/vue";

defineProps<{ icone: object; titre: string; texte?: string }>();
</script>

<template>
  <div class="vide apparait">
    <span class="halo"><HugeiconsIcon :icon="icone" :size="28" /></span>
    <p class="titre">{{ titre }}</p>
    <p v-if="texte" class="texte">{{ texte }}</p>
    <div v-if="$slots.default" class="actions"><slot /></div>
  </div>
</template>

<style scoped>
.vide {
  display: flex;
  flex-direction: column;
  align-items: center;
  padding: 56px 20px;
  text-align: center;
}
.halo {
  display: grid;
  place-items: center;
  width: 64px;
  height: 64px;
  margin-bottom: 16px;
  border-radius: 20px;
  background: var(--degrade-doux);
  border: 1px solid var(--bordure-bleue);
  color: var(--primaire);
  animation: flotter 4s ease-in-out infinite;
}
@keyframes flotter {
  50% {
    transform: translateY(-5px);
  }
}
.titre {
  margin: 0;
  font-weight: 700;
  font-size: 16px;
}
.texte {
  max-width: 44ch;
  margin: 6px 0 0;
  color: var(--texte-discret);
  font-size: 14px;
}
.actions {
  margin-top: 18px;
}
</style>
