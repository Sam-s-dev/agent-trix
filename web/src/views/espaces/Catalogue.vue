<script setup lang="ts">
import { Add01Icon, Archive02Icon, PackageIcon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { onMounted, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import { api } from "@/lib/api";
import type { Produit } from "@/lib/crm";
import { essayer, json } from "@/lib/requete";

const props = defineProps<{ peutGerer: boolean }>();
const produits = ref<Produit[]>([]);
const chargement = ref(true);
const nom = ref("");

async function charger() {
  produits.value = (await essayer(() => api<Produit[]>("/crm/produits"))) ?? [];
  chargement.value = false;
}
onMounted(charger);

async function ajouter() {
  const p = await essayer(() => api<Produit>("/crm/produits", json({ name: nom.value, position: (produits.value.at(-1)?.position ?? 0) + 1 })), "Produit ajouté.");
  if (p) {
    produits.value.push(p);
    nom.value = "";
  }
}

async function archiver(p: Produit) {
  if (await essayer(() => api(`/crm/produits/${p.id}/archiver`, json({})), "Produit archivé.")) {
    produits.value = produits.value.filter((x) => x.id !== p.id);
  }
}
void props;
</script>

<template>
  <div class="cadre">
    <form v-if="peutGerer" class="ajout apparait" @submit.prevent="ajouter">
      <input v-model="nom" class="entree" maxlength="80" placeholder="Nom du nouveau produit" />
      <button type="submit" class="btn btn-primaire" :disabled="!nom.trim()"><HugeiconsIcon :icon="Add01Icon" :size="18" /> Ajouter</button>
    </form>
    <div v-if="chargement" class="grille">
      <div v-for="i in 5" :key="i" class="squelette" style="height: 88px; border-radius: 16px"></div>
    </div>
    <section v-else-if="!produits.length" class="carte">
      <EtatVide :icone="PackageIcon" titre="Aucun produit" texte="Ajoutez les produits que vous vendez : ils serviront aux opportunités." />
    </section>
    <TransitionGroup v-else tag="div" name="liste" class="grille">
      <article v-for="(p, i) in produits" :key="p.id" v-reflet class="carte carte-vivante produit apparait" :style="{ '--i': i }">
        <span class="icone"><HugeiconsIcon :icon="PackageIcon" :size="22" /></span>
        <div class="nom">
          <h3>{{ p.name }}</h3>
          <p>Ordre d'affichage : {{ p.position }}</p>
        </div>
        <button v-if="peutGerer" type="button" class="btn btn-fantome btn-icone" title="Archiver" aria-label="Archiver" @click="archiver(p)">
          <HugeiconsIcon :icon="Archive02Icon" :size="18" />
        </button>
      </article>
    </TransitionGroup>
  </div>
</template>

<style scoped>
.cadre {
  max-width: 980px;
}
.ajout {
  display: flex;
  gap: 10px;
  max-width: 520px;
  margin-bottom: 18px;
}
.grille {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(240px, 1fr));
  gap: 14px;
}
.produit {
  display: flex;
  align-items: center;
  gap: 14px;
  padding: 18px;
}
.icone {
  display: grid;
  place-items: center;
  width: 46px;
  height: 46px;
  border-radius: 14px;
  background: var(--degrade);
  color: #fff;
}
.nom {
  flex: 1;
}
h3 {
  margin: 0;
  font-size: 15px;
}
.nom p {
  margin: 2px 0 0;
  font-size: 12px;
  color: var(--texte-discret);
}
</style>
