<script setup lang="ts">
import { Add01Icon, ChartIncreaseIcon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, reactive, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api } from "@/lib/api";
import { type Entreprise, type Etape, nettoyer, type Opportunite, type Produit } from "@/lib/crm";
import { gnf, gnfCompact } from "@/lib/format";
import { essayer, json } from "@/lib/requete";

defineProps<{ peutEcrire: boolean }>();

const etapes = ref<Etape[]>([]);
const opportunites = ref<Opportunite[]>([]);
const produits = ref<Produit[]>([]);
const entreprises = ref<Entreprise[]>([]);
const chargement = ref(true);
const glisse = ref<string | null>(null);
const survol = ref<string | null>(null);
const modale = ref(false);
const enCours = ref(false);
const form = reactive({ title: "", product_id: "", company_id: "", stage_id: "", amount_gnf: 0 });

const nomEntreprise = computed(() => new Map(entreprises.value.map((e) => [e.id, e.name] as const)));
const nomProduit = computed(() => new Map(produits.value.map((p) => [p.id, p.name] as const)));
const colonnes = computed(() =>
  etapes.value.map((e) => {
    const cartes = opportunites.value.filter((o) => o.stage_id === e.id);
    return { etape: e, cartes, total: cartes.reduce((s, o) => s + o.amount_gnf, 0) };
  }),
);
const totalPondere = computed(() =>
  opportunites.value.reduce((s, o) => {
    const e = etapes.value.find((x) => x.id === o.stage_id);
    return s + (o.amount_gnf * (o.probability ?? e?.default_probability ?? 0)) / 100;
  }, 0),
);

async function charger() {
  chargement.value = true;
  const [e, o, p, c] = await Promise.all([
    essayer(() => api<Etape[]>("/crm/etapes")),
    essayer(() => api<Opportunite[]>("/crm/opportunites?limite=200")),
    essayer(() => api<Produit[]>("/crm/produits")),
    essayer(() => api<Entreprise[]>("/crm/entreprises?limite=200")),
  ]);
  etapes.value = e ?? [];
  opportunites.value = o ?? [];
  produits.value = p ?? [];
  entreprises.value = c ?? [];
  chargement.value = false;
}
onMounted(charger);

function deposer(etape: Etape) {
  const id = glisse.value;
  survol.value = null;
  glisse.value = null;
  const carte = opportunites.value.find((o) => o.id === id);
  if (!carte || carte.stage_id === etape.id) return;
  const avant = carte.stage_id;
  carte.stage_id = etape.id; // affichage immédiat, annulé si la base refuse
  essayer(
    () => api(`/crm/opportunites/${carte.id}`, json({ stage_id: etape.id }, "PATCH")),
    `« ${carte.title} » passe en ${etape.name}.`,
  ).then((ok) => {
    if (!ok) carte.stage_id = avant;
  });
}

function ouvrir() {
  Object.assign(form, {
    title: "",
    product_id: produits.value[0]?.id ?? "",
    company_id: "",
    stage_id: etapes.value[0]?.id ?? "",
    amount_gnf: 0,
  });
  modale.value = true;
}

async function creer() {
  enCours.value = true;
  const ok = await essayer(
    () => api<Opportunite>("/crm/opportunites", json(nettoyer({ ...form, amount_gnf: Number(form.amount_gnf) || 0 }))),
    "Opportunité créée.",
  );
  enCours.value = false;
  if (ok) {
    modale.value = false;
    opportunites.value.unshift(ok);
  }
}
</script>

