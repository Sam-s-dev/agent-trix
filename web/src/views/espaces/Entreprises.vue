<script setup lang="ts">
import { Add01Icon, Archive02Icon, Building03Icon, Search01Icon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { onMounted, reactive, ref, watch } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api } from "@/lib/api";
import { type Entreprise, nettoyer } from "@/lib/crm";
import { initiales, laDate } from "@/lib/format";
import { essayer, json } from "@/lib/requete";

defineProps<{ peutEcrire: boolean }>();

const entreprises = ref<Entreprise[]>([]);
const chargement = ref(true);
const recherche = ref("");
const modale = ref(false);
const enCours = ref(false);
const edition = ref<Entreprise | null>(null);
const vide = () => ({ name: "", sector: "", city: "", phone: "", email: "", website: "", notes: "" });
const form = reactive(vide());

async function charger() {
  chargement.value = true;
  const params = new URLSearchParams({ limite: "200" });
  if (recherche.value.trim()) params.set("q", recherche.value.trim());
  entreprises.value = (await essayer(() => api<Entreprise[]>(`/crm/entreprises?${params}`))) ?? [];
  chargement.value = false;
}
let minuterie: number | undefined;
watch(recherche, () => {
  window.clearTimeout(minuterie);
  minuterie = window.setTimeout(charger, 300);
});
onMounted(charger);

function ouvrir(e?: Entreprise) {
  edition.value = e ?? null;
  Object.assign(form, vide(), e ? { ...e, phone: e.phone ?? "", email: e.email ?? "", website: e.website ?? "" } : {});
  modale.value = true;
}

async function enregistrer() {
  enCours.value = true;
  const corps = nettoyer({ ...form });
  const ok = edition.value
    ? await essayer(() => api(`/crm/entreprises/${edition.value!.id}`, json(corps, "PATCH")), "Entreprise mise à jour.")
    : await essayer(() => api("/crm/entreprises", json(corps)), "Entreprise ajoutée.");
  enCours.value = false;
  if (ok) {
    modale.value = false;
    await charger();
  }
}

async function archiver(e: Entreprise) {
  if (await essayer(() => api(`/crm/entreprises/${e.id}/archiver`, { method: "POST" }), "Entreprise archivée.")) {
    entreprises.value = entreprises.value.filter((x) => x.id !== e.id);
  }
}
</script>

<template>
  <div>
    <div class="barre-outils">
      <label class="recherche espace-flex">
        <HugeiconsIcon :icon="Search01Icon" :size="18" />
        <input v-model="recherche" class="entree" type="search" placeholder="Rechercher une entreprise…" />
      </label>
      <button v-if="peutEcrire" type="button" class="btn btn-primaire" @click="ouvrir()">
        <HugeiconsIcon :icon="Add01Icon" :size="18" /> Nouvelle entreprise
      </button>
    </div>

    <div v-if="chargement" class="grille">
      <div v-for="i in 6" :key="i" class="squelette" style="height: 132px; border-radius: 16px"></div>
    </div>
    <section v-else-if="!entreprises.length" class="carte">
      <EtatVide
        :icone="Building03Icon"
        :titre="recherche ? 'Aucun résultat' : 'Aucune entreprise pour l\'instant'"
        :texte="recherche ? 'Essayez un autre nom.' : 'Les entreprises sont visibles par toute l\'équipe commerciale, pour éviter les doublons.'"
      >
        <button v-if="peutEcrire && !recherche" type="button" class="btn btn-primaire" @click="ouvrir()">
          <HugeiconsIcon :icon="Add01Icon" :size="18" /> Ajouter
        </button>
      </EtatVide>
    </section>
    <TransitionGroup v-else tag="div" name="liste" class="grille">
      <article
        v-for="(e, i) in entreprises"
        :key="e.id"
        v-reflet
        class="carte carte-vivante fiche apparait"
        :style="{ '--i': Math.min(i, 12) }"
        @click="peutEcrire && ouvrir(e)"
      >
        <header>
          <span class="logo">{{ initiales(e.name) }}</span>
          <div class="noms">
            <h3>{{ e.name }}</h3>
            <p>{{ [e.sector, e.city].filter(Boolean).join(" · ") || "Secteur et ville à compléter" }}</p>
          </div>
          <button v-if="peutEcrire" type="button" class="btn btn-fantome btn-icone" title="Archiver" aria-label="Archiver" @click.stop="archiver(e)">
            <HugeiconsIcon :icon="Archive02Icon" :size="18" />
          </button>
        </header>
        <footer>
          <span>{{ e.email || e.phone || e.website || "Aucune coordonnée" }}</span>
          <span class="date">Depuis le {{ laDate(e.created_at) }}</span>
        </footer>
      </article>
    </TransitionGroup>

    <Modale :ouverte="modale" :titre="edition ? 'Modifier l\'entreprise' : 'Nouvelle entreprise'" large @fermer="modale = false">
      <form id="form-entreprise" class="grille-formulaire" @submit.prevent="enregistrer">
        <label class="champ pleine">Nom *<input v-model="form.name" class="entree" required maxlength="200" /></label>
        <label class="champ">Secteur<input v-model="form.sector" class="entree" maxlength="100" placeholder="Banque, mines, santé…" /></label>
        <label class="champ">Ville<input v-model="form.city" class="entree" maxlength="100" /></label>
        <label class="champ">Téléphone<input v-model="form.phone" class="entree" maxlength="30" /></label>
        <label class="champ">E-mail<input v-model="form.email" class="entree" type="email" maxlength="254" /></label>
        <label class="champ pleine">Site web<input v-model="form.website" class="entree" maxlength="300" placeholder="https://" /></label>
        <label class="champ pleine">Notes<textarea v-model="form.notes" class="entree" maxlength="5000"></textarea></label>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="modale = false">Annuler</button>
        <button type="submit" form="form-entreprise" class="btn btn-primaire" :disabled="enCours || !form.name">
          {{ edition ? "Enregistrer" : "Ajouter" }}
        </button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.grille {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(280px, 1fr));
  gap: 16px;
}
.fiche {
  display: flex;
  flex-direction: column;
  justify-content: space-between;
  gap: 18px;
  padding: 18px;
  cursor: pointer;
}
.fiche header {
  display: flex;
  align-items: flex-start;
  gap: 12px;
}
.logo {
  display: grid;
  place-items: center;
  width: 44px;
  height: 44px;
  border-radius: 12px;
  background: var(--degrade);
  color: #fff;
  font-weight: 700;
  flex-shrink: 0;
}
.noms {
  flex: 1;
  min-width: 0;
}
h3 {
  margin: 0;
  font-size: 15px;
}
.noms p {
  margin: 2px 0 0;
  font-size: 13px;
  color: var(--texte-discret);
}
.fiche footer {
  display: flex;
  justify-content: space-between;
  gap: 8px;
  font-size: 12px;
  color: var(--texte-doux);
}
.date {
  color: var(--texte-discret);
}
</style>
