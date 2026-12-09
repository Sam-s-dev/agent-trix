<script setup lang="ts">
import {
  Archive02Icon,
  ArrowTurnBackwardIcon,
  CloudUploadIcon,
  Delete02Icon,
  Download04Icon,
  File02Icon,
  FolderLibraryIcon,
  PencilEdit02Icon,
  PinIcon,
  Search01Icon,
  SquareLock02Icon,
  StarIcon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, reactive, ref, watch } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api } from "@/lib/api";
import { gnf } from "@/lib/format";
import { essayer, json } from "@/lib/requete";
import { session } from "@/lib/session";

// Archive numérique d'un espace (ou de tous, dans « Documents › Toutes les archives »).
// Les droits viennent de la base : lecture (voir, chercher, favoris), limité (déposer, modifier
// ses documents), total (tout, épingler, corbeille). Jamais de suppression définitive.
interface Document {
  id: string;
  space_id: string;
  type: string;
  titre: string;
  description: string;
  company_id: string | null;
  entreprise: string | null;
  product_id: string | null;
  produit: string | null;
  montant_gnf: number | null;
  date_document: string;
  reference: string;
  tags: string[];
  fichier_nom: string | null;
  fichier_taille: number | null;
  fichier_hash: string | null;
  origine: string;
  verrouille: boolean;
  version: number;
  epingle: boolean;
  favori: boolean;
  dans_corbeille: boolean;
  archive: boolean;
  created_by: string | null;
  updated_at: string;
}
type Vue = "actifs" | "favoris" | "epingles" | "archives" | "corbeille";

const props = defineProps<{ espace: string; peutEcrire: boolean; peutGerer: boolean; types?: string[] }>();

const TYPES: Record<string, string> = {
  facture: "Facture",
  proforma: "Proforma / devis",
  avoir: "Avoir",
  recu: "Reçu de paiement",
  devis: "Devis",
  proposition: "Proposition commerciale",
  contrat: "Contrat",
  compte_rendu: "Compte rendu",
  rapport: "Rapport",
  document_client: "Document client",
  autre: "Autre",
};
const typesEspace = computed(() => props.types ?? Object.keys(TYPES));
const global = computed(() => props.espace === "documents");
const nomEspace = (id: string) => session.navigation.find((e) => e.id === id)?.nom ?? id;

const documents = ref<Document[]>([]);
const chargement = ref(true);
const vue = ref<Vue>("actifs");
const filtres = reactive({ q: "", type: "", du: "", au: "" });

async function charger() {
  chargement.value = true;
  const params = new URLSearchParams({ espace: props.espace, vue: vue.value });
  for (const [k, v] of Object.entries(filtres)) if (v) params.set(k, v);
  documents.value = (await essayer(() => api<Document[]>(`/archives?${params}`))) ?? [];
  chargement.value = false;
}
onMounted(charger);
let minuterie: ReturnType<typeof setTimeout> | undefined;
watch(filtres, () => {
  clearTimeout(minuterie);
  minuterie = setTimeout(charger, 300);
});
watch(vue, charger);

function remplacer(d: Document | null) {
  if (!d) return;
  const i = documents.value.findIndex((x) => x.id === d.id);
  // Le document quitte la vue courante s'il n'y correspond plus.
  const garde =
    (vue.value === "corbeille" && d.dans_corbeille) ||
    (vue.value === "archives" && d.archive && !d.dans_corbeille) ||
    (vue.value === "actifs" && !d.archive && !d.dans_corbeille) ||
    (vue.value === "favoris" && d.favori && !d.dans_corbeille) ||
    (vue.value === "epingles" && d.epingle && !d.dans_corbeille);
  if (i >= 0) {
    if (garde) documents.value[i] = d;
    else documents.value.splice(i, 1);
  }
  if (ouvert.value?.id === d.id) ouvert.value = d;
}

