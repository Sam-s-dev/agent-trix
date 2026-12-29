<script setup lang="ts">
// Documents › Bibliothèque : les documents de l'entreprise rangés par dossier. On dépose des PDF,
// des Word, des images… (vrai type vérifié par le serveur, stockage privé) ; chaque document
// s'ouvre tel qu'il est (visionneuse fidèle) ; texte cherchable ; résumé par TRIX.
// Droits de la base : lecture (voir, chercher), limité (déposer, gérer ses documents),
// total (tout, corbeille). Jamais de suppression définitive.
import {
  Archive02Icon,
  ArrowTurnBackwardIcon,
  CloudUploadIcon,
  Delete02Icon,
  Download04Icon,
  Folder01Icon,
  FolderLibraryIcon,
  FolderTransferIcon,
  PencilEdit02Icon,
  Search01Icon,
  StarIcon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref, watch } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import VisionneuseDocument from "@/components/VisionneuseDocument.vue";
import { api } from "@/lib/api";
import { essayer, json } from "@/lib/requete";
import { session } from "@/lib/session";

const props = defineProps<{ peutEcrire: boolean; peutGerer: boolean }>();

interface Document {
  id: string;
  type: string;
  titre: string;
  dossier: string;
  fichier_nom: string | null;
  fichier_type: string | null;
  fichier_taille: number | null;
  favori: boolean;
  dans_corbeille: boolean;
  archive: boolean;
  verrouille: boolean;
  created_by: string | null;
  created_at: string;
  updated_at: string;
}
interface Resume {
  total: number;
  taille: number;
  dossiers: { nom: string; nombre: number }[];
  types: { pdf: number; word: number; image: number; autre: number; sans_fichier: number };
  corbeille: number;
  archives: number;
  peut_deposer: boolean;
  peut_tout_gerer: boolean;
}
// Sélection à gauche : tous, un dossier (« » = sans dossier), ou une vue spéciale.
type Choix = { vue: "actifs" | "favoris" | "archives" | "corbeille"; dossier: string | null };

const TYPES: Record<string, string> = {
  contrat: "Contrat",
  proposition: "Proposition commerciale",
  rapport: "Rapport",
  compte_rendu: "Compte rendu",
  document_client: "Document client",
  devis: "Devis",
  facture: "Facture",
  autre: "Autre",
};
const WORD = "application/vnd.openxmlformats-officedocument.wordprocessingml.document";

const resume = ref<Resume | null>(null);
const documents = ref<Document[]>([]);
const chargement = ref(true);
const choix = ref<Choix>({ vue: "actifs", dossier: null });
const recherche = ref("");
const ouvert = ref<Document | null>(null);
const moi = computed(() => session.profil?.id);

async function chargerResume() {
  resume.value = await essayer(() => api<Resume>("/archives/resume/documents"));
}
async function charger() {
  chargement.value = true;
  const p = new URLSearchParams({ espace: "documents", exact: "true", vue: choix.value.vue, limite: "200" });
  if (choix.value.dossier !== null) p.set("dossier", choix.value.dossier);
  if (recherche.value.trim()) p.set("q", recherche.value.trim());
  documents.value = (await essayer(() => api<Document[]>(`/archives?${p}`))) ?? [];
  chargement.value = false;
}
async function toutCharger() {
  await Promise.all([chargerResume(), charger()]);
}
onMounted(toutCharger);
watch(choix, charger, { deep: true });
let minuterie: number | undefined;
watch(recherche, () => {
  window.clearTimeout(minuterie);
  minuterie = window.setTimeout(charger, 300);
});
function choisir(c: Choix) {
  choix.value = c;
}
const estChoisi = (c: Choix) => choix.value.vue === c.vue && choix.value.dossier === c.dossier;
const valeurSelect = computed({
  get: () => `${choix.value.vue}|${choix.value.dossier ?? "*"}`,
  set: (v: string) => {
    const [vue, d] = v.split("|");
    choix.value = { vue: vue as Choix["vue"], dossier: d === "*" ? null : d };
  },
});
const titreVue = computed(() => {
  const c = choix.value;
  if (c.vue === "favoris") return "Mes favoris";
  if (c.vue === "archives") return "Archivés";
  if (c.vue === "corbeille") return "Corbeille";
  if (c.dossier === null) return "Tous les documents";
  return c.dossier || "Sans dossier";
});
const nomsDossiers = computed(() => (resume.value?.dossiers ?? []).map((d) => d.nom).filter(Boolean));