<template>
  <div>
    <div class="barre-outils">
      <div class="resume apparait">
        <span><strong>{{ opportunites.length }}</strong> opportunité(s)</span>
        <span>Prévision pondérée : <strong>{{ gnf(Math.round(totalPondere)) }}</strong></span>
      </div>
      <span class="espace-flex"></span>
      <button v-if="peutEcrire" type="button" class="btn btn-primaire" :disabled="!entreprises.length" :title="entreprises.length ? '' : 'Ajoutez d\'abord une entreprise'" @click="ouvrir">
        <HugeiconsIcon :icon="Add01Icon" :size="18" /> Nouvelle opportunité
      </button>
    </div>

    <div v-if="chargement" class="kanban">
      <div v-for="i in 5" :key="i" class="squelette" style="height: 320px; border-radius: 16px"></div>
    </div>
    <section v-else-if="!opportunites.length" class="carte">
      <EtatVide
        :icone="ChartIncreaseIcon"
        titre="Aucune opportunité pour l'instant"
        :texte="entreprises.length ? 'Créez votre première opportunité, puis faites-la glisser d\'étape en étape.' : 'Commencez par ajouter une entreprise dans « Entreprises », puis créez une opportunité.'"
      >
        <button v-if="peutEcrire && entreprises.length" type="button" class="btn btn-primaire" @click="ouvrir">
          <HugeiconsIcon :icon="Add01Icon" :size="18" /> Créer
        </button>
      </EtatVide>
    </section>
    <div v-else class="kanban">
      <section
        v-for="(col, i) in colonnes"
        :key="col.etape.id"
        class="colonne apparait"
        :class="{ cible: survol === col.etape.id, gagne: col.etape.is_won, perdu: col.etape.is_lost }"
        :style="{ '--i': i }"
        @dragover.prevent="survol = col.etape.id"
        @dragleave="survol = null"
        @drop="deposer(col.etape)"
      >
        <header>
          <div>
            <h3>{{ col.etape.name }}</h3>
            <p>{{ col.cartes.length }} · {{ gnfCompact(col.total) }}</p>
          </div>
          <span class="proba">{{ col.etape.default_probability }} %</span>
        </header>
        <TransitionGroup tag="div" name="liste" class="cartes">
          <article
            v-for="o in col.cartes"
            :key="o.id"
            class="carte-opp"
            :class="{ glissee: glisse === o.id }"
            :draggable="peutEcrire"
            @dragstart="glisse = o.id"
            @dragend="glisse = null"
          >
            <p class="titre">{{ o.title }}</p>
            <p class="sous">{{ (o.company_id && nomEntreprise.get(o.company_id)) || "—" }}</p>
            <div class="bas">
              <span class="montant">{{ gnfCompact(o.amount_gnf) }}</span>
              <span class="produit">{{ nomProduit.get(o.product_id) ?? o.product_id }}</span>
            </div>
          </article>
        </TransitionGroup>
      </section>
    </div>

    <Modale :ouverte="modale" titre="Nouvelle opportunité" @fermer="modale = false">
      <form id="form-opp" class="grille-formulaire" @submit.prevent="creer">
        <label class="champ pleine">Titre *<input v-model="form.title" class="entree" required maxlength="200" /></label>
        <label class="champ pleine">Entreprise *
          <select v-model="form.company_id" class="entree" required>
            <option value="" disabled>Choisir…</option>
            <option v-for="e in entreprises" :key="e.id" :value="e.id">{{ e.name }}</option>
          </select>
        </label>
        <label class="champ">Produit *
          <select v-model="form.product_id" class="entree" required>
            <option v-for="p in produits" :key="p.id" :value="p.id">{{ p.name }}</option>
          </select>
        </label>
        <label class="champ">Étape
          <select v-model="form.stage_id" class="entree">
            <option v-for="e in etapes" :key="e.id" :value="e.id">{{ e.name }}</option>
          </select>
        </label>
        <label class="champ pleine">Montant (GNF)<input v-model.number="form.amount_gnf" class="entree" type="number" min="0" step="1000" /></label>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="modale = false">Annuler</button>
        <button type="submit" form="form-opp" class="btn btn-primaire" :disabled="enCours || !form.title || !form.company_id">Créer</button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.resume {
  display: flex;
  flex-wrap: wrap;
  gap: 18px;
  font-size: 14px;
  color: var(--texte-doux);
}
.resume strong {
  color: var(--texte);
}
.kanban {
  display: grid;
  grid-auto-flow: column;
  grid-auto-columns: minmax(250px, 1fr);
  gap: 14px;
  overflow-x: auto;
  padding-bottom: 8px;
}
.colonne {
  display: flex;
  flex-direction: column;
  min-height: 360px;
  padding: 12px;
  border-radius: 16px;
  background: var(--surface-bleue);
  border: 1px dashed transparent;
  transition:
    background var(--moyen),
    border-color var(--moyen),
    transform var(--moyen) var(--sortie);
}
.colonne.cible {
  background: var(--bleu-50);
  border-color: var(--bleu-400);
  transform: scale(1.01);
}
.colonne header {
  display: flex;
  justify-content: space-between;
  align-items: flex-start;
  padding: 4px 4px 12px;
}
h3 {
  margin: 0;
  font-size: 14px;
}
.colonne header p {
  margin: 2px 0 0;
  font-size: 12px;
  color: var(--texte-discret);
}
.proba {
  padding: 2px 8px;
  border-radius: 999px;
  background: var(--blanc);
  border: 1px solid var(--bordure-bleue);
  color: var(--primaire);
  font-size: 11px;
  font-weight: 700;
}
.gagne .proba {
  color: var(--succes);
  border-color: #bbf7d0;
}
.perdu .proba {
  color: var(--texte-discret);
}
.cartes {
  display: flex;
  flex-direction: column;
  gap: 10px;
  flex: 1;
}
.carte-opp {
  padding: 12px 14px;
  border-radius: 12px;
  background: var(--blanc);
  border: 1px solid var(--bordure);
  box-shadow: 0 1px 2px rgb(15 23 42 / 0.04);
  cursor: grab;
  transition:
    transform var(--moyen) var(--sortie),
    box-shadow var(--moyen),
    opacity var(--rapide);
}
.carte-opp:hover {
  transform: translateY(-2px) rotate(-0.4deg);
  box-shadow: var(--ombre-bleue);
}
.carte-opp.glissee {
  opacity: 0.45;
  transform: scale(0.97);
}
.titre {
  margin: 0;
  font-weight: 600;
  font-size: 14px;
}
.sous {
  margin: 2px 0 10px;
  font-size: 12px;
  color: var(--texte-discret);
}
.bas {
  display: flex;
  justify-content: space-between;
  align-items: center;
  font-size: 12px;
}
.montant {
  font-weight: 700;
  color: var(--primaire);
}
.produit {
  color: var(--texte-discret);
}
</style>