const MESSAGES: Record<string, string> = {
  favori: "",
  epingler: "Épinglé pour l'équipe.",
  desepingler: "Épingle retirée.",
  archiver: "Document archivé.",
  desarchiver: "Document sorti des archives.",
  corbeille: "Document mis à la corbeille (restaurable).",
  restaurer: "Document restauré.",
};
async function agir(d: Document, operation: keyof typeof MESSAGES) {
  const maj = await essayer(() => api<Document>(`/archives/${d.id}/${operation}`, json({})), MESSAGES[operation] || undefined);
  remplacer(maj);
  if (maj && operation === "corbeille") ouvert.value = null;
}

async function telecharger(d: Document) {
  const r = await essayer(() => api<{ url: string }>(`/archives/${d.id}/telecharger`));
  if (r) window.open(r.url, "_blank", "noopener");
}

const taille = (o: number | null) => (o == null ? "" : o < 1024 * 1024 ? `${Math.max(1, Math.round(o / 1024))} Ko` : `${(o / 1024 / 1024).toFixed(1)} Mo`);
const dateFr = (d: string) => new Date(d).toLocaleDateString("fr-FR", { day: "2-digit", month: "short", year: "numeric" });

// ------------------------------------------------------------------ dépôt
const depotOuvert = ref(false);
const enCours = ref(false);
const survol = ref(false);
const depot = reactive({ titre: "", type: "", reference: "", date_document: "", montant_gnf: "", company_id: "", product_id: "", tags: "", description: "" });
const fichier = ref<File | null>(null);
const entreprises = ref<{ id: string; name: string }[]>([]);
const produits = ref<{ id: string; name: string }[]>([]);

async function ouvrirDepot() {
  Object.assign(depot, { titre: "", type: typesEspace.value[0], reference: "", date_document: new Date().toISOString().slice(0, 10), montant_gnf: "", company_id: "", product_id: "", tags: "", description: "" });
  fichier.value = null;
  depotOuvert.value = true;
  // Listes facultatives : visibles seulement si le rôle y a accès.
  if (!produits.value.length) {
    const [e, p] = await Promise.all([
      api<{ id: string; name: string }[]>("/crm/entreprises?limite=200").catch(() => []),
      api<{ id: string; name: string }[]>("/crm/produits").catch(() => []),
    ]);
    entreprises.value = e;
    produits.value = p;
  }
}
function choisir(f: File | undefined | null) {
  if (!f) return;
  fichier.value = f;
  if (!depot.titre) depot.titre = f.name.replace(/\.[^.]+$/, "").slice(0, 200);
}
async function deposer() {
  const corps = new FormData();
  corps.set("espace", props.espace);
  for (const [k, v] of Object.entries(depot)) if (v) corps.set(k, String(v));
  if (fichier.value) corps.set("fichier", fichier.value);
  enCours.value = true;
  const d = await essayer(() => api<Document>("/archives", { method: "POST", body: corps }), "Document archivé.");
  enCours.value = false;
  if (d) {
    depotOuvert.value = false;
    if (vue.value === "actifs") documents.value.unshift(d);
  }
}

// ------------------------------------------------------------------ détail
const ouvert = ref<Document | null>(null);
const edition = ref(false);
const form = reactive({ titre: "", type: "", reference: "", date_document: "", montant_gnf: "" as string | number, tags: "", description: "" });
const versions = ref<{ version: number; modifie_le: string; titre: string; fichier_nom: string | null }[]>([]);
const moi = computed(() => session.profil?.id);
const peutModifier = computed(() => !!ouvert.value && !ouvert.value.verrouille && (props.peutGerer || (props.peutEcrire && ouvert.value.created_by === moi.value)));