// --- Affichage -------------------------------------------------------------------------------
function genre(d: Document) {
  const t = d.fichier_type ?? "";
  if (t === "application/pdf") return "pdf";
  if (t === WORD) return "word";
  if (t.startsWith("image/")) return "image";
  if (!t) return "vide";
  return "autre";
}
const BADGES: Record<string, string> = { pdf: "PDF", word: "WORD", image: "IMAGE", autre: "FICHIER", vide: "FICHE" };
const taille = (o: number | null | undefined) =>
  o == null ? "" : o < 1024 * 1024 ? `${Math.max(1, Math.round(o / 1024))} Ko` : `${(o / 1024 / 1024).toFixed(1).replace(".", ",")} Mo`;
const dateFr = (d: string) => new Date(d).toLocaleDateString("fr-FR", { day: "2-digit", month: "short", year: "numeric" });
const peutModifier = (d: Document) => !d.verrouille && (props.peutGerer || (props.peutEcrire && d.created_by === moi.value));

// --- Actions ---------------------------------------------------------------------------------
async function operation(d: Document, op: "favori" | "corbeille" | "restaurer" | "archiver" | "desarchiver", message?: string) {
  const r = await essayer(() => api<Document>(`/archives/${d.id}/${op}`, json({})), message);
  if (!r) return;
  if (op === "favori") {
    const i = documents.value.findIndex((x) => x.id === d.id);
    if (i >= 0) documents.value[i] = r;
    if (choix.value.vue === "favoris" && !r.favori) documents.value.splice(i, 1);
  } else {
    await toutCharger();
  }
}
async function telecharger(d: Document) {
  const r = await essayer(() => api<{ url: string }>(`/archives/${d.id}/telecharger`));
  if (r) window.open(r.url, "_blank", "noopener");
}

// Renommer / déplacer
const edition = ref<{ doc: Document; mode: "renommer" | "deplacer"; valeur: string } | null>(null);
const erreurEdition = ref("");
function editer(d: Document, mode: "renommer" | "deplacer") {
  edition.value = { doc: d, mode, valeur: mode === "renommer" ? d.titre : d.dossier };
  erreurEdition.value = "";
}
async function enregistrerEdition() {
  const e = edition.value;
  if (!e) return;
  const v = e.valeur.trim();
  if (e.mode === "renommer" && !v) return void (erreurEdition.value = "Indiquez un nom.");
  if (e.mode === "deplacer" && /[/\\<>]/.test(v)) return void (erreurEdition.value = "Un nom de dossier ne contient ni « / », ni « \\ », ni « < > ».");
  const corps = e.mode === "renommer" ? { titre: v } : { dossier: v };
  const r = await essayer(() => api<Document>(`/archives/${e.doc.id}`, json(corps, "PATCH")), e.mode === "renommer" ? "Document renommé." : "Document déplacé.");
  if (r) {
    edition.value = null;
    await toutCharger();
  }
}

// --- Dépôt (plusieurs fichiers, glisser-déposer) ---------------------------------------------
const ACCEPTES = ".pdf,.docx,.png,.jpg,.jpeg,.webp,.txt,.csv,.xlsx,.pptx";
const MAX = 20 * 1024 * 1024;
const depot = ref<{ fichiers: { f: File; titre: string; etat: "attente" | "envoi" | "ok" | "erreur" }[]; dossier: string; type: string } | null>(null);
const envoi = ref(false);
const survol = ref(false);
function ouvrirDepot(fichiers: File[] = []) {
  depot.value = {
    fichiers: [],
    dossier: choix.value.vue === "actifs" && choix.value.dossier ? choix.value.dossier : "",
    type: "autre",
  };
  ajouter(fichiers);
}
function ajouter(fichiers: File[] | FileList | null | undefined) {
  if (!depot.value || !fichiers) return;
  for (const f of Array.from(fichiers)) {
    if (depot.value.fichiers.length >= 20) break;
    depot.value.fichiers.push({ f, titre: f.name.replace(/\.[^.]+$/, "").slice(0, 200), etat: f.size > MAX ? "erreur" : "attente" });
  }
}
function surDepot(e: DragEvent) {
  survol.value = false;
  if (!props.peutEcrire || !e.dataTransfer?.files.length) return;
  ouvrirDepot(Array.from(e.dataTransfer.files));
}
const erreurDepot = ref("");
async function envoyer() {
  const d = depot.value;
  if (!d) return;
  if (/[/\\<>]/.test(d.dossier)) return void (erreurDepot.value = "Un nom de dossier ne contient ni « / », ni « \\ », ni « < > ».");
  erreurDepot.value = "";
  envoi.value = true;
  let reussis = 0;
  for (const x of d.fichiers) {
    if (x.etat !== "attente") continue;
    x.etat = "envoi";
    const corps = new FormData();
    corps.set("espace", "documents");
    corps.set("titre", x.titre.trim() || x.f.name);
    corps.set("type", d.type);
    if (d.dossier.trim()) corps.set("dossier", d.dossier.trim());
    corps.set("fichier", x.f);
    const r = await essayer(() => api<Document>("/archives", { method: "POST", body: corps }));
    x.etat = r ? "ok" : "erreur";
    if (r) reussis++;
  }
  envoi.value = false;
  if (reussis) await toutCharger();
  if (d.fichiers.every((x) => x.etat === "ok")) depot.value = null;
}
const aEnvoyer = computed(() => depot.value?.fichiers.filter((x) => x.etat === "attente").length ?? 0);
</script>

