<script setup lang="ts">
import { Add01Icon, Archive02Icon, CheckmarkBadge01Icon, File02Icon, PencilEdit02Icon, SparklesIcon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, reactive, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api } from "@/lib/api";
import { essayer, json } from "@/lib/requete";
import { session } from "@/lib/session";

// Skills : procédures de travail de TRILLIONX que TRIX suit. Du texte, jamais du code.
// Écrits par une personne, approuvés par une AUTRE (quatre yeux) ; toute modification les
// remet en brouillon. TRIX n'utilise qu'un skill approuvé et intact.
interface Fichier {
  id: string;
  nom: string;
  genre: "reference" | "gabarit" | "exemple";
  contenu: string;
}
interface Skill {
  id: string;
  slug: string;
  name: string;
  description: string;
  procedure: string;
  espaces: string[];
  status: "brouillon" | "approuve";
  created_by: string | null;
  approved_at: string | null;
  fichiers: Fichier[];
}

const props = defineProps<{ peutGerer: boolean }>();
const skills = ref<Skill[]>([]);
const chargement = ref(true);
const filtre = ref<"tous" | "brouillon" | "approuve">("tous");
const ouvertId = ref<string | null>(null);
const ouvert = computed(() => skills.value.find((s) => s.id === ouvertId.value) ?? null);
const visibles = computed(() => skills.value.filter((s) => filtre.value === "tous" || s.status === filtre.value));
const aRelire = computed(() => skills.value.filter((s) => s.status === "brouillon").length);
const GENRES = { reference: "Référence", gabarit: "Gabarit", exemple: "Exemple" } as const;
const nomEspace = (id: string) => session.navigation.find((e) => e.id === id)?.nom ?? id;

async function charger() {
  skills.value = (await essayer(() => api<Skill[]>("/skills"))) ?? [];
  chargement.value = false;
}
onMounted(charger);

function remplacer(s: Skill | null) {
  if (!s) return;
  const i = skills.value.findIndex((x) => x.id === s.id);
  if (i >= 0) skills.value[i] = s;
  else skills.value.push(s);
}

async function approuver(s: Skill) {
  remplacer(await essayer(() => api<Skill>(`/skills/${s.id}/approuver`, json({})), "Skill approuvé : TRIX peut s'en servir."));
}

async function archiver(s: Skill) {
  if (await essayer(() => api(`/skills/${s.id}/archiver`, json({})), "Skill archivé.")) {
    skills.value = skills.value.filter((x) => x.id !== s.id);
    ouvertId.value = null;
  }
}

// ------------------------------------------------------------------ édition du skill
const edition = ref<"aucune" | "skill" | "nouveau">("aucune");
const form = reactive({ slug: "", name: "", description: "", procedure: "", espaces: [] as string[] });

function nouveau() {
  Object.assign(form, { slug: "", name: "", description: "", procedure: "", espaces: [] });
  edition.value = "nouveau";
}
function modifier(s: Skill) {
  Object.assign(form, { slug: s.slug, name: s.name, description: s.description, procedure: s.procedure, espaces: [...s.espaces] });
  edition.value = "skill";
}
async function enregistrer() {
  const s =
    edition.value === "nouveau"
      ? await essayer(() => api<Skill>("/skills", json({ ...form })), "Skill créé en brouillon.")
      : await essayer(
          () => api<Skill>(`/skills/${ouvert.value!.id}`, json({ name: form.name, description: form.description, procedure: form.procedure, espaces: form.espaces }, "PATCH")),
          "Skill modifié : il repasse en brouillon.",
        );
  if (s) {
    remplacer(s);
    ouvertId.value = s.id;
    edition.value = "aucune";
  }
}

// ------------------------------------------------------------------ fichiers
const fichierOuvert = ref(false);
const fichierId = ref<string | null>(null);
const fichier = reactive({ nom: "", genre: "gabarit" as Fichier["genre"], contenu: "" });
const fichierLu = ref<Fichier | null>(null);

