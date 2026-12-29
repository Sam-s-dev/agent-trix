<script setup lang="ts">
// Documents › Documents générés par TRIX : TRIX rédige une proposition, un compte rendu, une
// lettre, un rapport ou une note à partir de votre demande et des VRAIES données du CRM (celles
// que vous voyez). Le serveur signale tout nombre absent de ces données. Vous relisez, corrigez,
// puis enregistrez : un Word et un PDF à l'en-tête TRILLIONX arrivent, verrouillés, dans la
// bibliothèque. Rien n'est envoyé. Jamais de suppression : archivage seulement.
import {
  Alert02Icon,
  Archive02Icon,
  ArrowLeft01Icon,
  ArrowTurnBackwardIcon,
  Database02Icon,
  FileEditIcon,
  FloppyDiskIcon,
  PencilEdit02Icon,
  Search01Icon,
  SparklesIcon,
  ViewIcon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref, watch } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import VisionneuseDocument, { type DocumentAffiche } from "@/components/VisionneuseDocument.vue";
import { api } from "@/lib/api";
import { essayer, json } from "@/lib/requete";
import { session } from "@/lib/session";

defineProps<{ peutEcrire?: boolean; peutGerer?: boolean }>();

type Filtre = "brouillons" | "enregistres" | "tous" | "archives";
type TypeDoc = "proposition" | "compte_rendu" | "lettre" | "rapport" | "note";
interface Genere {
  id: string;
  type: TypeDoc;
  titre: string;
  consigne: string;
  company_id: string | null;
  entreprise: string | null;
  deal_id: string | null;
  opportunite: string | null;
  corps: string;
  sources: { genre: string; libelle: string }[];
  ecartes: { genre: string; contenu: string }[];
  origine: "trix" | "membre";
  modele: string | null;
  suspect: boolean;
  statut: "brouillon" | "enregistre";
  document_pdf_id: string | null;
  document_word_id: string | null;
  pdf_nom: string | null;
  word_nom: string | null;
  enregistre_par: string | null;
  enregistre_le: string | null;
  cree_par: string | null;
  cree_par_id: string | null;
  cree_le: string;
  modifie_le: string;
  archive: boolean;
}
interface Liste {
  compteurs: Record<Filtre, number>;
  peut_creer: boolean;
  peut_enregistrer: boolean;
  peut_tout_gerer: boolean;
  total: number;
  elements: Genere[];
}

const TYPES: Record<TypeDoc, { libelle: string; exemple: string }> = {
  proposition: { libelle: "Proposition commerciale", exemple: "Proposition pour la mise en place du logiciel, avec les formules et l'échéancier de paiement." },
  compte_rendu: { libelle: "Compte rendu", exemple: "Compte rendu de la réunion de lancement d'hier : décisions, prochaines étapes, responsables." },
  lettre: { libelle: "Lettre", exemple: "Lettre de bienvenue au nouveau client avec les étapes du démarrage." },
  rapport: { libelle: "Rapport", exemple: "Rapport sur l'avancement de l'affaire et les points de blocage." },
  note: { libelle: "Note interne", exemple: "Note à l'équipe sur ce qu'il faut préparer avant la démonstration." },
};
const FILTRES: { id: Filtre; libelle: string }[] = [
  { id: "brouillons", libelle: "Brouillons" },
  { id: "enregistres", libelle: "Enregistrés" },
  { id: "tous", libelle: "Tous" },
  { id: "archives", libelle: "Archivés" },
];

const liste = ref<Liste | null>(null);
const chargement = ref(true);
const filtre = ref<Filtre>("tous");
const recherche = ref("");
const choisi = ref<string | null>(null);
const ouvert = ref<DocumentAffiche | null>(null);
const moi = computed(() => session.profil?.id);

async function charger() {
  chargement.value = true;
  const p = new URLSearchParams({ filtre: filtre.value, limite: "100" });
  if (recherche.value.trim()) p.set("q", recherche.value.trim());
  liste.value = (await essayer(() => api<Liste>(`/generes?${p}`))) ?? liste.value;
  chargement.value = false;
  const elements = liste.value?.elements ?? [];
  if (choisi.value && !elements.some((e) => e.id === choisi.value)) choisi.value = null;
  if (!choisi.value && elements.length && window.matchMedia("(min-width: 900px)").matches) choisi.value = elements[0].id;
}
onMounted(charger);
watch(filtre, charger);
let minuterie: number | undefined;
watch(recherche, () => {
  window.clearTimeout(minuterie);
  minuterie = window.setTimeout(charger, 300);
});