<template>
  <div class="biblio" @dragover.prevent="survol = props.peutEcrire" @dragleave.self="survol = false" @drop.prevent="surDepot">
    <aside class="carte cote">
      <button type="button" class="ligne" :class="{ actif: estChoisi({ vue: 'actifs', dossier: null }) }" @click="choisir({ vue: 'actifs', dossier: null })">
        <HugeiconsIcon :icon="FolderLibraryIcon" :size="18" /><span>Tous les documents</span><b>{{ resume?.total ?? '' }}</b>
      </button>
      <p class="sous-titre">Dossiers</p>
      <button v-for="d in resume?.dossiers ?? []" :key="d.nom" type="button" class="ligne" :class="{ actif: estChoisi({ vue: 'actifs', dossier: d.nom }) }" @click="choisir({ vue: 'actifs', dossier: d.nom })">
        <HugeiconsIcon :icon="Folder01Icon" :size="18" /><span :class="{ discret: !d.nom }">{{ d.nom || 'Sans dossier' }}</span><b>{{ d.nombre }}</b>
      </button>
      <p v-if="!resume?.dossiers.length" class="vide">Aucun dossier pour l'instant.</p>
      <p class="sous-titre">Autres vues</p>
      <button type="button" class="ligne" :class="{ actif: estChoisi({ vue: 'favoris', dossier: null }) }" @click="choisir({ vue: 'favoris', dossier: null })">
        <HugeiconsIcon :icon="StarIcon" :size="18" /><span>Mes favoris</span>
      </button>
      <button type="button" class="ligne" :class="{ actif: estChoisi({ vue: 'archives', dossier: null }) }" @click="choisir({ vue: 'archives', dossier: null })">
        <HugeiconsIcon :icon="Archive02Icon" :size="18" /><span>Archivés</span><b>{{ resume?.archives || '' }}</b>
      </button>
      <button v-if="props.peutGerer" type="button" class="ligne" :class="{ actif: estChoisi({ vue: 'corbeille', dossier: null }) }" @click="choisir({ vue: 'corbeille', dossier: null })">
        <HugeiconsIcon :icon="Delete02Icon" :size="18" /><span>Corbeille</span><b>{{ resume?.corbeille || '' }}</b>
      </button>
      <p v-if="resume" class="volume">{{ resume.total }} document(s) · {{ taille(resume.taille) || '0 Ko' }}<br />{{ resume.types.pdf }} PDF · {{ resume.types.word }} Word · {{ resume.types.image }} image(s)</p>
    </aside>

    <section class="principal">
      <div class="barre-outils outils">
        <select v-model="valeurSelect" class="entree choix-mobile" aria-label="Dossier">
          <option value="actifs|*">Tous les documents</option>
          <option v-for="d in resume?.dossiers ?? []" :key="d.nom" :value="`actifs|${d.nom}`">{{ d.nom || 'Sans dossier' }} ({{ d.nombre }})</option>
          <option value="favoris|*">Mes favoris</option>
          <option value="archives|*">Archivés</option>
          <option v-if="props.peutGerer" value="corbeille|*">Corbeille</option>
        </select>
        <label class="recherche">
          <HugeiconsIcon :icon="Search01Icon" :size="18" />
          <span class="sr-only">Rechercher</span>
          <input v-model="recherche" class="entree" type="search" maxlength="120" placeholder="Titre ou mot contenu dans le document…" />
        </label>
        <button v-if="props.peutEcrire" type="button" class="btn btn-primaire" @click="ouvrirDepot()">
          <HugeiconsIcon :icon="CloudUploadIcon" :size="18" /> Déposer
        </button>
      </div>

      <h2 class="titre-vue">{{ titreVue }} <small v-if="!chargement">{{ documents.length }} document(s)</small></h2>

      <div v-if="chargement && !documents.length" class="grille">
        <div v-for="i in 6" :key="i" class="squelette" style="height: 132px; border-radius: 14px"></div>
      </div>
      <section v-else-if="!documents.length" class="carte">
        <EtatVide
          :icone="FolderLibraryIcon"
          :titre="recherche ? 'Aucun document trouvé' : choix.vue === 'corbeille' ? 'La corbeille est vide' : 'Aucun document ici'"
          :texte="props.peutEcrire && choix.vue === 'actifs' ? 'Déposez des PDF, des Word ou des images : glissez-les sur cette page ou utilisez « Déposer ».' : 'Rien à afficher pour cette vue.'"
        />
      </section>
      <ul v-else class="grille" :class="{ attenue: chargement }">
        <li v-for="d in documents" :key="d.id" class="carte doc">
          <button type="button" class="ouvrir" :aria-label="`Ouvrir ${d.titre}`" @click="ouvert = d">
            <span class="badge" :class="genre(d)">{{ BADGES[genre(d)] }}</span>
            <span class="nom">{{ d.titre }}</span>
            <span class="meta">{{ d.dossier || 'Sans dossier' }}</span>
            <span class="meta">{{ taille(d.fichier_taille) }}<template v-if="d.fichier_taille"> · </template>{{ dateFr(d.updated_at) }}</span>
          </button>
          <div class="actions">
            <button type="button" class="btn btn-fantome btn-icone" :class="{ etoile: d.favori }" :aria-label="d.favori ? 'Retirer des favoris' : 'Ajouter aux favoris'" :aria-pressed="d.favori" @click="operation(d, 'favori')"><HugeiconsIcon :icon="StarIcon" :size="17" /></button>
            <button v-if="d.fichier_nom" type="button" class="btn btn-fantome btn-icone" aria-label="Télécharger" @click="telecharger(d)"><HugeiconsIcon :icon="Download04Icon" :size="17" /></button>
            <template v-if="!d.dans_corbeille && peutModifier(d)">
              <button type="button" class="btn btn-fantome btn-icone" aria-label="Renommer" @click="editer(d, 'renommer')"><HugeiconsIcon :icon="PencilEdit02Icon" :size="17" /></button>
              <button type="button" class="btn btn-fantome btn-icone" aria-label="Déplacer dans un dossier" @click="editer(d, 'deplacer')"><HugeiconsIcon :icon="FolderTransferIcon" :size="17" /></button>
              <button v-if="!d.archive" type="button" class="btn btn-fantome btn-icone" aria-label="Archiver" @click="operation(d, 'archiver', 'Document archivé.')"><HugeiconsIcon :icon="Archive02Icon" :size="17" /></button>
              <button v-else type="button" class="btn btn-fantome btn-icone" aria-label="Sortir des archives" @click="operation(d, 'desarchiver', 'Document sorti des archives.')"><HugeiconsIcon :icon="ArrowTurnBackwardIcon" :size="17" /></button>
            </template>
            <button v-if="props.peutGerer && !d.dans_corbeille && !d.verrouille" type="button" class="btn btn-fantome btn-icone" aria-label="Mettre à la corbeille" @click="operation(d, 'corbeille', 'Document mis à la corbeille (restaurable).')"><HugeiconsIcon :icon="Delete02Icon" :size="17" /></button>
            <button v-if="props.peutGerer && d.dans_corbeille" type="button" class="btn btn-secondaire btn-petit" @click="operation(d, 'restaurer', 'Document restauré.')"><HugeiconsIcon :icon="ArrowTurnBackwardIcon" :size="16" /> Restaurer</button>
          </div>
        </li>
      </ul>
    </section>

    <div v-if="survol" class="depot-survol" aria-hidden="true">
      <HugeiconsIcon :icon="CloudUploadIcon" :size="40" />
      <p>Déposez les fichiers pour les ajouter à la bibliothèque</p>
    </div>

    <VisionneuseDocument v-if="ouvert" :document="ouvert" @fermer="ouvert = null" />

    <Modale :ouverte="!!depot" titre="Déposer des documents" @fermer="!envoi && (depot = null)">
      <template v-if="depot">
        <label class="zone-fichiers">
          <HugeiconsIcon :icon="CloudUploadIcon" :size="28" />
          <span>Choisir des fichiers ou les glisser ici</span>
          <small>PDF, Word (.docx), images, Excel, PowerPoint, texte · 20 Mo par fichier · 20 fichiers au plus</small>
          <input type="file" multiple :accept="ACCEPTES" hidden @change="ajouter(($event.target as HTMLInputElement).files)" />
        </label>
        <ul v-if="depot.fichiers.length" class="a-envoyer">
          <li v-for="(x, i) in depot.fichiers" :key="i" :class="x.etat">
            <input v-model="x.titre" class="entree" maxlength="200" :aria-label="`Titre de ${x.f.name}`" :disabled="x.etat !== 'attente'" />
            <small>{{ x.f.name }} · {{ taille(x.f.size) }}</small>
            <span class="etat">{{ x.etat === 'ok' ? 'Déposé' : x.etat === 'envoi' ? 'Envoi…' : x.etat === 'erreur' ? (x.f.size > MAX ? 'Trop lourd' : 'Refusé') : '' }}</span>
          </li>
        </ul>
        <div class="grille-formulaire">
          <label class="champ">Dossier
            <input v-model="depot.dossier" class="entree" list="dossiers-biblio" maxlength="80" placeholder="Sans dossier" />
            <datalist id="dossiers-biblio"><option v-for="n in nomsDossiers" :key="n" :value="n" /></datalist>
          </label>
          <label class="champ">Type
            <select v-model="depot.type" class="entree"><option v-for="(lib, id) in TYPES" :key="id" :value="id">{{ lib }}</option></select>
          </label>
        </div>
        <p class="aide">Le serveur vérifie le vrai type de chaque fichier. Le texte des PDF et des Word devient cherchable.</p>
        <p v-if="erreurDepot" class="erreur-form" role="alert">{{ erreurDepot }}</p>
      </template>
      <template #actions>
        <button type="button" class="btn btn-secondaire" :disabled="envoi" @click="depot = null">Fermer</button>
        <button type="button" class="btn btn-primaire" :disabled="envoi || !aEnvoyer" @click="envoyer">Déposer {{ aEnvoyer ? `(${aEnvoyer})` : '' }}</button>
      </template>
    </Modale>

    <Modale :ouverte="!!edition" :titre="edition?.mode === 'renommer' ? 'Renommer le document' : 'Déplacer dans un dossier'" @fermer="edition = null">
      <form v-if="edition" id="form-edition-biblio" class="grille-formulaire" novalidate @submit.prevent="enregistrerEdition">
        <label class="champ pleine">{{ edition.mode === 'renommer' ? 'Nom du document' : 'Dossier (vide = sans dossier)' }}
          <input v-model="edition.valeur" class="entree" :maxlength="edition.mode === 'renommer' ? 200 : 80" :list="edition.mode === 'deplacer' ? 'dossiers-biblio-2' : undefined" />
          <datalist id="dossiers-biblio-2"><option v-for="n in nomsDossiers" :key="n" :value="n" /></datalist>
        </label>
        <p v-if="edition.mode === 'deplacer'" class="aide pleine">Choisissez un dossier existant ou tapez un nouveau nom pour le créer.</p>
        <p v-if="erreurEdition" class="erreur-form pleine" role="alert">{{ erreurEdition }}</p>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="edition = null">Annuler</button>
        <button type="submit" form="form-edition-biblio" class="btn btn-primaire">Enregistrer</button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.biblio {
  position: relative;
  display: grid;
  grid-template-columns: 250px minmax(0, 1fr);
  align-items: start;
  gap: 16px;
  max-width: 1180px;
}
.cote {
  position: sticky;
  top: 12px;
  display: grid;
  gap: 2px;
  padding: 12px;
}
.ligne {
  display: flex;
  align-items: center;
  gap: 10px;
  width: 100%;
  padding: 8px 10px;
  border: 0;
  border-radius: 10px;
  background: none;
  color: var(--texte, #0f172a);
  font: inherit;
  font-size: 14px;
  text-align: left;
  cursor: pointer;
}
.ligne span {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.ligne b {
  color: var(--texte-discret);
  font-size: 12px;
  font-weight: 600;
}
.ligne:hover {
  background: #f1f5f9;
}
.ligne.actif {
  background: #eff6ff;
  color: #1d4ed8;
  font-weight: 600;
}
.discret {
  color: var(--texte-doux);
  font-style: italic;
}
.sous-titre {
  margin: 12px 10px 4px;
  color: var(--texte-discret);
  font-size: 12px;
  font-weight: 600;
  letter-spacing: 0.04em;
  text-transform: uppercase;
}
.vide,
.volume {
  margin: 4px 10px;
  color: var(--texte-discret);
  font-size: 12px;
}
.volume {
  margin-top: 14px;
  padding-top: 10px;
  border-top: 1px solid #eef2f7;
  line-height: 1.6;
}
.principal {
  min-width: 0;
}
.outils {
  flex-wrap: wrap;
  margin-bottom: 10px;
}
.outils .recherche {
  flex: 1 1 260px;
}
.choix-mobile {
  display: none;
}
.sr-only {
  position: absolute;
  width: 1px;
  height: 1px;
  overflow: hidden;
  clip: rect(0 0 0 0);
  white-space: nowrap;
}
.titre-vue {
  margin: 4px 0 12px;
  font-size: 18px;
}
.titre-vue small {
  margin-left: 6px;
  color: var(--texte-discret);
  font-size: 13px;
  font-weight: 500;
}
.grille {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(220px, 1fr));
  gap: 12px;
  margin: 0;
  padding: 0;
  list-style: none;
}
.attenue {
  opacity: 0.55;
}
.doc {
  display: flex;
  flex-direction: column;
  min-width: 0;
  padding: 0;
  overflow: hidden;
}
.ouvrir {
  display: grid;
  flex: 1;
  align-content: start;
  gap: 4px;
  padding: 14px 14px 8px;
  border: 0;
  background: none;
  color: inherit;
  font: inherit;
  text-align: left;
  cursor: pointer;
}
.ouvrir:hover .nom {
  color: #1d4ed8;
}
.badge {
  justify-self: start;
  margin-bottom: 4px;
  padding: 2px 8px;
  border-radius: 6px;
  background: #e2e8f0;
  color: #334155;
  font-size: 11px;
  font-weight: 700;
  letter-spacing: 0.04em;
}
.badge.pdf {
  background: #fee2e2;
  color: #b91c1c;
}
.badge.word {
  background: #dbeafe;
  color: #1d4ed8;
}
.badge.image {
  background: #dcfce7;
  color: #15803d;
}
.nom {
  font-weight: 600;
  line-height: 1.3;
  overflow-wrap: anywhere;
}
.meta {
  color: var(--texte-doux);
  font-size: 12px;
}
.actions {
  display: flex;
  flex-wrap: wrap;
  gap: 2px;
  padding: 4px 8px 8px;
  border-top: 1px solid #f1f5f9;
}
.etoile {
  color: #d97706;
}
.depot-survol {
  position: fixed;
  inset: 0;
  z-index: 70;
  display: grid;
  place-content: center;
  justify-items: center;
  gap: 10px;
  border: 3px dashed #3b82f6;
  background: rgb(239 246 255 / 92%);
  color: #1d4ed8;
  font-weight: 600;
  pointer-events: none;
}
.zone-fichiers {
  display: grid;
  justify-items: center;
  gap: 4px;
  margin-bottom: 12px;
  padding: 18px;
  border: 2px dashed #bfdbfe;
  border-radius: 14px;
  background: #f8fafc;
  color: #1d4ed8;
  text-align: center;
  cursor: pointer;
}
.zone-fichiers small {
  color: var(--texte-discret);
}
.a-envoyer {
  display: grid;
  gap: 8px;
  max-height: 260px;
  margin: 0 0 12px;
  padding: 0;
  overflow: auto;
  list-style: none;
}
.a-envoyer li {
  display: grid;
  grid-template-columns: 1fr auto;
  gap: 2px 8px;
}
.a-envoyer small {
  color: var(--texte-discret);
  font-size: 12px;
}
.a-envoyer .etat {
  grid-row: 1;
  grid-column: 2;
  align-self: center;
  font-size: 12px;
  font-weight: 600;
}
.a-envoyer .ok .etat {
  color: #15803d;
}
.a-envoyer .erreur .etat {
  color: #b91c1c;
}
.aide {
  color: var(--texte-discret);
  font-size: 13px;
}
@media (max-width: 860px) {
  .biblio {
    grid-template-columns: 1fr;
  }
  .cote {
    display: none;
  }
  .choix-mobile {
    display: block;
    flex: 1 1 100%;
  }
  .grille {
    grid-template-columns: repeat(auto-fill, minmax(160px, 1fr));
  }
}
</style>
