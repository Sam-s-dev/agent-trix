<script setup lang="ts">
// Prospection › Score des prospects : un score sur 100 calculé par la base sur des faits réels
// (profil, grille BANT, engagement des 90 derniers jours, fraîcheur du dernier échange), chaque
// point expliqué ; chaud / tiède / froid selon des seuils réglables ; prospects en baisse par
// rapport à il y a 14 jours ; action conseillée. Un commercial ne voit que ses prospects.
import {
  ArrowDown02Icon,
  ArrowUp02Icon,
  FireIcon,
  RefreshIcon,
  Search01Icon,
  Settings02Icon,
  SnowIcon,
  SparklesIcon,
  Target02Icon,
  TemperatureIcon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref, watch } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api } from "@/lib/api";
import { demanderATrix } from "@/lib/assistant";
import { laDate } from "@/lib/format";
import { essayer, json } from "@/lib/requete";

type Temperature = "chaud" | "tiede" | "froid";
type Filtre = "tous" | Temperature | "en_baisse";
type Famille = "profil" | "bant" | "engagement" | "fraicheur";
type Action = "creer_opportunite" | "qualifier" | "rappeler" | "relancer" | "completer" | "consentement" | "suivre" | "aucune";
interface Fait {
  groupe: Famille;
  ok: boolean;
  libelle: string;
  points: number;
}
interface Prospect {
  id: string;
  nom: string;
  poste: string;
  entreprise: string | null;
  email: string | null;
  telephone: string | null;
  whatsapp: string | null;
  ville: string;
  consentement: string;
  qualification: string | null;
  responsable: string | null;
  score: number;
  score_avant: number | null;
  variation: number | null;
  temperature: Temperature;
  derniere_activite: string | null;
  jours_sans_contact: number;
  echanges_90j: number;
  opportunite_ouverte: boolean;
  composantes: Record<Famille, number>;
  faits: Fait[];
  action: Action;
  recontacter_le: string | null;
}
interface Reglages {
  poids_profil: number;
  poids_bant: number;
  poids_engagement: number;
  poids_fraicheur: number;
  seuil_chaud: number;
  seuil_tiede: number;
  fraicheur_jours: number;
  baisse_points: number;
}
interface Scores {
  reglages: Reglages & { modifie_le: string; modifie_par: string | null; peut_regler: boolean };
  compteurs: {
    total: number;
    chaud: number;
    tiede: number;
    froid: number;
    en_baisse: number;
    en_hausse: number;
    chauds_sans_opportunite: number;
    score_moyen: number | null;
    score_moyen_avant: number | null;
  };
  moyennes: Record<Famille, number | null>;
  repartition: { de: number; a: number; nombre: number }[];
  par_responsable: { id: string; nom: string | null; prospects: number; score_moyen: number; chauds: number; en_baisse: number }[];
  total: number;
  elements: Prospect[];
}

const TEMPERATURES: Record<Temperature, { libelle: string; couleur: string; fond: string; icone: typeof FireIcon }> = {
  chaud: { libelle: "Chauds", couleur: "#1d4ed8", fond: "#dbeafe", icone: FireIcon },
  tiede: { libelle: "Tièdes", couleur: "#3b82f6", fond: "#eff6ff", icone: TemperatureIcon },
  froid: { libelle: "Froids", couleur: "#94a3b8", fond: "#f1f5f9", icone: SnowIcon },
};
const LISTE_TEMP = Object.keys(TEMPERATURES) as Temperature[];
const FAMILLES: Record<Famille, string> = {
  profil: "Profil",
  bant: "Grille BANT",
  engagement: "Engagement",
  fraicheur: "Fraîcheur",
};
const LISTE_FAM = Object.keys(FAMILLES) as Famille[];
const ACTIONS: Record<Action, string> = {
  creer_opportunite: "Créer l'opportunité",
  qualifier: "Qualifier (BANT)",
  rappeler: "Rappeler : date atteinte",
  relancer: "Relancer",
  completer: "Compléter les coordonnées",
  consentement: "Demander le consentement",
  suivre: "Suivre",
  aucune: "Aucune : non qualifié",
};
const TRIS = [
  { id: "score", libelle: "Meilleur score" },
  { id: "variation", libelle: "Plus forte baisse" },
  { id: "fraicheur", libelle: "Sans contact depuis longtemps" },
  { id: "nom", libelle: "Nom" },
];