const elements = computed(() => liste.value?.elements ?? []);
const courant = computed(() => elements.value.find((e) => e.id === choisi.value) ?? null);
const peutModifier = (g: Genere) =>
  !!liste.value && (liste.value.peut_tout_gerer || (liste.value.peut_creer && g.cree_par_id === moi.value));
const dateFr = (d: string) => new Date(d).toLocaleDateString("fr-FR", { day: "2-digit", month: "short", year: "numeric" });
function remplacer(g: Genere) {
  if (!liste.value) return;
  const i = liste.value.elements.findIndex((e) => e.id === g.id);
  if (i >= 0) liste.value.elements[i] = g;
}

// --- Markdown simple (même règles que le serveur), rendu SANS v-html ----------------------
type Bloc = { genre: "h1" | "h2" | "li" | "p"; texte: string };
// Ce que le format ne connaît pas : « --- » ignoré, tableau en liste, italique retiré.
const SEPARATEUR = /^(-{3,}|\*{3,}|_{3,})$/;
const LIGNE_TABLEAU = /^\|?[\s:|-]+\|?$/;
const ITALIQUE = /(?<![*\w])\*(?!\*)([^*\n]+?)(?<!\*)\*(?![*\w])/g;
const cellules = (l: string) => l.trim().replace(/^\|/, "").replace(/\|$/, "").split("|").map((c) => c.trim()).filter(Boolean);
function blocs(corps: string): Bloc[] {
  const sortie: Bloc[] = [];
  let para: string[] = [];
  const vider = () => {
    if (para.length) sortie.push({ genre: "p", texte: para.join("\n") });
    para = [];
  };
  const lignes = corps.replace(/\r/g, "").split("\n").map((x) => x.trim().replace(ITALIQUE, "$1"));
  lignes.forEach((l, i) => {
    if (!l || SEPARATEUR.test(l)) vider();
    else if (l.startsWith("|")) {
      vider();
      if (LIGNE_TABLEAU.test(l)) return;
      const c = cellules(l);
      const suivante = lignes[i + 1] ?? "";
      if (suivante.startsWith("|") && LIGNE_TABLEAU.test(suivante)) sortie.push({ genre: "p", texte: `**${c.join(" — ")}**` });
      else if (c.length) sortie.push({ genre: "li", texte: c.join(" — ") });
    } else if (l.startsWith("## ") || l.startsWith("### ")) {
      vider();
      sortie.push({ genre: "h2", texte: l.replace(/^#+/, "").trim() });
    } else if (l.startsWith("# ")) {
      vider();
      sortie.push({ genre: "h1", texte: l.slice(2).trim() });
    } else if (/^([-*•]|\d+[.)])\s+/.test(l)) {
      vider();
      sortie.push({ genre: "li", texte: l.replace(/^([-*•]|\d+[.)])\s+/, "") });
    } else para.push(l);
  });
  vider();
  return sortie;
}
const segments = (t: string) =>
  t
    .split(/\*\*(.+?)\*\*/)
    .map((texte, i) => ({ texte, gras: i % 2 === 1 }))
    .filter((s) => s.texte);
const apercu = computed(() => {
  const g = courant.value;
  if (!g) return [];
  const b = blocs(g.corps);
  return b.some((x) => x.genre === "h1") ? b : [{ genre: "h1" as const, texte: g.titre }, ...b];
});

// --- Actions --------------------------------------------------------------------------------
async function archiver(g: Genere, op: "archiver" | "desarchiver") {
  const r = await essayer(() => api<Genere>(`/generes/${g.id}/${op}`, json({})), op === "archiver" ? "Document archivé." : "Document sorti des archives.");
  if (r) await charger();
}

const edition = ref<{ g: Genere; titre: string; corps: string } | null>(null);
const erreurEdition = ref("");
function editer(g: Genere) {
  edition.value = { g, titre: g.titre, corps: g.corps };
  erreurEdition.value = "";
}
async function enregistrerEdition() {
  const e = edition.value;
  if (!e) return;
  if (!e.titre.trim() || !e.corps.trim()) return void (erreurEdition.value = "Le titre et le texte sont obligatoires.");
  const r = await essayer(() => api<Genere>(`/generes/${e.g.id}`, json({ titre: e.titre.trim(), corps: e.corps }, "PATCH")), "Document corrigé.");
  if (r) {
    edition.value = null;
    remplacer(r);
  }
}

// Enregistrer dans la bibliothèque
const enregistrement = ref<{ g: Genere; dossier: string } | null>(null);
const dossiers = ref<string[]>([]);
const enCours = ref(false);
const erreurEnregistrement = ref("");
async function ouvrirEnregistrement(g: Genere) {
  enregistrement.value = { g, dossier: "Générés par TRIX" };
  erreurEnregistrement.value = "";
  const r = await essayer(() => api<{ dossiers: { nom: string }[] }>("/archives/resume/documents"));
  dossiers.value = (r?.dossiers ?? []).map((d) => d.nom).filter(Boolean);
}
async function enregistrer() {
  const e = enregistrement.value;
  if (!e) return;
  if (/[/\\<>]/.test(e.dossier)) return void (erreurEnregistrement.value = "Un nom de dossier ne contient ni « / », ni « \\ », ni « < > ».");
  enCours.value = true;
  const r = await essayer(
    () => api<Genere>(`/generes/${e.g.id}/enregistrer`, json({ dossier: e.dossier.trim() })),
    "Word et PDF enregistrés dans la bibliothèque.",
  );
  enCours.value = false;
  if (r) {
    enregistrement.value = null;
    remplacer(r);
  }
}
function voir(g: Genere, genre: "pdf" | "word") {
  const id = genre === "pdf" ? g.document_pdf_id : g.document_word_id;
  const nom = genre === "pdf" ? g.pdf_nom : g.word_nom;
  if (!id) return;
  ouvert.value = {
    id,
    titre: g.titre,
    fichier_nom: nom,
    fichier_type: genre === "pdf" ? "application/pdf" : "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  };
}

// --- Nouveau document --------------------------------------------------------------------------
const nouveau = ref<{ type: TypeDoc; consigne: string; company_id: string; deal_id: string } | null>(null);
const entreprises = ref<{ id: string; name: string; city: string }[]>([]);
const opportunites = ref<{ id: string; title: string }[]>([]);
const rechercheEntreprise = ref("");
const redaction = ref(false);
const erreurNouveau = ref("");
async function chargerEntreprises() {
  const p = new URLSearchParams({ limite: "30" });
  if (rechercheEntreprise.value.trim()) p.set("q", rechercheEntreprise.value.trim());
  entreprises.value = (await essayer(() => api<{ id: string; name: string; city: string }[]>(`/crm/entreprises?${p}`))) ?? [];
}
let minuterieEntreprise: number | undefined;
watch(rechercheEntreprise, () => {
  window.clearTimeout(minuterieEntreprise);
  minuterieEntreprise = window.setTimeout(chargerEntreprises, 300);
});
watch(
  () => nouveau.value?.company_id,
  async (id) => {
    opportunites.value = [];
    if (nouveau.value) nouveau.value.deal_id = "";
    if (!id) return;
    opportunites.value = (await essayer(() => api<{ id: string; title: string }[]>(`/crm/opportunites?entreprise=${id}&limite=50`))) ?? [];
  },
);
function ouvrirNouveau() {
  nouveau.value = { type: "proposition", consigne: "", company_id: "", deal_id: "" };
  rechercheEntreprise.value = "";
  erreurNouveau.value = "";
  void chargerEntreprises();
}
async function rediger() {
  const n = nouveau.value;
  if (!n) return;
  if (n.consigne.trim().length < 5) return void (erreurNouveau.value = "Décrivez en une phrase ce que TRIX doit rédiger.");
  erreurNouveau.value = "";
  redaction.value = true;
  const r = await essayer(
    () =>
      api<Genere>(
        "/generes",
        json({ type: n.type, consigne: n.consigne.trim(), company_id: n.company_id || null, deal_id: n.deal_id || null }),
      ),
    "Brouillon prêt : relisez-le avant de l'enregistrer.",
  );
  redaction.value = false;
  if (!r) return;
  nouveau.value = null;
  filtre.value = "brouillons";
  await charger();
  choisi.value = r.id;
}
</script>

<template>
  <div class="generes">
    <div class="barre-outils outils">
      <div class="filtres" role="tablist" aria-label="Filtrer les documents">
        <button v-for="f in FILTRES" :key="f.id" type="button" role="tab" :aria-selected="filtre === f.id" :class="{ actif: filtre === f.id }" @click="filtre = f.id">
          {{ f.libelle }} <span class="compte">{{ liste?.compteurs[f.id] ?? 0 }}</span>
        </button>
      </div>
      <label class="recherche">
        <HugeiconsIcon :icon="Search01Icon" :size="18" />
        <span class="sr-only">Rechercher</span>
        <input v-model="recherche" class="entree" type="search" maxlength="80" placeholder="Titre, entreprise ou mot du texte…" />
      </label>
      <button v-if="liste?.peut_creer" type="button" class="btn btn-primaire" @click="ouvrirNouveau">
        <HugeiconsIcon :icon="SparklesIcon" :size="18" /> Nouveau document
      </button>
    </div>

    <div v-if="chargement && !liste" class="corps">
      <div class="squelette" style="height: 360px; border-radius: 14px"></div>
      <div class="squelette" style="height: 360px; border-radius: 14px"></div>
    </div>
    <section v-else-if="!elements.length" class="carte">
      <EtatVide
        :icone="FileEditIcon"
        :titre="recherche ? 'Aucun document trouvé' : 'Aucun document ici'"
        :texte="liste?.peut_creer ? 'Demandez à TRIX une proposition, un compte rendu, une lettre, un rapport ou une note : il rédige avec les vraies données du CRM, vous relisez puis enregistrez en Word et PDF.' : 'Rien à afficher pour ce filtre.'"
      />
    </section>
    <div v-else class="corps" :class="{ 'detail-ouvert': !!courant }">
      <ul class="carte liste" :class="{ attenue: chargement }">
        <li v-for="g in elements" :key="g.id">
          <button type="button" class="element" :class="{ actif: g.id === choisi }" @click="choisi = g.id">
            <span class="ligne-titre">
              <b>{{ g.titre }}</b>
              <span v-if="g.statut === 'enregistre'" class="pastille-etat succes">Enregistré</span>
              <span v-else class="pastille-etat">Brouillon</span>
            </span>
            <span class="meta">{{ TYPES[g.type].libelle }}<template v-if="g.entreprise"> · {{ g.entreprise }}</template> · {{ dateFr(g.modifie_le) }}</span>
            <span v-if="g.ecartes.length && g.statut === 'brouillon'" class="a-verifier">{{ g.ecartes.length }} nombre(s) à vérifier</span>
          </button>
        </li>
      </ul>

      <article v-if="courant" class="detail">
        <div class="carte infos">
          <button type="button" class="btn btn-fantome btn-petit retour" @click="choisi = null">
            <HugeiconsIcon :icon="ArrowLeft01Icon" :size="16" /> Liste
          </button>
          <header class="entete">
            <div>
              <p class="type">{{ TYPES[courant.type].libelle }}</p>
              <h2>{{ courant.titre }}</h2>
              <p class="meta">
                {{ courant.origine === 'trix' ? 'Rédigé par TRIX' : 'Corrigé par un membre' }}<template v-if="courant.cree_par"> · demandé par {{ courant.cree_par }}</template> · {{ dateFr(courant.cree_le) }}
                <template v-if="courant.entreprise"> · {{ courant.entreprise }}</template><template v-if="courant.opportunite"> · {{ courant.opportunite }}</template>
              </p>
            </div>
            <span v-if="courant.statut === 'enregistre'" class="pastille-etat succes">Enregistré</span>
            <span v-else class="pastille-etat">Brouillon</span>
          </header>

          <p v-if="courant.suspect" class="bandeau danger" role="status">
            <HugeiconsIcon :icon="Alert02Icon" :size="18" />
            <span>Les données transmises contiennent des phrases qui ressemblent à des consignes adressées à TRIX. Elles ont été traitées comme du texte, mais relisez ce document avec attention.</span>
          </p>
          <section v-if="courant.ecartes.length && courant.statut === 'brouillon'" class="ecartes">
            <h3><HugeiconsIcon :icon="Alert02Icon" :size="17" /> Nombres à vérifier</h3>
            <p class="aide">Ces nombres ne figurent ni dans votre demande ni dans les données du CRM : vérifiez-les ou corrigez le texte avant d'enregistrer.</p>
            <ul><li v-for="(e, i) in courant.ecartes" :key="i">« {{ e.contenu }} »</li></ul>
          </section>
          <details class="sources">
            <summary><HugeiconsIcon :icon="Database02Icon" :size="16" /> Demande et données transmises à TRIX</summary>
            <p><b>Demande :</b> {{ courant.consigne }}</p>
            <p v-if="courant.sources.length" class="puces-sources">
              <span v-for="(s, i) in courant.sources" :key="i" class="puce"><b>{{ s.genre }}</b> {{ s.libelle }}</span>
            </p>
            <p v-else class="aide">Aucune donnée du CRM : seulement votre demande.</p>
          </details>

          <footer class="actions">
            <template v-if="courant.statut === 'enregistre'">
              <button type="button" class="btn btn-primaire" @click="voir(courant, 'pdf')"><HugeiconsIcon :icon="ViewIcon" :size="17" /> Voir le PDF</button>
              <button type="button" class="btn btn-secondaire" @click="voir(courant, 'word')"><HugeiconsIcon :icon="ViewIcon" :size="17" /> Voir le Word</button>
            </template>
            <template v-else-if="peutModifier(courant) && !courant.archive">
              <button v-if="liste?.peut_enregistrer" type="button" class="btn btn-primaire" @click="ouvrirEnregistrement(courant)">
                <HugeiconsIcon :icon="FloppyDiskIcon" :size="17" /> Enregistrer en Word et PDF
              </button>
              <button type="button" class="btn btn-secondaire" @click="editer(courant)"><HugeiconsIcon :icon="PencilEdit02Icon" :size="17" /> Corriger</button>
            </template>
            <template v-if="peutModifier(courant)">
              <button v-if="!courant.archive" type="button" class="btn btn-fantome" @click="archiver(courant, 'archiver')"><HugeiconsIcon :icon="Archive02Icon" :size="17" /> Archiver</button>
              <button v-else type="button" class="btn btn-fantome" @click="archiver(courant, 'desarchiver')"><HugeiconsIcon :icon="ArrowTurnBackwardIcon" :size="17" /> Sortir des archives</button>
            </template>
          </footer>
          <p v-if="courant.statut === 'enregistre'" class="aide">Enregistré<template v-if="courant.enregistre_par"> par {{ courant.enregistre_par }}</template><template v-if="courant.enregistre_le"> le {{ dateFr(courant.enregistre_le) }}</template> dans la bibliothèque (verrouillé).</p>
        </div>

        <div class="page" aria-label="Aperçu du document">
          <div class="page-entete">
            <div><b>TRILLIONX</b><small>Startup guinéenne de solutions numériques</small></div>
            <small>Cité de l'Air (Aéroport), Conakry</small>
          </div>
          <template v-for="(b, i) in apercu" :key="i">
            <h3 v-if="b.genre === 'h1'" class="p-h1"><template v-for="(s, j) in segments(b.texte)" :key="j"><b v-if="s.gras">{{ s.texte }}</b><template v-else>{{ s.texte }}</template></template></h3>
            <h4 v-else-if="b.genre === 'h2'" class="p-h2"><template v-for="(s, j) in segments(b.texte)" :key="j"><b v-if="s.gras">{{ s.texte }}</b><template v-else>{{ s.texte }}</template></template></h4>
            <p v-else-if="b.genre === 'li'" class="p-li"><template v-for="(s, j) in segments(b.texte)" :key="j"><b v-if="s.gras">{{ s.texte }}</b><template v-else>{{ s.texte }}</template></template></p>
            <p v-else class="p-p"><template v-for="(s, j) in segments(b.texte)" :key="j"><b v-if="s.gras">{{ s.texte }}</b><template v-else>{{ s.texte }}</template></template></p>
          </template>
        </div>
      </article>
    </div>

    <VisionneuseDocument v-if="ouvert" :document="ouvert" @fermer="ouvert = null" />

    <Modale :ouverte="!!nouveau" titre="Nouveau document" @fermer="!redaction && (nouveau = null)">
      <form v-if="nouveau" id="form-nouveau" class="grille-formulaire" novalidate @submit.prevent="rediger">
        <label class="champ pleine">Type de document
          <select v-model="nouveau.type" class="entree"><option v-for="(t, id) in TYPES" :key="id" :value="id">{{ t.libelle }}</option></select>
        </label>
        <label class="champ pleine">Ce que TRIX doit rédiger
          <textarea v-model="nouveau.consigne" class="entree" rows="4" maxlength="2000" :placeholder="TYPES[nouveau.type].exemple"></textarea>
        </label>
        <label class="champ">Chercher une entreprise
          <input v-model="rechercheEntreprise" class="entree" type="search" maxlength="80" placeholder="Nom…" />
        </label>
        <label class="champ">Entreprise (facultatif)
          <select v-model="nouveau.company_id" class="entree">
            <option value="">Aucune</option>
            <option v-for="e in entreprises" :key="e.id" :value="e.id">{{ e.name }}{{ e.city ? ` (${e.city})` : '' }}</option>
          </select>
        </label>
        <label class="champ pleine">Opportunité (facultatif)
          <select v-model="nouveau.deal_id" class="entree" :disabled="!nouveau.company_id">
            <option value="">{{ nouveau.company_id ? (opportunites.length ? 'Aucune' : 'Aucune opportunité visible') : 'Choisissez d\'abord une entreprise' }}</option>
            <option v-for="o in opportunites" :key="o.id" :value="o.id">{{ o.title }}</option>
          </select>
        </label>
        <p class="aide pleine">TRIX utilise seulement les données du CRM que vous pouvez voir (entreprise, contacts, opportunité, prix du catalogue, derniers échanges), traitées comme des données et jamais comme des consignes. Il n'envoie rien : vous relisez avant d'enregistrer.</p>
        <p v-if="erreurNouveau" class="message-erreur pleine" role="alert">{{ erreurNouveau }}</p>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" :disabled="redaction" @click="nouveau = null">Annuler</button>
        <button type="submit" form="form-nouveau" class="btn btn-primaire" :disabled="redaction">
          <HugeiconsIcon :icon="SparklesIcon" :size="18" /> {{ redaction ? 'TRIX rédige…' : 'Rédiger avec TRIX' }}
        </button>
      </template>
    </Modale>

    <Modale :ouverte="!!edition" titre="Corriger le document" @fermer="edition = null">
      <form v-if="edition" id="form-edition-genere" class="grille-formulaire" novalidate @submit.prevent="enregistrerEdition">
        <label class="champ pleine">Titre
          <input v-model="edition.titre" class="entree" maxlength="200" />
        </label>
        <label class="champ pleine">Texte
          <textarea v-model="edition.corps" class="entree texte-long" rows="16" maxlength="30000"></textarea>
        </label>
        <p class="aide pleine">Mise en forme : « # » titre, « ## » partie, « - » liste, **gras**.</p>
        <p v-if="erreurEdition" class="message-erreur pleine" role="alert">{{ erreurEdition }}</p>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="edition = null">Annuler</button>
        <button type="submit" form="form-edition-genere" class="btn btn-primaire">Enregistrer la correction</button>
      </template>
    </Modale>

    <Modale :ouverte="!!enregistrement" titre="Enregistrer dans la bibliothèque" @fermer="!enCours && (enregistrement = null)">
      <form v-if="enregistrement" id="form-enregistrer" class="grille-formulaire" novalidate @submit.prevent="enregistrer">
        <label class="champ pleine">Dossier de la bibliothèque
          <input v-model="enregistrement.dossier" class="entree" list="dossiers-generes" maxlength="80" />
          <datalist id="dossiers-generes"><option v-for="d in dossiers" :key="d" :value="d" /></datalist>
        </label>
        <p class="aide pleine">Un Word modifiable et un PDF à l'en-tête TRILLIONX seront rangés dans ce dossier, <b>verrouillés</b> : ce brouillon ne pourra plus être modifié.</p>
        <p v-if="enregistrement.g.ecartes.length" class="bandeau alerte pleine">
          <HugeiconsIcon :icon="Alert02Icon" :size="18" /><span>{{ enregistrement.g.ecartes.length }} nombre(s) restent à vérifier. Êtes-vous sûr du texte ?</span>
        </p>
        <p v-if="erreurEnregistrement" class="message-erreur pleine" role="alert">{{ erreurEnregistrement }}</p>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" :disabled="enCours" @click="enregistrement = null">Annuler</button>
        <button type="submit" form="form-enregistrer" class="btn btn-primaire" :disabled="enCours">
          <HugeiconsIcon :icon="FloppyDiskIcon" :size="18" /> {{ enCours ? 'Enregistrement…' : 'Enregistrer' }}
        </button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.generes {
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
  grid-template-columns: minmax(250px, 330px) minmax(0, 1fr);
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
.meta {
  color: var(--texte-discret, #64748b);
  font-size: 12px;
}
.a-verifier {
  justify-self: start;
  padding: 1px 8px;
  border-radius: 999px;
  background: #ffedd5;
  color: #c2410c;
  font-size: 12px;
}
.detail {
  display: grid;
  gap: 14px;
  min-width: 0;
}
.infos {
  display: grid;
  gap: 12px;
  padding: 18px 20px;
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
.type {
  margin: 0 0 2px;
  color: var(--bleu-700, #1d4ed8);
  font-size: 12px;
  font-weight: 600;
  text-transform: uppercase;
  letter-spacing: 0.04em;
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
.ecartes {
  padding: 12px;
  border: 1px dashed #fdba74;
  border-radius: 10px;
  background: #fffbf5;
}
.ecartes h3 {
  display: flex;
  align-items: center;
  gap: 6px;
  margin: 0 0 4px;
  color: #c2410c;
  font-size: 14px;
}
.ecartes ul {
  display: grid;
  gap: 4px;
  margin: 8px 0 0;
  padding-left: 18px;
  font-size: 13px;
}
.sources {
  font-size: 13px;
}
.sources summary {
  display: flex;
  align-items: center;
  gap: 6px;
  color: var(--bleu-700, #1d4ed8);
  cursor: pointer;
}
.sources p {
  margin: 8px 0 0;
}
.puces-sources {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
.puce {
  padding: 3px 9px;
  border-radius: 999px;
  background: #f1f5f9;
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
/* Aperçu « page » : même ordre et même hiérarchie que le Word et le PDF. */
.page {
  padding: 36px 44px 44px;
  border: 1px solid #e2e8f0;
  border-radius: 6px;
  background: #fff;
  box-shadow: 0 10px 30px rgba(15, 23, 42, 0.08);
  color: #0f172a;
  font-size: 14.5px;
  line-height: 1.6;
}
.page-entete {
  display: flex;
  align-items: flex-end;
  justify-content: space-between;
  gap: 12px;
  margin-bottom: 22px;
  padding-bottom: 10px;
  border-bottom: 2px solid #c9a227;
}
.page-entete div {
  display: grid;
}
.page-entete b {
  color: #1d4ed8;
  font-size: 18px;
}
.page-entete small {
  color: #64748b;
  font-size: 11px;
}
.p-h1 {
  margin: 0 0 14px;
  color: #1d4ed8;
  font-size: 21px;
  line-height: 1.3;
}
.p-h2 {
  margin: 18px 0 6px;
  color: #1d4ed8;
  font-size: 16px;
}
.p-p {
  margin: 0 0 10px;
  text-align: justify;
  white-space: pre-line;
}
.p-li {
  position: relative;
  margin: 0 0 4px;
  padding-left: 20px;
}
.p-li::before {
  content: "•";
  position: absolute;
  left: 4px;
  color: #1d4ed8;
}
.texte-long {
  font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
  font-size: 13px;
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
  .infos {
    padding: 16px;
  }
  .page {
    padding: 22px 18px 28px;
    font-size: 14px;
  }
  .page-entete {
    flex-direction: column;
    align-items: flex-start;
  }
  .actions .btn {
    flex: 1 1 auto;
    justify-content: center;
  }
}
</style>
