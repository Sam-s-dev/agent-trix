<script setup lang="ts">
// Page d'un sous-espace. Son contenu arrive étape par étape (CRM en W3, TRIX et approbations en
// W4, administration en W5). Un sous-espace absent du menu du rôle n'est jamais affiché.
import { Clock01Icon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed } from "vue";
import { useRoute } from "vue-router";

import { iconeEspace } from "@/lib/icones";
import { session } from "@/lib/session";

const route = useRoute();
const espace = computed(() => session.navigation.find((e) => e.id === route.params.espace));
const sous = computed(() => espace.value?.sous_espaces.find((s) => s.id === route.params.sous));

const ACCES: Record<string, string> = {
  lecture: "Consultation",
  limite: "Accès limité",
  total: "Accès complet",
};
</script>

<template>
  <section v-if="espace && sous" class="carte">
    <span class="icone"><HugeiconsIcon :icon="iconeEspace(espace.icone)" :size="26" /></span>
    <p class="espace">{{ espace.nom }}</p>
    <h2>{{ sous.nom }}</h2>
    <p class="acces">{{ ACCES[sous.acces] }}</p>
    <p class="bientot">
      <HugeiconsIcon :icon="Clock01Icon" :size="16" /> Cet écran arrive dans une prochaine étape.
    </p>
  </section>
  <section v-else class="carte">
    <h2>Espace introuvable</h2>
    <p class="bientot">Cet espace n'existe pas ou n'est pas accessible avec votre rôle.</p>
  </section>
</template>

<style scoped>
.carte {
  max-width: 640px;
  padding: 36px;
  border: 1px solid var(--bordure);
  border-radius: 16px;
  background: var(--blanc);
}
.icone {
  display: grid;
  place-items: center;
  width: 52px;
  height: 52px;
  margin-bottom: 16px;
  border-radius: 14px;
  background: rgb(29 78 216 / 0.08);
  color: var(--primaire);
}
.espace {
  margin: 0;
  font-size: 13px;
  color: var(--texte-discret);
}
h2 {
  margin: 2px 0 8px;
  font-size: 24px;
}
.acces {
  display: inline-block;
  margin: 0 0 20px;
  padding: 3px 10px;
  border-radius: 999px;
  background: var(--surface);
  border: 1px solid var(--bordure);
  font-size: 12px;
  font-weight: 600;
  color: var(--texte-doux);
}
.bientot {
  display: flex;
  align-items: center;
  gap: 8px;
  margin: 0;
  color: var(--texte-discret);
}
</style>