const filtre = ref<Filtre>("tous");
const tri = ref("score");
const responsable = ref("");
const recherche = ref("");
const donnees = ref<Scores | null>(null);
const elements = ref<Prospect[]>([]);
const chargement = ref(true);
const ouvert = ref<string | null>(null);

function parametres(decalage: number) {
  const p = new URLSearchParams({ temperature: filtre.value, tri: tri.value, limite: "50", decalage: String(decalage) });
  if (responsable.value) p.set("responsable", responsable.value);
  if (recherche.value.trim()) p.set("q", recherche.value.trim());
  return p;
}
async function charger() {
  chargement.value = true;
  const r = await essayer(() => api<Scores>(`/prospection/scores?${parametres(0)}`));
  if (r) {
    donnees.value = r;
    elements.value = r.elements;
  }
  chargement.value = false;
}
async function voirPlus() {
  const r = await essayer(() => api<Scores>(`/prospection/scores?${parametres(elements.value.length)}`));
  if (r) elements.value = [...elements.value, ...r.elements];
}
onMounted(charger);
watch([filtre, tri, responsable], charger);
let minuterie: number | undefined;
watch(recherche, () => {
  window.clearTimeout(minuterie);
  minuterie = window.setTimeout(charger, 350);
});
function choisir(f: Filtre) {
  filtre.value = filtre.value === f ? "tous" : f;
}

// --- Affichage -------------------------------------------------------------------------------
const poids = (f: Famille) => (donnees.value ? donnees.value.reglages[`poids_${f}`] : 0);
const maxRepartition = computed(() => Math.max(1, ...(donnees.value?.repartition ?? []).map((b) => b.nombre)));
function couleurTranche(de: number) {
  const r = donnees.value?.reglages;
  if (!r) return "#cbd5e1";
  if (de >= r.seuil_chaud) return TEMPERATURES.chaud.couleur;
  if (de + 9 >= r.seuil_tiede) return de >= r.seuil_tiede ? TEMPERATURES.tiede.couleur : "#93c5fd";
  return "#cbd5e1";
}
const variationMoyenne = computed(() => {
  const c = donnees.value?.compteurs;
  if (!c || c.score_moyen == null || c.score_moyen_avant == null) return null;
  return c.score_moyen - c.score_moyen_avant;
});
const faibleFamille = computed(() => {
  const d = donnees.value;
  if (!d || !d.compteurs.total) return null;
  let pire: Famille | null = null;
  let taux = 2;
  for (const f of LISTE_FAM) {
    const p = poids(f);
    const m = d.moyennes[f];
    if (!p || m == null) continue;
    if (m / p < taux) {
      taux = m / p;
      pire = f;
    }
  }
  return pire ? { famille: pire, taux: Math.round(taux * 100) } : null;
});
const faits = (p: Prospect, f: Famille) => p.faits.filter((x) => x.groupe === f);
const pts = (n: number) => (Number.isInteger(n) ? String(n) : n.toFixed(1).replace(".", ","));
function contact(p: Prospect) {
  return [p.poste, p.entreprise, p.ville].filter(Boolean).join(" · ");
}
function depuis(p: Prospect) {
  if (!p.derniere_activite) return `aucun échange (créé il y a ${p.jours_sans_contact} j)`;
  return p.jours_sans_contact === 0 ? "échange aujourd'hui" : `dernier échange il y a ${p.jours_sans_contact} j`;
}

