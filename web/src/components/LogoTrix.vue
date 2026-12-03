<script setup lang="ts">
// L'emblème de TRIX, sur une pastille blanche. « vivant » : il tourne doucement (TRIX au travail).
import logo from "@/assets/trix-logo.png";

withDefaults(defineProps<{ taille?: number; vivant?: boolean; rond?: boolean }>(), {
  taille: 40,
  vivant: false,
  rond: false,
});
</script>

<template>
  <span class="logo-trix" :class="{ vivant, rond }" :style="{ width: `${taille}px`, height: `${taille}px` }">
    <img :src="logo" alt="TRIX" draggable="false" />
  </span>
</template>

<style scoped>
.logo-trix {
  display: inline-grid;
  place-items: center;
  flex-shrink: 0;
  border-radius: 28%;
  background: #fff;
  box-shadow:
    0 0 0 1px var(--bordure-bleue),
    0 6px 16px rgb(29 78 216 / 0.16);
  overflow: hidden;
}
.logo-trix.rond {
  border-radius: 50%;
}
img {
  width: 82%;
  height: 82%;
  object-fit: contain;
  transition: transform 0.8s var(--rebond);
}
.logo-trix:hover img {
  transform: rotate(120deg); /* l'emblème a trois branches */
}
.vivant img {
  animation: tourner-logo 14s linear infinite;
}
@keyframes tourner-logo {
  to {
    transform: rotate(360deg);
  }
}
</style>
