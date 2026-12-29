<script setup lang="ts">
// Documents › Résumés : TRIX résume un document de la bibliothèque (brouillon), le serveur
// vérifie chaque chiffre contre le document (un chiffre absent est écarté et montré à part),
// puis un membre relit, corrige et valide. Un résumé devient « périmé » si le fichier change.
// Droits de la base : lecture (voir), limité (créer, gérer ses résumés), total (tout).
// Jamais de suppression : archivage seulement.
import {
  Alert02Icon,
  Archive02Icon,
  ArrowLeft01Icon,
  ArrowTurnBackwardIcon,
  Calendar03Icon,
  CheckmarkCircle02Icon,
  Money03Icon,
  PencilEdit02Icon,
  RefreshIcon,
  Search01Icon,
  SparklesIcon,
  Task01Icon,
  ViewIcon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref, watch } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import VisionneuseDocument from "@/components/VisionneuseDocument.vue";
import { api } from "@/lib/api";
import { essayer, json } from "@/lib/requete";
import { session } from "@/lib/session";

defineProps<{ peutEcrire?: boolean; peutGerer?: boolean }>();

type Filtre = "a_relire" | "valides" | "perimes" | "tous" | "archives";
interface Resume {
  id: string;
  document_id: string;
  titre: string;
  dossier: string;
  fichier_nom: string | null;
  fichier_type: string | null;
  resume: string;
  points_cles: string[];
  dates: { date: string; objet: string }[];
  montants: { montant: string; objet: string }[];
  actions: string[];
  ecartes: { genre: string; contenu: string }[];
  origine: "trix" | "membre";
  modele: string | null;
  texte_tronque: boolean;
  suspect: boolean;
  statut: "brouillon" | "valide";
  perime: boolean;
  document_supprime: boolean;
  valide_par: string | null;
  valide_le: string | null;
  cree_par: string | null;
  cree_par_id: string | null;
  cree_le: string;
  modifie_le: string;
  archive: boolean;
}
interface Liste {
  compteurs: Record<Filtre, number>;
  peut_creer: boolean;
  peut_tout_gerer: boolean;
  total: number;
  elements: Resume[];
}
interface DocBiblio {
  id: string;
  titre: string;
  dossier: string;
  fichier_nom: string | null;
  fichier_type: string | null;
}

const FILTRES: { id: Filtre; libelle: string }[] = [
  { id: "a_relire", libelle: "À relire" },
  { id: "valides", libelle: "Validés" },
  { id: "perimes", libelle: "Périmés" },
  { id: "tous", libelle: "Tous" },
  { id: "archives", libelle: "Archivés" },
];

const liste = ref<Liste | null>(null);
const chargement = ref(true);
const filtre = ref<Filtre>("tous");
const recherche = ref("");
const choisi = ref<string | null>(null);
const ouvert = ref<DocBiblio | null>(null);
const moi = computed(() => session.profil?.id);

async function charger() {
  chargement.value = true;
  const p = new URLSearchParams({ filtre: filtre.value, limite: "100" });
  if (recherche.value.trim()) p.set("q", recherche.value.trim());
  liste.value = (await essayer(() => api<Liste>(`/resumes?${p}`))) ?? liste.value;
  chargement.value = false;
  const elements = liste.value?.elements ?? [];
  if (choisi.value && !elements.some((e) => e.id === choisi.value)) choisi.value = null;
  if (!choisi.value && elements.length && window.matchMedia("(min-width: 900px)").matches) {
    choisi.value = elements[0].id;
  }
}
onMounted(async () => {
  await charger();
  // Par défaut : les résumés à relire s'il y en a.
  if (liste.value?.compteurs.a_relire) {
    filtre.value = "a_relire";
  }
});
watch(filtre, charger);
let minuterie: number | undefined;
watch(recherche, () => {
  window.clearTimeout(minuterie);
  minuterie = window.setTimeout(charger, 300);
});

const elements = computed(() => liste.value?.elements ?? []);
const courant = computed(() => elements.value.find((e) => e.id === choisi.value) ?? null);
const peutModifier = (r: Resume) =>
  !!liste.value && (liste.value.peut_tout_gerer || (liste.value.peut_creer && r.cree_par_id === moi.value));
const dateFr = (d: string) =>
  new Date(d).toLocaleDateString("fr-FR", { day: "2-digit", month: "short", year: "numeric" });