// --- TRIX ------------------------------------------------------------------------------------
function resumeProspect(p: Prospect) {
  return (
    `${p.nom} (${contact(p) || "sans fonction ni entreprise"}) : score ${p.score}/100, ${TEMPERATURES[p.temperature].libelle.toLowerCase().replace(/s$/, "")}` +
    (p.variation != null ? `, ${p.variation >= 0 ? "+" : ""}${p.variation} en 14 jours` : "") +
    ` ; ${p.faits.map((f) => `${f.libelle} (${pts(f.points)} pts)`).join(" ; ")} ; action conseillée : ${ACTIONS[p.action]}`
  );
}
function preparer(p: Prospect) {
  demanderATrix(
    `Voici un prospect et le détail de son score :\n- ${resumeProspect(p)}\n\n` +
      "Propose-moi la prochaine action concrète avec ce prospect et prépare le message ou le script d'appel correspondant, sans rien envoyer. " +
      (p.consentement !== "oui" ? "Il n'a pas donné son consentement : ne propose pas d'envoi marketing. " : "") +
      "Base-toi uniquement sur ces informations.",
  );
}
function analyseTrix() {
  const d = donnees.value;
  if (!d) return;
  const c = d.compteurs;
  const lignes = [
    `${c.total} prospects : ${c.chaud} chauds, ${c.tiede} tièdes, ${c.froid} froids`,
    `Score moyen : ${c.score_moyen ?? "—"}/100` + (variationMoyenne.value != null ? ` (${variationMoyenne.value >= 0 ? "+" : ""}${variationMoyenne.value} en 14 jours)` : ""),
    `${c.en_baisse} en baisse, ${c.en_hausse} en hausse ; ${c.chauds_sans_opportunite} chaud(s) sans opportunité`,
    ...LISTE_FAM.map((f) => `${FAMILLES[f]} : ${pts(d.moyennes[f] ?? 0)} points en moyenne sur ${poids(f)}`),
    ...elements.value.slice(0, 15).map(resumeProspect),
  ];
  demanderATrix(
    `Voici le score de nos prospects :\n${lignes.map((l) => `- ${l}`).join("\n")}\n\n` +
      "Dis-moi sur quels prospects concentrer l'effort cette semaine, dans quel ordre, et ce qui fait le plus baisser les scores. Base-toi uniquement sur ces chiffres.",
  );
}

// --- Réglages --------------------------------------------------------------------------------
const modale = ref(false);
const form = ref<Reglages>({ poids_profil: 25, poids_bant: 35, poids_engagement: 25, poids_fraicheur: 15, seuil_chaud: 70, seuil_tiede: 40, fraicheur_jours: 60, baisse_points: 10 });
const erreurForm = ref("");
const enCours = ref(false);
const sommePoids = computed(() => LISTE_FAM.reduce((s, f) => s + (Number(form.value[`poids_${f}`]) || 0), 0));
function ouvrirReglages() {
  const r = donnees.value?.reglages;
  if (!r) return;
  form.value = {
    poids_profil: r.poids_profil,
    poids_bant: r.poids_bant,
    poids_engagement: r.poids_engagement,
    poids_fraicheur: r.poids_fraicheur,
    seuil_chaud: r.seuil_chaud,
    seuil_tiede: r.seuil_tiede,
    fraicheur_jours: r.fraicheur_jours,
    baisse_points: r.baisse_points,
  };
  erreurForm.value = "";
  modale.value = true;
}
async function enregistrer() {
  const f = form.value;
  if (Object.values(f).some((v) => !Number.isInteger(Number(v)))) return void (erreurForm.value = "Indiquez des nombres entiers.");
  if (sommePoids.value !== 100) return void (erreurForm.value = `Les quatre poids doivent faire 100 au total (actuellement ${sommePoids.value}).`);
  if (Number(f.seuil_tiede) >= Number(f.seuil_chaud)) return void (erreurForm.value = "Le seuil « tiède » doit être inférieur au seuil « chaud ».");
  if (f.fraicheur_jours < 14 || f.fraicheur_jours > 365) return void (erreurForm.value = "Le délai de refroidissement va de 14 à 365 jours.");
  enCours.value = true;
  const r = await essayer(() => api("/prospection/scores/reglages", json(f, "PUT")), "Réglages du score enregistrés.");
  enCours.value = false;
  if (r) {
    modale.value = false;
    await charger();
  }
}
</script>