function editerFichier(f?: Fichier) {
  fichierId.value = f?.id ?? null;
  Object.assign(fichier, f ? { nom: f.nom, genre: f.genre, contenu: f.contenu } : { nom: "", genre: "gabarit", contenu: "" });
  fichierOuvert.value = true;
}
async function enregistrerFichier() {
  const s = await essayer(
    () =>
      fichierId.value
        ? api<Skill>(`/skills/fichiers/${fichierId.value}`, json({ ...fichier }, "PATCH"))
        : api<Skill>(`/skills/${ouvert.value!.id}/fichiers`, json({ ...fichier })),
    "Fichier enregistré : le skill repasse en brouillon.",
  );
  if (s) {
    remplacer(s);
    fichierOuvert.value = false;
  }
}
async function archiverFichier(f: Fichier) {
  remplacer(await essayer(() => api<Skill>(`/skills/fichiers/${f.id}/archiver`, json({})), "Fichier retiré."));
}
void props;
</script>

<template>
  <div class="cadre">
    <section class="bandeau carte apparait">
      <div class="aurore"></div>
      <div>
        <h2><HugeiconsIcon :icon="SparklesIcon" :size="20" /> Les savoir-faire de TRIX</h2>
        <p>
          Chaque skill est une procédure de travail de TRILLIONX, avec ses fichiers (gabarits, exemples, références).
          TRIX ne l'utilise qu'après la relecture et l'approbation d'une <strong>autre personne</strong> que son auteur.
          Toute modification le remet en brouillon. Un skill ne contient jamais de code et ne donne aucun droit supplémentaire.
        </p>
      </div>
      <button v-if="peutGerer" type="button" class="btn btn-primaire" @click="nouveau"><HugeiconsIcon :icon="Add01Icon" :size="18" /> Nouveau skill</button>
    </section>

    <div class="filtres">
      <button v-for="(t, k) in { tous: 'Tous', brouillon: `À relire (${aRelire})`, approuve: 'Approuvés' }" :key="k" type="button" :class="{ actif: filtre === k }" @click="filtre = k">{{ t }}</button>
    </div>

    <div v-if="chargement" class="grille">
      <div v-for="i in 6" :key="i" class="squelette" style="height: 150px; border-radius: 18px"></div>
    </div>
    <section v-else-if="!visibles.length" class="carte">
      <EtatVide :icone="SparklesIcon" titre="Aucun skill ici" texte="Les skills approuvés apparaîtront ici." />
    </section>
    <TransitionGroup v-else tag="div" name="liste" class="grille">
      <button v-for="(s, i) in visibles" :key="s.id" v-reflet type="button" class="carte carte-vivante skill apparait" :style="{ '--i': i }" @click="ouvertId = s.id; edition = 'aucune'">
        <div class="entete">
          <span class="pastille-etat" :class="s.status === 'approuve' ? 'succes' : 'alerte'">{{ s.status === "approuve" ? "Approuvé" : "À relire" }}</span>
          <span class="nb"><HugeiconsIcon :icon="File02Icon" :size="14" /> {{ s.fichiers.length }}</span>
        </div>
        <h3>{{ s.name }}</h3>
        <p>{{ s.description }}</p>
        <div class="espaces">
          <span v-for="e in s.espaces" :key="e">{{ nomEspace(e) }}</span>
          <span v-if="!s.espaces.length">Tous les espaces</span>
        </div>
      </button>
    </TransitionGroup>

    <!-- Détail / modification -->
    <Modale :ouverte="!!ouvert || edition === 'nouveau'" :titre="edition === 'nouveau' ? 'Nouveau skill' : (ouvert?.name ?? '')" large @fermer="ouvertId = null; edition = 'aucune'">
      <form v-if="edition !== 'aucune'" id="form-skill" class="grille-formulaire" @submit.prevent="enregistrer">
        <label v-if="edition === 'nouveau'" class="champ">Identifiant *<input v-model="form.slug" class="entree" required pattern="[a-z][a-z0-9_]{2,59}" placeholder="relancer_client" /></label>
        <label class="champ" :class="{ pleine: edition !== 'nouveau' }">Nom *<input v-model="form.name" class="entree" required maxlength="120" /></label>
        <label class="champ pleine">Quand l'utiliser *<textarea v-model="form.description" class="entree zone" required maxlength="500" rows="2"></textarea></label>
        <label class="champ pleine">Procédure *<textarea v-model="form.procedure" class="entree zone mono" required maxlength="20000" rows="14"></textarea></label>
        <fieldset class="champ pleine">
          <legend>Espaces où TRIX le propose (aucun = tous)</legend>
          <div class="cases">
            <label v-for="e in session.navigation" :key="e.id" class="case"><input v-model="form.espaces" type="checkbox" :value="e.id" /> {{ e.nom }}</label>
          </div>
        </fieldset>
      </form>

      <template v-else-if="ouvert">
        <p class="description">{{ ouvert.description }}</p>
        <pre class="procedure">{{ ouvert.procedure }}</pre>
        <h4>Fichiers joints</h4>
        <ul class="fichiers">
          <li v-for="f in ouvert.fichiers" :key="f.id">
            <button type="button" class="lien" @click="fichierLu = f"><HugeiconsIcon :icon="File02Icon" :size="16" /> {{ f.nom }}</button>
            <span class="genre">{{ GENRES[f.genre] }}</span>
            <span v-if="peutGerer" class="actions-fichier">
              <button type="button" class="btn btn-fantome btn-icone" aria-label="Modifier" @click="editerFichier(f)"><HugeiconsIcon :icon="PencilEdit02Icon" :size="15" /></button>
              <button type="button" class="btn btn-fantome btn-icone" aria-label="Retirer" @click="archiverFichier(f)"><HugeiconsIcon :icon="Archive02Icon" :size="15" /></button>
            </span>
          </li>
          <li v-if="!ouvert.fichiers.length" class="discret">Aucun fichier.</li>
        </ul>
        <button v-if="peutGerer" type="button" class="btn btn-fantome" @click="editerFichier()"><HugeiconsIcon :icon="Add01Icon" :size="16" /> Joindre un fichier</button>
        <p class="discret statut">
          {{ ouvert.status === "approuve" ? `Approuvé le ${new Date(ouvert.approved_at!).toLocaleDateString("fr-FR")} : TRIX s'en sert.` : "En brouillon : TRIX ne s'en sert pas tant qu'une autre personne que l'auteur ne l'a pas approuvé." }}
        </p>
      </template>

      <template v-if="peutGerer" #actions>
        <template v-if="edition !== 'aucune'">
          <button type="button" class="btn btn-secondaire" @click="edition === 'nouveau' ? (edition = 'aucune') : (edition = 'aucune')">Annuler</button>
          <button type="submit" form="form-skill" class="btn btn-primaire">Enregistrer</button>
        </template>
        <template v-else-if="ouvert">
          <button type="button" class="btn btn-fantome" @click="archiver(ouvert)"><HugeiconsIcon :icon="Archive02Icon" :size="16" /> Archiver</button>
          <button type="button" class="btn btn-secondaire" @click="modifier(ouvert)"><HugeiconsIcon :icon="PencilEdit02Icon" :size="16" /> Modifier</button>
          <button v-if="ouvert.status === 'brouillon'" type="button" class="btn btn-primaire" @click="approuver(ouvert)"><HugeiconsIcon :icon="CheckmarkBadge01Icon" :size="16" /> Approuver</button>
        </template>
      </template>
    </Modale>

    <!-- Lecture d'un fichier -->
    <Modale :ouverte="!!fichierLu" :titre="fichierLu?.nom ?? ''" large @fermer="fichierLu = null">
      <pre v-if="fichierLu" class="procedure">{{ fichierLu.contenu }}</pre>
    </Modale>

    <!-- Fichier : ajout ou modification -->
    <Modale :ouverte="fichierOuvert" :titre="fichierId ? 'Modifier le fichier' : 'Joindre un fichier'" large @fermer="fichierOuvert = false">
      <form id="form-fichier" class="grille-formulaire" @submit.prevent="enregistrerFichier">
        <label class="champ">Nom *<input v-model="fichier.nom" class="entree" required maxlength="80" placeholder="exemple-relance" /></label>
        <label class="champ">Type
          <select v-model="fichier.genre" class="entree"><option v-for="(t, k) in GENRES" :key="k" :value="k">{{ t }}</option></select>
        </label>
        <label class="champ pleine">Contenu *<textarea v-model="fichier.contenu" class="entree zone mono" required maxlength="30000" rows="16"></textarea></label>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="fichierOuvert = false">Annuler</button>
        <button type="submit" form="form-fichier" class="btn btn-primaire">Enregistrer</button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.cadre {
  max-width: 1100px;
}
.bandeau {
  position: relative;
  display: flex;
  align-items: center;
  gap: 20px;
  padding: 24px;
  margin-bottom: 16px;
  overflow: hidden;
}
.bandeau > *:not(.aurore) {
  position: relative;
}
.bandeau h2 {
  display: flex;
  align-items: center;
  gap: 8px;
  margin: 0 0 6px;
  font-size: 18px;
  color: var(--primaire);
}
.bandeau p {
  margin: 0;
  font-size: 13.5px;
  line-height: 1.55;
  color: var(--texte-doux);
}
.bandeau .btn {
  flex-shrink: 0;
}
.filtres {
  display: inline-flex;
  gap: 4px;
  margin-bottom: 16px;
  padding: 4px;
  border-radius: 12px;
  background: var(--surface);
}
.filtres button {
  padding: 7px 14px;
  border: 0;
  border-radius: 9px;
  background: transparent;
  font: inherit;
  font-size: 13px;
  font-weight: 600;
  color: var(--texte-doux);
  cursor: pointer;
  transition: background 0.2s, color 0.2s;
}
.filtres button.actif {
  background: var(--blanc);
  color: var(--primaire);
  box-shadow: 0 1px 4px rgb(15 23 42 / 0.08);
}
.grille {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(280px, 1fr));
  gap: 16px;
}
.skill {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 18px;
  text-align: left;
  font: inherit;
  color: inherit;
  cursor: pointer;
}
.entete {
  display: flex;
  justify-content: space-between;
  align-items: center;
}
.nb {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  font-size: 12px;
  color: var(--texte-discret);
}
.skill h3 {
  margin: 2px 0 0;
  font-size: 15px;
}
.skill p {
  flex: 1;
  margin: 0;
  font-size: 13px;
  line-height: 1.5;
  color: var(--texte-doux);
}
.espaces {
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
}
.espaces span {
  padding: 2px 8px;
  border-radius: 999px;
  background: var(--surface);
  font-size: 11px;
  color: var(--texte-doux);
}
.description {
  margin: 0 0 12px;
  color: var(--texte-doux);
}
.procedure {
  max-height: 46vh;
  overflow: auto;
  margin: 0 0 16px;
  padding: 14px 16px;
  border-radius: 12px;
  background: var(--surface);
  font-family: inherit;
  font-size: 13px;
  line-height: 1.6;
  white-space: pre-wrap;
}
h4 {
  margin: 0 0 8px;
  font-size: 14px;
}
.fichiers {
  margin: 0 0 10px;
  padding: 0;
  list-style: none;
}
.fichiers li {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 6px 0;
  border-bottom: 1px solid var(--bordure);
}
.lien {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  border: 0;
  background: none;
  font: inherit;
  font-size: 13.5px;
  color: var(--primaire);
  cursor: pointer;
}
.genre {
  font-size: 12px;
  color: var(--texte-discret);
}
.actions-fichier {
  margin-left: auto;
}
.discret {
  font-size: 12px;
  color: var(--texte-discret);
}
.statut {
  margin-top: 14px;
}
.zone {
  min-height: auto;
  padding: 10px 12px;
  resize: vertical;
}
.mono {
  font-size: 13px;
  line-height: 1.55;
}
fieldset {
  border: 0;
  margin: 0;
  padding: 0;
}
.cases {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(170px, 1fr));
  gap: 6px;
  margin-top: 6px;
}
.case {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 13px;
}
</style>