const extrait = (t: string) => (t.length > 140 ? `${t.slice(0, 140).trimEnd()}…` : t);

function remplacer(r: Resume) {
  if (!liste.value) return;
  const i = liste.value.elements.findIndex((e) => e.id === r.id);
  if (i >= 0) liste.value.elements[i] = r;
}

// --- Actions sur un résumé ---------------------------------------------------------------------
async function operation(r: Resume, op: "valider" | "a_relire" | "archiver" | "desarchiver", message: string) {
  const res = await essayer(() => api<Resume>(`/resumes/${r.id}/${op}`, json({})), message);
  if (!res) return;
  if (op === "archiver" || op === "desarchiver") await charger();
  else remplacer(res);
}

// Correction
const correction = ref<{ r: Resume; resume: string; points: string; actions: string; valider: boolean } | null>(null);
const erreurCorrection = ref("");
function corriger(r: Resume) {
  correction.value = {
    r,
    resume: r.resume,
    points: r.points_cles.join("\n"),
    actions: r.actions.join("\n"),
    valider: false,
  };
  erreurCorrection.value = "";
}
const lignes = (t: string) =>
  t
    .split("\n")
    .map((l) => l.trim())
    .filter(Boolean);
async function enregistrerCorrection() {
  const c = correction.value;
  if (!c) return;
  const points = lignes(c.points);
  const actions = lignes(c.actions);
  if (!c.resume.trim()) return void (erreurCorrection.value = "Le résumé ne peut pas être vide.");
  if (points.length > 12 || actions.length > 12) return void (erreurCorrection.value = "12 lignes au plus par liste.");
  if ([...points, ...actions].some((l) => l.length > 300)) return void (erreurCorrection.value = "300 caractères au plus par ligne.");
  const res = await essayer(
    () =>
      api<Resume>(
        `/resumes/${c.r.id}`,
        json({ resume: c.resume.trim(), points_cles: points, actions, valider: c.valider }, "PATCH"),
      ),
    c.valider ? "Résumé corrigé et validé." : "Résumé corrigé : il reste à relire.",
  );
  if (res) {
    correction.value = null;
    remplacer(res);
  }
}

// --- Nouveau résumé (ou refaire un résumé périmé) ------------------------------------------------
const nouveau = ref(false);
const rechercheDoc = ref("");
const docs = ref<DocBiblio[]>([]);
const docChoisi = ref<string | null>(null);
const enCours = ref(false);
async function chargerDocs() {
  const p = new URLSearchParams({ espace: "documents", exact: "true", limite: "50" });
  if (rechercheDoc.value.trim()) p.set("q", rechercheDoc.value.trim());
  docs.value = ((await essayer(() => api<DocBiblio[]>(`/archives?${p}`))) ?? []).filter((d) => d.fichier_nom);
}
let minuterieDoc: number | undefined;
watch(rechercheDoc, () => {
  window.clearTimeout(minuterieDoc);
  minuterieDoc = window.setTimeout(chargerDocs, 300);
});
function ouvrirNouveau() {
  nouveau.value = true;
  docChoisi.value = null;
  rechercheDoc.value = "";
  void chargerDocs();
}
async function resumer(documentId: string) {
  enCours.value = true;
  const res = await essayer(
    () => api<Resume>("/resumes", json({ document_id: documentId })),
    "Résumé prêt : relisez-le avant de le valider.",
  );
  enCours.value = false;
  if (!res) return;
  nouveau.value = false;
  filtre.value = "a_relire";
  await charger();
  choisi.value = res.id;
}
</script>