async function ouvrir(d: Document) {
  ouvert.value = d;
  edition.value = false;
  versions.value = (await essayer(() => api<typeof versions.value>(`/archives/${d.id}/versions`))) ?? [];
}
function editer() {
  const d = ouvert.value!;
  Object.assign(form, { titre: d.titre, type: d.type, reference: d.reference, date_document: d.date_document, montant_gnf: d.montant_gnf ?? "", tags: d.tags.join(", "), description: d.description });
  edition.value = true;
}
async function enregistrer() {
  const d = ouvert.value!;
  const corps = {
    titre: form.titre,
    type: form.type,
    reference: form.reference,
    date_document: form.date_document,
    montant_gnf: form.montant_gnf === "" ? null : Number(form.montant_gnf),
    tags: form.tags.split(",").map((t) => t.trim()).filter(Boolean),
    description: form.description,
  };
  const maj = await essayer(() => api<Document>(`/archives/${d.id}`, json(corps, "PATCH")), "Document modifié.");
  if (maj) {
    remplacer(maj);
    edition.value = false;
    await ouvrir(maj);
  }
}
const versionInput = ref<HTMLInputElement | null>(null);
async function nouvelleVersion(e: Event) {
  const f = (e.target as HTMLInputElement).files?.[0];
  if (!f || !ouvert.value) return;
  const corps = new FormData();
  corps.set("fichier", f);
  const maj = await essayer(() => api<Document>(`/archives/${ouvert.value!.id}/fichier`, { method: "POST", body: corps }), "Nouvelle version enregistrée.");
  if (maj) {
    remplacer(maj);
    await ouvrir(maj);
  }
}
void props;
</script>