<template>
  <div class="score">
    <div class="barre-outils filtres">
      <label class="recherche">
        <HugeiconsIcon :icon="Search01Icon" :size="18" />
        <span class="sr-only">Rechercher</span>
        <input v-model="recherche" class="entree" type="search" placeholder="Nom, entreprise, e-mail, téléphone…" maxlength="80" />
      </label>
      <select v-model="filtre" class="entree" aria-label="Température">
        <option value="tous">Tous les prospects</option>
        <option value="chaud">Chauds</option>
        <option value="tiede">Tièdes</option>
        <option value="froid">Froids</option>
        <option value="en_baisse">En baisse</option>
      </select>
      <select v-model="tri" class="entree" aria-label="Tri">
        <option v-for="t in TRIS" :key="t.id" :value="t.id">{{ t.libelle }}</option>
      </select>
      <select v-if="(donnees?.par_responsable.length ?? 0) > 1 || responsable" v-model="responsable" class="entree" aria-label="Responsable">
        <option value="">Toute l'équipe</option>
        <option v-for="r in donnees?.par_responsable ?? []" :key="r.id" :value="r.id">{{ r.nom }}</option>
      </select>
      <span class="espace"></span>
      <button v-if="donnees?.compteurs.total" type="button" class="btn btn-secondaire" @click="analyseTrix">
        <HugeiconsIcon :icon="SparklesIcon" :size="18" /> Analyse avec TRIX
      </button>
      <button v-if="donnees?.reglages.peut_regler" type="button" class="btn btn-fantome" aria-label="Réglages du score" title="Réglages du score" @click="ouvrirReglages">
        <HugeiconsIcon :icon="Settings02Icon" :size="18" />
      </button>
      <button type="button" class="btn btn-fantome" :disabled="chargement" aria-label="Actualiser" @click="charger">
        <HugeiconsIcon :icon="RefreshIcon" :size="18" />
      </button>
    </div>

    <div v-if="chargement && !donnees" class="squelettes">
      <div v-for="i in 3" :key="i" class="squelette" style="height: 110px; border-radius: 16px"></div>
    </div>

    <section v-else-if="donnees && !donnees.compteurs.total && !recherche && !responsable" class="carte">
      <EtatVide :icone="Target02Icon" titre="Aucun prospect à noter" texte="Ajoutez ou importez des prospects : leur score se calcule tout seul à partir de leur profil, de la grille BANT et des échanges." />
    </section>

    <template v-else-if="donnees">
      <section class="chiffres" :class="{ attenue: chargement }">
        <div class="carte principal">
          <span>Score moyen</span>
          <strong>{{ donnees.compteurs.score_moyen ?? '—' }}<small>/100</small></strong>
          <small v-if="variationMoyenne != null" :class="variationMoyenne < 0 ? 'baisse' : 'hausse'">
            {{ variationMoyenne >= 0 ? '+' : '' }}{{ variationMoyenne }} en 14 jours
          </small>
          <small>{{ donnees.compteurs.total }} prospect(s) · {{ donnees.compteurs.en_hausse }} en hausse</small>
        </div>
        <button v-for="t in LISTE_TEMP" :key="t" type="button" class="carte temp" :class="{ actif: filtre === t }" :style="{ '--c': TEMPERATURES[t].couleur, '--f': TEMPERATURES[t].fond }" @click="choisir(t)">
          <span><HugeiconsIcon :icon="TEMPERATURES[t].icone" :size="16" />{{ TEMPERATURES[t].libelle }}</span>
          <strong>{{ donnees.compteurs[t] }}</strong>
          <small v-if="t === 'chaud'">{{ donnees.reglages.seuil_chaud }} et plus<template v-if="donnees.compteurs.chauds_sans_opportunite"> · {{ donnees.compteurs.chauds_sans_opportunite }} sans opportunité</template></small>
          <small v-else-if="t === 'tiede'">de {{ donnees.reglages.seuil_tiede }} à {{ donnees.reglages.seuil_chaud - 1 }}</small>
          <small v-else>moins de {{ donnees.reglages.seuil_tiede }}</small>
        </button>
        <button type="button" class="carte temp alerte" :class="{ actif: filtre === 'en_baisse' }" @click="choisir('en_baisse')">
          <span><HugeiconsIcon :icon="ArrowDown02Icon" :size="16" />En baisse</span>
          <strong>{{ donnees.compteurs.en_baisse }}</strong>
          <small>− {{ donnees.reglages.baisse_points }} points ou plus en 14 j</small>
        </button>
      </section>

      <div class="deux">
        <section class="carte bloc">
          <h2>Répartition des scores</h2>
          <div class="histo" role="img" aria-label="Nombre de prospects par tranche de score">
            <div v-for="b in donnees.repartition" :key="b.de" class="barre">
              <span class="n">{{ b.nombre || '' }}</span>
              <div class="tige"><div :style="{ height: `${(b.nombre / maxRepartition) * 100}%`, background: couleurTranche(b.de) }"></div></div>
              <span class="lib">{{ b.de }}</span>
            </div>
          </div>
        </section>
        <section class="carte bloc">
          <h2>Où se gagnent les points</h2>
          <p class="aide">Moyenne obtenue sur le poids de chaque famille.</p>
          <ul class="familles">
            <li v-for="f in LISTE_FAM" :key="f">
              <span>{{ FAMILLES[f] }}</span>
              <div class="jauge"><div :style="{ width: `${poids(f) ? ((donnees.moyennes[f] ?? 0) / poids(f)) * 100 : 0}%` }"></div></div>
              <strong>{{ pts(donnees.moyennes[f] ?? 0) }}<small>/{{ poids(f) }}</small></strong>
            </li>
          </ul>
          <p v-if="faibleFamille && faibleFamille.taux < 50" class="message">
            Point faible : <b>{{ FAMILLES[faibleFamille.famille].toLowerCase() }}</b> ({{ faibleFamille.taux }} % des points possibles).
          </p>
        </section>
      </div>

      <section v-if="donnees.par_responsable.length > 1" class="carte bloc">
        <h2>Par responsable</h2>
        <ul class="responsables">
          <li v-for="r in donnees.par_responsable" :key="r.id">
            <span>{{ r.nom ?? '—' }}</span>
            <span>{{ r.prospects }} prospect(s) · {{ r.chauds }} chaud(s)<template v-if="r.en_baisse"> · <b class="baisse">{{ r.en_baisse }} en baisse</b></template></span>
            <strong>{{ r.score_moyen }}</strong>
          </li>
        </ul>
      </section>

      <section class="carte bloc">
        <div class="titre-bloc">
          <h2>Prospects <small>({{ donnees.total }})</small></h2>
        </div>
        <p v-if="!elements.length" class="aide">Aucun prospect ne correspond à ces filtres.</p>
        <ul class="prospects">
          <li v-for="p in elements" :key="p.id" :class="{ deplie: ouvert === p.id }">
            <button type="button" class="ligne" :aria-expanded="ouvert === p.id" @click="ouvert = ouvert === p.id ? null : p.id">
              <span class="pastille" :style="{ '--c': TEMPERATURES[p.temperature].couleur, '--f': TEMPERATURES[p.temperature].fond }">{{ p.score }}</span>
              <span class="infos">
                <span class="nom">{{ p.nom }}</span>
                <span class="meta">{{ contact(p) || 'Fonction et entreprise inconnues' }}</span>
                <span class="meta">{{ depuis(p) }}<template v-if="p.responsable && (donnees.par_responsable.length > 1)"> · {{ p.responsable }}</template></span>
              </span>
              <span class="droite">
                <span v-if="p.variation != null && p.variation !== 0" class="variation" :class="p.variation < 0 ? 'baisse' : 'hausse'">
                  <HugeiconsIcon :icon="p.variation < 0 ? ArrowDown02Icon : ArrowUp02Icon" :size="14" />{{ Math.abs(p.variation) }}
                </span>
                <span class="action" :class="p.action">{{ ACTIONS[p.action] }}</span>
              </span>
            </button>
            <div v-if="ouvert === p.id" class="detail">
              <div class="composantes">
                <div v-for="f in LISTE_FAM" :key="f" class="famille">
                  <p class="tete"><span>{{ FAMILLES[f] }}</span><strong>{{ pts(p.composantes[f]) }}<small>/{{ poids(f) }}</small></strong></p>
                  <ul>
                    <li v-for="(x, i) in faits(p, f)" :key="i" :class="{ manque: !x.ok }">
                      <span>{{ x.libelle }}</span><b>{{ x.points ? `+${pts(x.points)}` : '0' }}</b>
                    </li>
                  </ul>
                </div>
              </div>
              <p v-if="p.score_avant != null" class="aide">Il y a 14 jours : {{ p.score_avant }}/100.<template v-if="p.recontacter_le"> À rappeler le {{ laDate(p.recontacter_le) }}.</template></p>
              <div class="boutons">
                <RouterLink v-if="['qualifier', 'creer_opportunite', 'rappeler'].includes(p.action)" class="btn btn-secondaire btn-petit" to="/espace/prospection/pro_import">
                  {{ p.action === 'qualifier' ? 'Qualifier' : p.action === 'rappeler' ? 'Voir le rappel' : 'Créer l\'opportunité' }}
                </RouterLink>
                <button v-if="p.action !== 'aucune'" type="button" class="btn btn-fantome btn-petit" @click="preparer(p)">
                  <HugeiconsIcon :icon="SparklesIcon" :size="16" /> Préparer avec TRIX
                </button>
              </div>
            </div>
          </li>
        </ul>
        <button v-if="elements.length < donnees.total" type="button" class="btn btn-fantome plus" @click="voirPlus">
          Voir plus ({{ donnees.total - elements.length }})
        </button>
      </section>
      <p class="aide pied">
        Score calculé par la base à partir des faits enregistrés, jamais par l'IA.
        <template v-if="donnees.reglages.modifie_par"> Réglages modifiés par {{ donnees.reglages.modifie_par }} le {{ laDate(donnees.reglages.modifie_le) }}.</template>
      </p>
    </template>

    <Modale :ouverte="modale" titre="Réglages du score" @fermer="modale = false">
      <form id="form-score" class="grille-formulaire" novalidate @submit.prevent="enregistrer">
        <p class="aide pleine">Poids de chaque famille dans la note sur 100 (total : <b :class="{ rouge: sommePoids !== 100 }">{{ sommePoids }}</b>/100).</p>
        <label v-for="f in LISTE_FAM" :key="f" class="champ">{{ FAMILLES[f] }}
          <input v-model.number="form[`poids_${f}`]" class="entree" type="number" min="0" max="100" step="1" />
        </label>
        <label class="champ">Chaud à partir de
          <input v-model.number="form.seuil_chaud" class="entree" type="number" min="1" max="100" step="1" />
        </label>
        <label class="champ">Tiède à partir de
          <input v-model.number="form.seuil_tiede" class="entree" type="number" min="0" max="99" step="1" />
        </label>
        <label class="champ">Refroidi après (jours sans échange)
          <input v-model.number="form.fraicheur_jours" class="entree" type="number" min="14" max="365" step="1" />
        </label>
        <label class="champ">Baisse signalée à partir de (points)
          <input v-model.number="form.baisse_points" class="entree" type="number" min="1" max="50" step="1" />
        </label>
        <p class="aide pleine">Les scores sont recalculés aussitôt pour toute l'équipe. Le changement est inscrit au journal.</p>
        <p v-if="erreurForm" class="erreur-form pleine" role="alert">{{ erreurForm }}</p>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="modale = false">Annuler</button>
        <button type="submit" form="form-score" class="btn btn-primaire" :disabled="enCours">Enregistrer</button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.score {
  max-width: 1080px;
}
.filtres {
  flex-wrap: wrap;
  margin-bottom: 14px;
}
.filtres select {
  width: auto;
}
.filtres .recherche {
  flex: 1 1 240px;
}
.espace {
  flex: 1;
}
.sr-only {
  position: absolute;
  width: 1px;
  height: 1px;
  overflow: hidden;
  clip: rect(0 0 0 0);
  white-space: nowrap;
}
.squelettes {
  display: grid;
  gap: 12px;
}
.attenue {
  opacity: 0.55;
}
.chiffres {
  display: grid;
  grid-template-columns: 1.3fr repeat(4, 1fr);
  gap: 12px;
  margin-bottom: 14px;
}
.chiffres .carte {
  display: grid;
  align-content: start;
  gap: 4px;
  min-width: 0;
  padding: 14px 16px;
  font: inherit;
  text-align: left;
}
.chiffres span {
  display: flex;
  align-items: center;
  gap: 6px;
  color: var(--texte-discret);
  font-size: 13px;
}
.chiffres strong {
  font-size: 24px;
  white-space: nowrap;
}
.chiffres strong small {
  color: var(--texte-discret);
  font-size: 14px;
  font-weight: 500;
}
.principal strong {
  color: var(--primaire, #1d4ed8);
  font-size: 30px;
}
.chiffres > .carte > small {
  color: var(--texte-doux);
  font-size: 12px;
}
.temp {
  border: 1px solid transparent;
  cursor: pointer;
}
.temp span {
  color: var(--c, #b45309);
}
.temp.actif {
  border-color: var(--c, #b45309);
  background: var(--f, #fff7ed);
}
.alerte {
  --c: #b45309;
  --f: #fff7ed;
}
.chiffres .baisse,
.baisse {
  color: #b45309 !important;
}
.chiffres .hausse,
.hausse {
  color: #15803d !important;
}
.bloc {
  margin-bottom: 14px;
  padding: 18px 20px;
}
.bloc h2 {
  margin: 0 0 4px;
  font-size: 16px;
}
.bloc h2 small {
  color: var(--texte-discret);
  font-weight: 500;
}
.aide {
  color: var(--texte-discret);
  font-size: 13px;
}
.pied {
  margin: 0 0 12px;
  text-align: center;
}
.deux {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 14px;
}
.deux .bloc {
  min-width: 0;
}
.histo {
  display: flex;
  align-items: flex-end;
  gap: 6px;
  height: 170px;
  margin-top: 12px;
}
.barre {
  display: flex;
  flex: 1;
  flex-direction: column;
  align-items: center;
  gap: 4px;
  height: 100%;
}
.tige {
  display: flex;
  flex: 1;
  align-items: flex-end;
  width: 100%;
  overflow: hidden;
  border-radius: 6px 6px 0 0;
  background: #f1f5f9;
}
.tige div {
  width: 100%;
  border-radius: 6px 6px 0 0;
}
.n,
.lib {
  min-height: 15px;
  color: var(--texte-doux);
  font-size: 11px;
}
.familles {
  margin: 8px 0 0;
  padding: 0;
  list-style: none;
}
.familles li {
  display: grid;
  grid-template-columns: 110px 1fr 64px;
  align-items: center;
  gap: 10px;
  padding: 8px 0;
  font-size: 13px;
}
.jauge {
  height: 8px;
  overflow: hidden;
  border-radius: 99px;
  background: #e2e8f0;
}
.jauge div {
  height: 100%;
  border-radius: 99px;
  background: var(--primaire, #1d4ed8);
}
.familles strong {
  font-size: 14px;
  text-align: right;
  white-space: nowrap;
}
.familles small,
.tete small {
  color: var(--texte-discret);
  font-weight: 500;
}
.message {
  margin: 8px 0 0;
  padding: 8px 12px;
  border-radius: 10px;
  background: #fff7ed;
  color: #9a3412;
  font-size: 13px;
}
.responsables {
  margin: 8px 0 0;
  padding: 0;
  list-style: none;
  font-size: 13px;
}
.responsables li {
  display: grid;
  grid-template-columns: 1fr auto 40px;
  gap: 12px;
  padding: 8px 0;
  border-top: 1px solid #eef2f7;
}
.responsables strong {
  font-size: 15px;
  text-align: right;
}
.titre-bloc {
  display: flex;
  align-items: center;
  justify-content: space-between;
}
.prospects {
  margin: 8px 0 0;
  padding: 0;
  list-style: none;
}
.prospects > li {
  border-top: 1px solid #eef2f7;
}
.ligne {
  display: flex;
  align-items: center;
  gap: 12px;
  width: 100%;
  padding: 12px 0;
  border: 0;
  background: none;
  color: inherit;
  font: inherit;
  text-align: left;
  cursor: pointer;
}
.pastille {
  display: grid;
  flex: none;
  place-items: center;
  width: 44px;
  height: 44px;
  border: 2px solid var(--c);
  border-radius: 50%;
  background: var(--f);
  color: var(--c);
  font-size: 16px;
  font-weight: 700;
}
.infos {
  display: grid;
  flex: 1;
  min-width: 0;
  gap: 1px;
}
.nom {
  font-weight: 600;
  overflow-wrap: anywhere;
}
.meta {
  color: var(--texte-doux);
  font-size: 13px;
  overflow-wrap: anywhere;
}
.droite {
  display: grid;
  flex: none;
  justify-items: end;
  gap: 4px;
}
.variation {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  font-size: 13px;
  font-weight: 600;
}
.action {
  padding: 2px 10px;
  border-radius: 99px;
  background: #eff6ff;
  color: #1e40af;
  font-size: 12px;
  font-weight: 600;
  white-space: nowrap;
}
.action.creer_opportunite {
  background: #1d4ed8;
  color: #fff;
}
.action.relancer,
.action.rappeler {
  background: #fff7ed;
  color: #9a3412;
}
.action.aucune,
.action.suivre {
  background: #f1f5f9;
  color: var(--texte-doux);
}
.detail {
  padding: 0 0 14px 56px;
}
.composantes {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
}
.famille {
  padding: 10px 12px;
  border-radius: 12px;
  background: #f8fafc;
}
.tete {
  display: flex;
  justify-content: space-between;
  margin: 0 0 6px;
  font-size: 13px;
  font-weight: 600;
}
.famille ul {
  margin: 0;
  padding: 0;
  list-style: none;
  font-size: 12px;
}
.famille li {
  display: flex;
  justify-content: space-between;
  gap: 8px;
  padding: 3px 0;
}
.famille li b {
  color: #15803d;
  white-space: nowrap;
}
.famille li.manque {
  color: var(--texte-discret);
}
.famille li.manque b {
  color: var(--texte-discret);
}
.boutons {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  margin-top: 8px;
}
.plus {
  margin-top: 8px;
}
.rouge {
  color: #b91c1c;
}
@media (max-width: 900px) {
  .chiffres {
    grid-template-columns: repeat(4, minmax(0, 1fr));
  }
  .principal {
    grid-column: 1 / -1;
  }
  .deux {
    grid-template-columns: 1fr;
  }
}
@media (max-width: 640px) {
  .chiffres {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
  .chiffres strong {
    font-size: 20px;
  }
  .filtres select {
    flex: 1 1 calc(50% - 6px);
  }
  .espace {
    display: none;
  }
  .ligne {
    flex-wrap: wrap;
  }
  .droite {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 8px;
    width: 100%;
    padding-left: 56px;
  }
  .detail {
    padding-left: 0;
  }
  .composantes {
    grid-template-columns: 1fr;
  }
  .familles li {
    grid-template-columns: 88px 1fr 56px;
  }
}
</style>