<template>
  <div class="resumes">
    <div class="barre-outils outils">
      <div class="filtres" role="tablist" aria-label="Filtrer les résumés">
        <button v-for="f in FILTRES" :key="f.id" type="button" role="tab" :aria-selected="filtre === f.id" :class="{ actif: filtre === f.id, alerte: f.id === 'perimes' && liste?.compteurs.perimes }" @click="filtre = f.id">
          {{ f.libelle }} <span class="compte">{{ liste?.compteurs[f.id] ?? 0 }}</span>
        </button>
      </div>
      <label class="recherche">
        <HugeiconsIcon :icon="Search01Icon" :size="18" />
        <span class="sr-only">Rechercher</span>
        <input v-model="recherche" class="entree" type="search" maxlength="80" placeholder="Document ou mot du résumé…" />
      </label>
      <button v-if="liste?.peut_creer" type="button" class="btn btn-primaire" @click="ouvrirNouveau">
        <HugeiconsIcon :icon="SparklesIcon" :size="18" /> Nouveau résumé
      </button>
    </div>

    <div v-if="chargement && !liste" class="corps">
      <div class="squelette" style="height: 360px; border-radius: 14px"></div>
      <div class="squelette" style="height: 360px; border-radius: 14px"></div>
    </div>
    <section v-else-if="!elements.length" class="carte">
      <EtatVide
        :icone="SparklesIcon"
        :titre="recherche ? 'Aucun résumé trouvé' : 'Aucun résumé ici'"
        :texte="liste?.peut_creer ? 'Choisissez un document de la bibliothèque : TRIX le résume, vérifie les chiffres, puis vous relisez et validez.' : 'Rien à afficher pour ce filtre.'"
      />
    </section>
    <div v-else class="corps" :class="{ 'detail-ouvert': !!courant }">
      <ul class="carte liste" :class="{ attenue: chargement }">
        <li v-for="r in elements" :key="r.id">
          <button type="button" class="element" :class="{ actif: r.id === choisi }" @click="choisi = r.id">
            <span class="ligne-titre">
              <b>{{ r.titre }}</b>
              <span v-if="r.perime" class="pastille-etat alerte">Périmé</span>
              <span v-else-if="r.statut === 'valide'" class="pastille-etat succes">Validé</span>
              <span v-else class="pastille-etat">À relire</span>
            </span>
            <span class="extrait">{{ extrait(r.resume) }}</span>
            <span class="meta">{{ r.dossier || 'Sans dossier' }} · {{ dateFr(r.modifie_le) }}<template v-if="r.ecartes.length"> · {{ r.ecartes.length }} élément(s) écarté(s)</template></span>
          </button>
        </li>
      </ul>

      <article v-if="courant" class="carte detail">
        <button type="button" class="btn btn-fantome btn-petit retour" @click="choisi = null">
          <HugeiconsIcon :icon="ArrowLeft01Icon" :size="16" /> Liste
        </button>
        <header class="entete">
          <div>
            <h2>{{ courant.titre }}</h2>
            <p class="meta">
              {{ courant.dossier || 'Sans dossier' }} · {{ courant.origine === 'trix' ? 'Rédigé par TRIX' : 'Corrigé par un membre' }}<template v-if="courant.cree_par"> · demandé par {{ courant.cree_par }}</template> · {{ dateFr(courant.cree_le) }}
            </p>
          </div>
          <span v-if="courant.statut === 'valide'" class="pastille-etat succes">Validé<template v-if="courant.valide_par"> par {{ courant.valide_par }}</template></span>
          <span v-else class="pastille-etat">À relire</span>
        </header>

        <p v-if="courant.perime" class="bandeau alerte" role="status">
          <HugeiconsIcon :icon="Alert02Icon" :size="18" />
          <span>Le fichier du document a changé depuis ce résumé : il peut ne plus être à jour.</span>
        </p>
        <p v-if="courant.document_supprime" class="bandeau alerte" role="status">
          <HugeiconsIcon :icon="Alert02Icon" :size="18" /><span>Le document est dans la corbeille.</span>
        </p>
        <p v-if="courant.suspect" class="bandeau danger" role="status">
          <HugeiconsIcon :icon="Alert02Icon" :size="18" />
          <span>Ce document contient des phrases qui ressemblent à des consignes adressées à TRIX. Elles ont été traitées comme du texte, mais relisez ce résumé avec attention.</span>
        </p>
        <p v-if="courant.texte_tronque" class="bandeau" role="status">
          <HugeiconsIcon :icon="Alert02Icon" :size="18" /><span>Document long : seul son début a été résumé.</span>
        </p>

        <p class="texte-resume">{{ courant.resume }}</p>

        <section v-if="courant.points_cles.length" class="bloc">
          <h3><HugeiconsIcon :icon="CheckmarkCircle02Icon" :size="17" /> Points clés</h3>
          <ul class="puces"><li v-for="(p, i) in courant.points_cles" :key="i">{{ p }}</li></ul>
        </section>
        <div class="deux">
          <section v-if="courant.dates.length" class="bloc">
            <h3><HugeiconsIcon :icon="Calendar03Icon" :size="17" /> Dates</h3>
            <dl class="paires"><template v-for="(d, i) in courant.dates" :key="i"><dt>{{ d.date }}</dt><dd>{{ d.objet || '—' }}</dd></template></dl>
          </section>
          <section v-if="courant.montants.length" class="bloc">
            <h3><HugeiconsIcon :icon="Money03Icon" :size="17" /> Montants</h3>
            <dl class="paires"><template v-for="(m, i) in courant.montants" :key="i"><dt>{{ m.montant }}</dt><dd>{{ m.objet || '—' }}</dd></template></dl>
          </section>
        </div>
        <section v-if="courant.actions.length" class="bloc">
          <h3><HugeiconsIcon :icon="Task01Icon" :size="17" /> Actions à prévoir</h3>
          <ul class="puces"><li v-for="(a, i) in courant.actions" :key="i">{{ a }}</li></ul>
        </section>
        <section v-if="courant.ecartes.length" class="bloc ecartes">
          <h3><HugeiconsIcon :icon="Alert02Icon" :size="17" /> Vérification des chiffres</h3>
          <p class="aide">Ces éléments citent un nombre qui ne figure pas dans le document : TRIX les a retirés (ou signalés) pour ne rien inventer. Vérifiez dans le document.</p>
          <ul><li v-for="(e, i) in courant.ecartes" :key="i"><small>{{ e.genre }}</small> {{ e.contenu }}</li></ul>
        </section>

        <footer class="actions">
          <button v-if="courant.fichier_nom" type="button" class="btn btn-secondaire" @click="ouvert = { id: courant.document_id, titre: courant.titre, dossier: courant.dossier, fichier_nom: courant.fichier_nom, fichier_type: courant.fichier_type }">
            <HugeiconsIcon :icon="ViewIcon" :size="17" /> Voir le document
          </button>
          <template v-if="peutModifier(courant) && !courant.archive">
            <button v-if="courant.statut === 'brouillon'" type="button" class="btn btn-primaire" @click="operation(courant, 'valider', 'Résumé validé.')">
              <HugeiconsIcon :icon="CheckmarkCircle02Icon" :size="17" /> Valider
            </button>
            <button type="button" class="btn btn-secondaire" @click="corriger(courant)">
              <HugeiconsIcon :icon="PencilEdit02Icon" :size="17" /> Corriger
            </button>
            <button v-if="courant.statut === 'valide'" type="button" class="btn btn-fantome" @click="operation(courant, 'a_relire', 'Résumé remis à relire.')">Remettre à relire</button>
          </template>
          <button v-if="courant.perime && liste?.peut_creer && !courant.document_supprime" type="button" class="btn btn-secondaire" :disabled="enCours" @click="resumer(courant.document_id)">
            <HugeiconsIcon :icon="RefreshIcon" :size="17" /> {{ enCours ? 'TRIX résume…' : 'Refaire le résumé' }}
          </button>
          <template v-if="peutModifier(courant)">
            <button v-if="!courant.archive" type="button" class="btn btn-fantome" @click="operation(courant, 'archiver', 'Résumé archivé.')">
              <HugeiconsIcon :icon="Archive02Icon" :size="17" /> Archiver
            </button>
            <button v-else type="button" class="btn btn-fantome" @click="operation(courant, 'desarchiver', 'Résumé sorti des archives.')">
              <HugeiconsIcon :icon="ArrowTurnBackwardIcon" :size="17" /> Sortir des archives
            </button>
          </template>
        </footer>
        <p class="aide pied">{{ courant.modele ? `Modèle : ${courant.modele}. ` : '' }}Résumé produit à partir du texte du document uniquement ; il n'engage l'entreprise qu'une fois validé.</p>
      </article>
    </div>

    <VisionneuseDocument v-if="ouvert" :document="ouvert" @fermer="ouvert = null" />

    <Modale :ouverte="nouveau" titre="Nouveau résumé" @fermer="!enCours && (nouveau = false)">
      <label class="recherche pleine">
        <HugeiconsIcon :icon="Search01Icon" :size="18" />
        <span class="sr-only">Chercher un document</span>
        <input v-model="rechercheDoc" class="entree" type="search" maxlength="120" placeholder="Chercher un document de la bibliothèque…" />
      </label>
      <ul class="choix-docs" role="listbox" aria-label="Documents">
        <li v-for="d in docs" :key="d.id">
          <button type="button" role="option" :aria-selected="docChoisi === d.id" :class="{ actif: docChoisi === d.id }" @click="docChoisi = d.id">
            <b>{{ d.titre }}</b><small>{{ d.dossier || 'Sans dossier' }} · {{ d.fichier_nom }}</small>
          </button>
        </li>
        <li v-if="!docs.length" class="vide">Aucun document avec fichier. Déposez-en dans la Bibliothèque.</li>
      </ul>
      <p class="aide">TRIX lit le texte du document comme une donnée (jamais comme une consigne), sans aucun outil. Le serveur vérifie ensuite chaque chiffre : tout nombre absent du document est écarté. Le résumé reste un brouillon jusqu'à votre validation.</p>
      <template #actions>
        <button type="button" class="btn btn-secondaire" :disabled="enCours" @click="nouveau = false">Annuler</button>
        <button type="button" class="btn btn-primaire" :disabled="enCours || !docChoisi" @click="docChoisi && resumer(docChoisi)">
          <HugeiconsIcon :icon="SparklesIcon" :size="18" /> {{ enCours ? 'TRIX résume…' : 'Résumer avec TRIX' }}
        </button>
      </template>
    </Modale>

    <Modale :ouverte="!!correction" titre="Corriger le résumé" @fermer="correction = null">
      <form v-if="correction" id="form-correction" class="grille-formulaire" novalidate @submit.prevent="enregistrerCorrection">
        <label class="champ pleine">Résumé
          <textarea v-model="correction.resume" class="entree" rows="7" maxlength="8000"></textarea>
        </label>
        <label class="champ pleine">Points clés (un par ligne)
          <textarea v-model="correction.points" class="entree" rows="4"></textarea>
        </label>
        <label class="champ pleine">Actions à prévoir (une par ligne)
          <textarea v-model="correction.actions" class="entree" rows="3"></textarea>
        </label>
        <label class="case pleine"><input v-model="correction.valider" type="checkbox" /> Valider en même temps</label>
        <p class="aide pleine">Les dates et les montants restent ceux vérifiés dans le document.</p>
        <p v-if="erreurCorrection" class="message-erreur pleine" role="alert">{{ erreurCorrection }}</p>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="correction = null">Annuler</button>
        <button type="submit" form="form-correction" class="btn btn-primaire">Enregistrer</button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.resumes {
  display: grid;
  gap: 14px;
  max-width: 1180px;
}
.outils {
  flex-wrap: wrap;
  gap: 10px;
}
.filtres {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
.filtres button {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 7px 12px;
  border: 1px solid var(--bordure, #e2e8f0);
  border-radius: 999px;
  background: #fff;
  color: var(--texte-doux);
  font: inherit;
  font-size: 14px;
  cursor: pointer;
}
.filtres button.actif {
  border-color: var(--bleu-600, #2563eb);
  background: var(--bleu-50);
  color: var(--bleu-700, #1d4ed8);
  font-weight: 600;
}
.compte {
  min-width: 22px;
  padding: 1px 7px;
  border-radius: 999px;
  background: #f1f5f9;
  font-size: 12px;
  text-align: center;
}
.filtres .alerte .compte {
  background: #ffedd5;
  color: #c2410c;
}
.recherche {
  flex: 1 1 220px;
}
.sr-only {
  position: absolute;
  width: 1px;
  height: 1px;
  overflow: hidden;
  clip: rect(0 0 0 0);
  white-space: nowrap;
}
.corps {
  display: grid;
  grid-template-columns: minmax(260px, 360px) minmax(0, 1fr);
  align-items: start;
  gap: 14px;
}
.liste {
  display: grid;
  gap: 2px;
  margin: 0;
  padding: 8px;
  list-style: none;
  max-height: calc(100vh - 220px);
  overflow-y: auto;
  transition: opacity 0.2s;
}
.attenue {
  opacity: 0.6;
}
.element {
  display: grid;
  gap: 4px;
  width: 100%;
  padding: 10px 12px;
  border: 0;
  border-radius: 10px;
  background: none;
  color: var(--texte, #0f172a);
  font: inherit;
  text-align: left;
  cursor: pointer;
}
.element:hover {
  background: #f8fafc;
}
.element.actif {
  background: var(--bleu-50);
  box-shadow: inset 3px 0 0 var(--bleu-600, #2563eb);
}
.ligne-titre {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 8px;
}
.ligne-titre b {
  min-width: 0;
  overflow-wrap: anywhere;
  font-size: 14px;
}
.extrait {
  color: var(--texte-doux);
  font-size: 13px;
  line-height: 1.4;
}
.meta {
  color: var(--texte-discret, #64748b);
  font-size: 12px;
}
.detail {
  display: grid;
  gap: 14px;
  padding: 20px;
}
.retour {
  display: none;
  justify-self: start;
}
.entete {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 12px;
}
.entete h2 {
  margin: 0 0 4px;
  font-size: 19px;
  overflow-wrap: anywhere;
}
.entete .meta {
  margin: 0;
}
.bandeau {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  margin: 0;
  padding: 10px 12px;
  border-radius: 10px;
  background: var(--bleu-50);
  color: var(--bleu-700, #1d4ed8);
  font-size: 13px;
}
.bandeau.alerte {
  background: var(--alerte-fond, #fff7ed);
  color: var(--alerte, #c2410c);
}
.bandeau.danger {
  background: var(--danger-fond, #fef2f2);
  color: var(--danger, #b91c1c);
}
.texte-resume {
  margin: 0;
  font-size: 15px;
  line-height: 1.6;
  white-space: pre-line;
}
.bloc h3 {
  display: flex;
  align-items: center;
  gap: 6px;
  margin: 0 0 8px;
  color: var(--bleu-700, #1d4ed8);
  font-size: 14px;
}
.puces {
  display: grid;
  gap: 4px;
  margin: 0;
  padding-left: 20px;
  font-size: 14px;
  line-height: 1.5;
}
.deux {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(220px, 1fr));
  gap: 14px;
}
.deux:empty {
  display: none;
}
.paires {
  display: grid;
  grid-template-columns: auto 1fr;
  gap: 6px 12px;
  margin: 0;
  font-size: 14px;
}
.paires dt {
  font-weight: 600;
  white-space: nowrap;
}
.paires dd {
  margin: 0;
  color: var(--texte-doux);
}
.ecartes {
  padding: 12px;
  border: 1px dashed #fdba74;
  border-radius: 10px;
  background: #fffbf5;
}
.ecartes h3 {
  color: #c2410c;
}
.ecartes ul {
  display: grid;
  gap: 4px;
  margin: 8px 0 0;
  padding: 0;
  list-style: none;
  font-size: 13px;
}
.ecartes small {
  margin-right: 6px;
  padding: 1px 6px;
  border-radius: 6px;
  background: #ffedd5;
  color: #9a3412;
}
.aide {
  margin: 0;
  color: var(--texte-discret, #64748b);
  font-size: 13px;
}
.actions {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  padding-top: 12px;
  border-top: 1px solid #eef2f7;
}
.pied {
  font-size: 12px;
}
.choix-docs {
  display: grid;
  gap: 4px;
  max-height: 300px;
  margin: 10px 0;
  padding: 0;
  overflow-y: auto;
  list-style: none;
}
.choix-docs button {
  display: grid;
  gap: 2px;
  width: 100%;
  padding: 9px 12px;
  border: 1px solid var(--bordure, #e2e8f0);
  border-radius: 10px;
  background: #fff;
  font: inherit;
  text-align: left;
  cursor: pointer;
}
.choix-docs button.actif {
  border-color: var(--bleu-600, #2563eb);
  background: var(--bleu-50);
}
.choix-docs small {
  color: var(--texte-discret, #64748b);
}
.choix-docs .vide {
  padding: 12px;
  color: var(--texte-discret, #64748b);
  font-size: 14px;
}
.case {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 14px;
}
.pleine {
  grid-column: 1 / -1;
}
@media (max-width: 899px) {
  .corps {
    grid-template-columns: 1fr;
  }
  .liste {
    max-height: none;
  }
  .corps.detail-ouvert .liste {
    display: none;
  }
  .retour {
    display: inline-flex;
  }
  .detail {
    padding: 16px;
  }
  .actions .btn {
    flex: 1 1 auto;
    justify-content: center;
  }
}
</style>