<template>
  <div class="cadre">
    <!-- Barre d'outils -->
    <section class="outils carte apparait">
      <label class="recherche">
        <HugeiconsIcon :icon="Search01Icon" :size="18" />
        <input v-model="filtres.q" type="search" maxlength="120" placeholder="Chercher : titre, référence, client, mot du document…" />
      </label>
      <select v-model="filtres.type" class="entree petit" aria-label="Type">
        <option value="">Tous les types</option>
        <option v-for="t in typesEspace" :key="t" :value="t">{{ TYPES[t] }}</option>
      </select>
      <input v-model="filtres.du" class="entree petit" type="date" aria-label="Du" />
      <input v-model="filtres.au" class="entree petit" type="date" aria-label="Au" />
      <button v-if="peutEcrire" type="button" class="btn btn-primaire" @click="ouvrirDepot"><HugeiconsIcon :icon="CloudUploadIcon" :size="18" /> Déposer</button>
    </section>

    <div class="vues">
      <button v-for="(t, k) in ({ actifs: 'Documents', favoris: 'Mes favoris', epingles: 'Épinglés', archives: 'Archivés', ...(peutGerer ? { corbeille: 'Corbeille' } : {}) } as Record<Vue, string>)" :key="k" type="button" :class="{ actif: vue === k }" @click="vue = k">
        {{ t }}
      </button>
    </div>

    <div v-if="chargement" class="liste">
      <div v-for="i in 6" :key="i" class="squelette" style="height: 64px; border-radius: 14px"></div>
    </div>
    <section v-else-if="!documents.length" class="carte">
      <EtatVide
        :icone="FolderLibraryIcon"
        :titre="filtres.q ? 'Aucun résultat' : vue === 'corbeille' ? 'Corbeille vide' : 'Aucun document ici'"
        :texte="filtres.q ? 'Essayez d\'autres mots, une référence ou un nom de client.' : 'Les documents déposés et ceux produits par TRIX sont classés ici automatiquement.'"
      />
    </section>
    <TransitionGroup v-else tag="div" name="liste" class="liste">
      <article v-for="(d, i) in documents" :key="d.id" class="ligne carte-vivante apparait" :class="{ epingle: d.epingle }" :style="{ '--i': Math.min(i, 12) }" @click="ouvrir(d)">
        <span class="icone" :data-type="d.type"><HugeiconsIcon :icon="d.verrouille ? SquareLock02Icon : File02Icon" :size="20" /></span>
        <div class="principal">
          <h3>
            <HugeiconsIcon v-if="d.epingle" :icon="PinIcon" :size="14" class="pin" />
            {{ d.titre }}
          </h3>
          <p>
            <span class="type">{{ TYPES[d.type] }}</span>
            <span v-if="d.reference">· {{ d.reference }}</span>
            <span v-if="d.entreprise">· {{ d.entreprise }}</span>
            <span v-if="d.produit">· {{ d.produit }}</span>
            <span v-if="global">· {{ nomEspace(d.space_id) }}</span>
          </p>
          <div v-if="d.tags.length" class="tags"><span v-for="t in d.tags" :key="t">{{ t }}</span></div>
        </div>
        <div class="meta">
          <strong v-if="d.montant_gnf != null">{{ gnf(d.montant_gnf) }}</strong>
          <span>{{ dateFr(d.date_document) }}</span>
        </div>
        <div class="actions" @click.stop>
          <button type="button" class="btn btn-fantome btn-icone" :class="{ favori: d.favori }" :aria-label="d.favori ? 'Retirer des favoris' : 'Ajouter aux favoris'" @click="agir(d, 'favori')"><HugeiconsIcon :icon="StarIcon" :size="17" /></button>
          <button v-if="d.fichier_nom" type="button" class="btn btn-fantome btn-icone" aria-label="Télécharger" @click="telecharger(d)"><HugeiconsIcon :icon="Download04Icon" :size="17" /></button>
        </div>
      </article>
    </TransitionGroup>

    <!-- Dépôt -->
    <Modale :ouverte="depotOuvert" titre="Déposer un document" large @fermer="depotOuvert = false">
      <form id="form-depot" class="grille-formulaire" @submit.prevent="deposer">
        <label
          class="zone-depot pleine"
          :class="{ survol, rempli: fichier }"
          @dragover.prevent="survol = true"
          @dragleave="survol = false"
          @drop.prevent="survol = false; choisir($event.dataTransfer?.files[0])"
        >
          <input type="file" accept=".pdf,.png,.jpg,.jpeg,.webp,.txt,.csv,.docx,.xlsx,.pptx" hidden @change="choisir(($event.target as HTMLInputElement).files?.[0])" />
          <HugeiconsIcon :icon="CloudUploadIcon" :size="30" />
          <strong>{{ fichier ? fichier.name : "Glissez un fichier ici ou cliquez pour choisir" }}</strong>
          <span>{{ fichier ? taille(fichier.size) : "PDF, image, Word, Excel, PowerPoint, texte — 20 Mo au maximum" }}</span>
        </label>
        <label class="champ pleine">Titre *<input v-model="depot.titre" class="entree" required maxlength="200" /></label>
        <label class="champ">Type *
          <select v-model="depot.type" class="entree" required><option v-for="t in typesEspace" :key="t" :value="t">{{ TYPES[t] }}</option></select>
        </label>
        <label class="champ">Référence<input v-model="depot.reference" class="entree" maxlength="60" placeholder="TX-2026-ORD-0004" /></label>
        <label class="champ">Date du document<input v-model="depot.date_document" class="entree" type="date" /></label>
        <label class="champ">Montant (GNF)<input v-model="depot.montant_gnf" class="entree" type="number" min="0" step="1000" /></label>
        <label v-if="entreprises.length" class="champ">Client
          <select v-model="depot.company_id" class="entree"><option value="">—</option><option v-for="e in entreprises" :key="e.id" :value="e.id">{{ e.name }}</option></select>
        </label>
        <label v-if="produits.length" class="champ">Produit
          <select v-model="depot.product_id" class="entree"><option value="">—</option><option v-for="p in produits" :key="p.id" :value="p.id">{{ p.name }}</option></select>
        </label>
        <label class="champ pleine">Étiquettes (séparées par des virgules)<input v-model="depot.tags" class="entree" maxlength="600" placeholder="pharmacie, Coyah, 2026" /></label>
        <label class="champ pleine">Description<textarea v-model="depot.description" class="entree zone" maxlength="2000" rows="2"></textarea></label>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="depotOuvert = false">Annuler</button>
        <button type="submit" form="form-depot" class="btn btn-primaire" :disabled="enCours || !depot.titre.trim()">{{ enCours ? "Envoi…" : "Archiver" }}</button>
      </template>
    </Modale>

    <!-- Détail -->
    <Modale :ouverte="!!ouvert" :titre="ouvert?.titre ?? ''" large @fermer="ouvert = null">
      <template v-if="ouvert">
        <form v-if="edition" id="form-doc" class="grille-formulaire" @submit.prevent="enregistrer">
          <label class="champ pleine">Titre *<input v-model="form.titre" class="entree" required maxlength="200" /></label>
          <label class="champ">Type<select v-model="form.type" class="entree"><option v-for="(t, k) in TYPES" :key="k" :value="k">{{ t }}</option></select></label>
          <label class="champ">Référence<input v-model="form.reference" class="entree" maxlength="60" /></label>
          <label class="champ">Date<input v-model="form.date_document" class="entree" type="date" /></label>
          <label class="champ">Montant (GNF)<input v-model="form.montant_gnf" class="entree" type="number" min="0" /></label>
          <label class="champ pleine">Étiquettes<input v-model="form.tags" class="entree" maxlength="600" /></label>
          <label class="champ pleine">Description<textarea v-model="form.description" class="entree zone" maxlength="2000" rows="3"></textarea></label>
        </form>
        <template v-else>
          <div class="pastilles">
            <span class="pastille-etat neutre">{{ TYPES[ouvert.type] }}</span>
            <span v-if="ouvert.verrouille" class="pastille-etat alerte">Verrouillé</span>
            <span v-if="ouvert.epingle" class="pastille-etat succes">Épinglé</span>
            <span v-if="ouvert.archive" class="pastille-etat neutre">Archivé</span>
            <span v-if="ouvert.dans_corbeille" class="pastille-etat danger">Corbeille</span>
            <span v-if="ouvert.origine === 'trix'" class="pastille-etat neutre">Produit par TRIX</span>
          </div>
          <dl class="infos">
            <div><dt>Espace</dt><dd>{{ nomEspace(ouvert.space_id) }}</dd></div>
            <div v-if="ouvert.reference"><dt>Référence</dt><dd>{{ ouvert.reference }}</dd></div>
            <div><dt>Date</dt><dd>{{ dateFr(ouvert.date_document) }}</dd></div>
            <div v-if="ouvert.montant_gnf != null"><dt>Montant</dt><dd>{{ gnf(ouvert.montant_gnf) }}</dd></div>
            <div v-if="ouvert.entreprise"><dt>Client</dt><dd>{{ ouvert.entreprise }}</dd></div>
            <div v-if="ouvert.produit"><dt>Produit</dt><dd>{{ ouvert.produit }}</dd></div>
            <div v-if="ouvert.fichier_nom"><dt>Fichier</dt><dd>{{ ouvert.fichier_nom }} · {{ taille(ouvert.fichier_taille) }}</dd></div>
            <div><dt>Version</dt><dd>{{ ouvert.version }}</dd></div>
          </dl>
          <p v-if="ouvert.description" class="description">{{ ouvert.description }}</p>
          <div v-if="ouvert.tags.length" class="tags"><span v-for="t in ouvert.tags" :key="t">{{ t }}</span></div>
          <p v-if="ouvert.fichier_hash" class="empreinte" :title="ouvert.fichier_hash">Empreinte d'intégrité : {{ ouvert.fichier_hash.slice(0, 16) }}…</p>
          <template v-if="versions.length">
            <h4>Historique</h4>
            <ol class="versions">
              <li v-for="v in versions" :key="v.version">Version {{ v.version }} — {{ v.titre }}<span v-if="v.fichier_nom"> ({{ v.fichier_nom }})</span> · remplacée le {{ dateFr(v.modifie_le) }}</li>
            </ol>
          </template>
        </template>
      </template>

      <template v-if="ouvert" #actions>
        <template v-if="edition">
          <button type="button" class="btn btn-secondaire" @click="edition = false">Annuler</button>
          <button type="submit" form="form-doc" class="btn btn-primaire">Enregistrer</button>
        </template>
        <template v-else-if="ouvert.dans_corbeille">
          <button v-if="peutGerer" type="button" class="btn btn-primaire" @click="agir(ouvert, 'restaurer')"><HugeiconsIcon :icon="ArrowTurnBackwardIcon" :size="16" /> Restaurer</button>
        </template>
        <template v-else>
          <button v-if="peutGerer && !ouvert.verrouille" type="button" class="btn btn-fantome danger" @click="agir(ouvert, 'corbeille')"><HugeiconsIcon :icon="Delete02Icon" :size="16" /> Corbeille</button>
          <button v-if="peutModifier || peutGerer" type="button" class="btn btn-fantome" @click="agir(ouvert, ouvert.archive ? 'desarchiver' : 'archiver')"><HugeiconsIcon :icon="Archive02Icon" :size="16" /> {{ ouvert.archive ? "Désarchiver" : "Archiver" }}</button>
          <button v-if="peutGerer" type="button" class="btn btn-fantome" @click="agir(ouvert, ouvert.epingle ? 'desepingler' : 'epingler')"><HugeiconsIcon :icon="PinIcon" :size="16" /> {{ ouvert.epingle ? "Désépingler" : "Épingler" }}</button>
          <template v-if="peutModifier">
            <input ref="versionInput" type="file" hidden @change="nouvelleVersion" />
            <button v-if="ouvert.fichier_nom" type="button" class="btn btn-fantome" @click="versionInput?.click()"><HugeiconsIcon :icon="CloudUploadIcon" :size="16" /> Nouvelle version</button>
            <button type="button" class="btn btn-secondaire" @click="editer"><HugeiconsIcon :icon="PencilEdit02Icon" :size="16" /> Modifier</button>
          </template>
          <button v-if="ouvert.fichier_nom" type="button" class="btn btn-primaire" @click="telecharger(ouvert)"><HugeiconsIcon :icon="Download04Icon" :size="16" /> Télécharger</button>
        </template>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.cadre {
  max-width: 1100px;
}
.outils {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 10px;
  padding: 14px;
  margin-bottom: 14px;
}
.recherche {
  flex: 1 1 280px;
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 0 12px;
  min-height: 42px;
  border: 1px solid var(--bordure);
  border-radius: 12px;
  background: var(--blanc);
  color: var(--texte-discret);
  transition: border-color 0.2s, box-shadow 0.2s;
}
.recherche:focus-within {
  border-color: var(--primaire);
  box-shadow: var(--focus);
}
.recherche input {
  flex: 1;
  border: 0;
  outline: 0;
  background: transparent;
  font: inherit;
  color: var(--texte);
}
.petit {
  width: auto;
  flex: 0 0 auto;
}
.vues {
  display: inline-flex;
  flex-wrap: wrap;
  gap: 4px;
  margin-bottom: 14px;
  padding: 4px;
  border-radius: 12px;
  background: var(--surface);
}
.vues button {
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
.vues button.actif {
  background: var(--blanc);
  color: var(--primaire);
  box-shadow: 0 1px 4px rgb(15 23 42 / 0.08);
}
.liste {
  display: grid;
  grid-template-columns: minmax(0, 1fr); /* la colonne ne dépasse jamais l'écran */
  gap: 10px;
}
.ligne {
  display: flex;
  align-items: center;
  gap: 14px;
  padding: 12px 14px;
  border: 1px solid var(--bordure);
  border-radius: 14px;
  background: var(--blanc);
  cursor: pointer;
}
.ligne.epingle {
  border-color: color-mix(in srgb, var(--primaire) 40%, transparent);
  background: linear-gradient(90deg, color-mix(in srgb, var(--primaire) 5%, #fff), #fff 60%);
}
.icone {
  display: grid;
  flex-shrink: 0;
  place-items: center;
  width: 42px;
  height: 42px;
  border-radius: 12px;
  background: var(--degrade);
  color: #fff;
}
.icone[data-type="facture"],
.icone[data-type="recu"] {
  background: linear-gradient(135deg, #00b894, #008a17);
}
.icone[data-type="proforma"],
.icone[data-type="devis"],
.icone[data-type="proposition"] {
  background: linear-gradient(135deg, #f47230, #f2a600);
}
.icone[data-type="contrat"],
.icone[data-type="avoir"] {
  background: linear-gradient(135deg, #6a4ce2, #1d4ed8);
}
.principal {
  flex: 1;
  min-width: 0;
}
.principal h3 {
  display: flex;
  align-items: center;
  gap: 6px;
  margin: 0;
  font-size: 14.5px;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.pin {
  color: var(--primaire);
  flex-shrink: 0;
}
.principal p {
  margin: 2px 0 0;
  font-size: 12.5px;
  color: var(--texte-discret);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.type {
  font-weight: 600;
  color: var(--texte-doux);
}
.tags {
  display: flex;
  flex-wrap: wrap;
  gap: 4px;
  margin-top: 6px;
}
.tags span {
  padding: 1px 8px;
  border-radius: 999px;
  background: var(--surface);
  font-size: 11px;
  color: var(--texte-doux);
}
.meta {
  display: flex;
  flex-direction: column;
  align-items: flex-end;
  font-size: 12px;
  color: var(--texte-discret);
}
.meta strong {
  font-size: 13.5px;
  color: var(--texte);
}
.actions {
  display: flex;
  gap: 2px;
}
.favori {
  color: #f2a600;
}
.zone-depot {
  display: flex;
  flex-direction: column;
  align-items: center;
  gap: 6px;
  padding: 26px;
  border: 2px dashed var(--bordure);
  border-radius: 16px;
  color: var(--texte-discret);
  text-align: center;
  cursor: pointer;
  transition: border-color 0.2s, background 0.2s, transform 0.2s;
}
.zone-depot strong {
  color: var(--texte);
  font-size: 14px;
}
.zone-depot span {
  font-size: 12px;
}
.zone-depot.survol,
.zone-depot:hover {
  border-color: var(--primaire);
  background: color-mix(in srgb, var(--primaire) 5%, #fff);
}
.zone-depot.survol {
  transform: scale(1.01);
}
.zone-depot.rempli {
  border-style: solid;
  border-color: var(--primaire);
  color: var(--primaire);
}
.zone {
  min-height: auto;
  padding: 10px 12px;
  resize: vertical;
}
.pastilles {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  margin-bottom: 14px;
}
.infos {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(180px, 1fr));
  gap: 12px;
  margin: 0 0 14px;
}
.infos dt {
  font-size: 11.5px;
  color: var(--texte-discret);
}
.infos dd {
  margin: 2px 0 0;
  font-size: 13.5px;
  font-weight: 600;
}
.description {
  margin: 0 0 10px;
  font-size: 13.5px;
  color: var(--texte-doux);
}
.empreinte {
  margin: 12px 0 0;
  font-size: 11.5px;
  color: var(--texte-discret);
  font-family: ui-monospace, monospace;
}
h4 {
  margin: 16px 0 6px;
  font-size: 13.5px;
}
.versions {
  margin: 0;
  padding-left: 18px;
  font-size: 12.5px;
  color: var(--texte-doux);
}
.danger {
  color: var(--danger);
}
@media (max-width: 640px) {
  .meta {
    display: none;
  }
}
</style>
