<script setup lang="ts">
// Tableau de bord › Mode projection : où en sera-t-on à la fin du mois, du trimestre, de l'année ?
// Les chiffres de départ (réalisé, pipeline pondéré, historique) sont calculés par la base avec les
// droits du rôle ; la simulation « et si » ne modifie rien, elle recalcule seulement à l'écran.
// Le plein écran sert aux réunions : les horizons défilent seuls et les chiffres se mettent à jour.
import {
  ArrowDown01Icon,
  ArrowUp01Icon,
  ChartLineData02Icon,
  FullScreenIcon,
  MinimizeScreenIcon,
  RefreshIcon,
  SparklesIcon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onBeforeUnmount, onMounted, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import { api } from "@/lib/api";
import { demanderATrix } from "@/lib/assistant";
import { gnf, gnfCompact } from "@/lib/format";
import { essayer } from "@/lib/requete";

type HorizonId = "mois" | "trimestre" | "annee";
interface Horizon {
  id: HorizonId;
  debut: string;
  fin: string;
  duree_jours: number;
  jours_ecoules: number;
  jours_restants: number;
  realise: number | null;
  pipeline_pondere: number | null;
  pipeline_brut: number | null;
  nb_affaires_prevues: number | null;
  encaisse: number | null;
}
interface Historique {
  jours: number;
  nouvelles_par_mois: number;
  taux_transformation: number | null;
  panier_moyen: number | null;
  cycle_jours: number | null;
  pipeline_sans_date: number;
  pipeline_en_retard: number;
}
interface Donnees {
  aujourdhui: string;
  horizons: Horizon[];
  historique: Historique | null;
  reste_a_encaisser: number | null;
}

const NOMS: Record<HorizonId, string> = { mois: "Ce mois", trimestre: "Ce trimestre", annee: "Cette année" };
const FINS: Record<HorizonId, string> = { mois: "fin du mois", trimestre: "fin du trimestre", annee: "fin de l'année" };

const donnees = ref<Donnees | null>(null);
const chargement = ref(true);
const horizonId = ref<HorizonId>("mois");
const misAJour = ref<Date | null>(null);

async function charger() {
  chargement.value = true;
  donnees.value = (await essayer(() => api<Donnees>("/moi/projection"))) ?? donnees.value;
  misAJour.value = new Date();
  chargement.value = false;
  if (!simuleTouche.value) reinitialiser();
}

const horizon = computed(() => donnees.value?.horizons.find((h) => h.id === horizonId.value) ?? null);
const hist = computed(() => donnees.value?.historique ?? null);
const ventes = computed(() => horizon.value?.realise !== null && horizon.value?.realise !== undefined);

// --- Simulation « et si » ------------------------------------------------------------------
const sim = ref({ nouvelles: 0, taux: 0, panier: 0, pipeline: 100 });
const simuleTouche = ref(false);
function reinitialiser() {
  const h = hist.value;
  sim.value = {
    nouvelles: h?.nouvelles_par_mois ?? 0,
    taux: h?.taux_transformation ?? 0,
    panier: h?.panier_moyen ?? 0,
    pipeline: 100,
  };
  simuleTouche.value = false;
}
const bornes = computed(() => {
  const h = hist.value;
  return {
    nouvelles: Math.max(10, Math.ceil((h?.nouvelles_par_mois ?? 0) * 3)),
    panier: Math.max(10_000_000, Math.ceil(((h?.panier_moyen ?? 0) * 3) / 100_000) * 100_000),
  };
});
const historiqueSuffisant = computed(() => !!hist.value && hist.value.taux_transformation !== null && hist.value.panier_moyen !== null);

/** Ventes attendues des affaires pas encore créées : celles qui auront le temps d'être conclues. */
function nouvellesVentes(h: Horizon, nouvelles: number, taux: number, panier: number) {
  const cycle = hist.value?.cycle_jours ?? 30;
  const fenetre = Math.max(0, h.jours_restants - cycle);
  // Arrondi à 10 000 GNF : c'est une estimation, pas un montant exact.
  return Math.round((((nouvelles * fenetre) / 30.4) * (taux / 100) * panier) / 10_000) * 10_000;
}
function calculer(h: Horizon, s: typeof sim.value) {
  const realise = h.realise ?? 0;
  const pipeline = Math.round(((h.pipeline_pondere ?? 0) * s.pipeline) / 100);
  const futur = historiqueSuffisant.value ? nouvellesVentes(h, s.nouvelles, s.taux, s.panier) : 0;
  return { realise, pipeline, futur, total: realise + pipeline + futur };
}
const reference = computed(() => {
  const h = horizon.value;
  const hi = hist.value;
  if (!h) return null;
  return calculer(h, {
    nouvelles: hi?.nouvelles_par_mois ?? 0,
    taux: hi?.taux_transformation ?? 0,
    panier: hi?.panier_moyen ?? 0,
    pipeline: 100,
  });
});
const simule = computed(() => (horizon.value ? calculer(horizon.value, sim.value) : null));
const rythme = computed(() => {
  const h = horizon.value;
  if (!h || h.realise === null || h.jours_ecoules <= 0) return null;
  return Math.round((h.realise / h.jours_ecoules) * h.duree_jours);
});
const ecartSimulation = computed(() => (simule.value && reference.value ? simule.value.total - reference.value.total : 0));
const avancement = computed(() => (horizon.value ? Math.round((horizon.value.jours_ecoules / horizon.value.duree_jours) * 100) : 0));
const parts = computed(() => {
  const s = simule.value;
  if (!s || s.total <= 0) return { realise: 0, pipeline: 0, futur: 0 };
  return { realise: (s.realise / s.total) * 100, pipeline: (s.pipeline / s.total) * 100, futur: (s.futur / s.total) * 100 };
});

// --- Plein écran (réunions) ----------------------------------------------------------------
const racine = ref<HTMLElement | null>(null);
const presentation = ref(false);
let defilement: number | undefined;
let actualisation: number | undefined;
const ORDRE: HorizonId[] = ["mois", "trimestre", "annee"];

async function basculerPresentation() {
  if (!presentation.value) {
    presentation.value = true;
    try {
      await racine.value?.requestFullscreen?.();
    } catch {
      /* le navigateur peut refuser : on garde l'affichage agrandi dans la page */
    }
    defilement = window.setInterval(() => {
      horizonId.value = ORDRE[(ORDRE.indexOf(horizonId.value) + 1) % ORDRE.length];
    }, 20_000);
    actualisation = window.setInterval(charger, 5 * 60_000);
  } else {
    quitterPresentation();
  }
}
function quitterPresentation() {
  presentation.value = false;
  window.clearInterval(defilement);
  window.clearInterval(actualisation);
  if (document.fullscreenElement) document.exitFullscreen().catch(() => undefined);
}
function surChangementPleinEcran() {
  if (!document.fullscreenElement && presentation.value) quitterPresentation();
}
onMounted(() => {
  charger();
  document.addEventListener("fullscreenchange", surChangementPleinEcran);
});
onBeforeUnmount(() => {
  quitterPresentation();
  document.removeEventListener("fullscreenchange", surChangementPleinEcran);
});

// --- Affichage ------------------------------------------------------------------------------
const court = new Intl.DateTimeFormat("fr-FR", { day: "numeric", month: "long" });
const leJour = (iso: string) => court.format(new Date(`${iso}T00:00:00`));
const heure = computed(() =>
  misAJour.value ? new Intl.DateTimeFormat("fr-FR", { hour: "2-digit", minute: "2-digit" }).format(misAJour.value) : "",
);
const nombre = (n: number) => new Intl.NumberFormat("fr-FR", { maximumFractionDigits: 1 }).format(n);

function planTrix() {
  const h = horizon.value;
  const s = simule.value;
  const r = reference.value;
  if (!h || !s || !r) return;
  demanderATrix(
    `Projection des ventes de TRILLIONX pour ${NOMS[h.id].toLowerCase()} (jusqu'au ${leJour(h.fin)}, ${h.jours_restants} jours restants) :\n` +
      `- Réalisé à date : ${gnf(s.realise)}\n- Pipeline pondéré prévu avant l'échéance : ${gnf(r.pipeline)} (${h.nb_affaires_prevues} affaires)\n` +
      `- Projection au rythme actuel : ${rythme.value !== null ? gnf(rythme.value) : "inconnue"}\n` +
      `- Projection estimée : ${gnf(r.total)}\n` +
      (simuleTouche.value
        ? `- Scénario simulé : ${nombre(sim.value.nouvelles)} nouvelles affaires/mois, ${sim.value.taux} % de transformation, panier de ${gnf(sim.value.panier)}, pipeline à ${sim.value.pipeline} % ⇒ ${gnf(s.total)}\n`
        : "") +
      (hist.value ? `- ${hist.value.pipeline_en_retard} affaires ont une date de signature dépassée, ${hist.value.pipeline_sans_date} n'ont pas de date.\n` : "") +
      "\nDis-moi si l'objectif est réaliste et quelles actions concrètes mènent au scénario le plus favorable. N'invente aucun chiffre.",
  );
}
</script>

<template>
  <div ref="racine" class="projection" :class="{ presentation }">
    <div class="barre-outils">
      <div class="onglets-horizon" role="tablist" aria-label="Horizon">
        <button
          v-for="id in ORDRE"
          :key="id"
          type="button"
          role="tab"
          :aria-selected="horizonId === id"
          :class="{ actif: horizonId === id }"
          @click="horizonId = id"
        >
          {{ NOMS[id] }}
        </button>
      </div>
      <button v-if="ventes && !presentation" type="button" class="btn btn-secondaire" @click="planTrix">
        <HugeiconsIcon :icon="SparklesIcon" :size="18" /> Plan avec TRIX
      </button>
      <button type="button" class="btn btn-secondaire" @click="basculerPresentation">
        <HugeiconsIcon :icon="presentation ? MinimizeScreenIcon : FullScreenIcon" :size="18" />
        {{ presentation ? "Quitter" : "Plein écran" }}
      </button>
      <button type="button" class="btn btn-fantome" :disabled="chargement" aria-label="Actualiser" @click="charger">
        <HugeiconsIcon :icon="RefreshIcon" :size="18" :class="{ tourne: chargement }" />
      </button>
    </div>

    <div v-if="chargement && !donnees" class="squelettes">
      <div class="squelette" style="height: 220px; border-radius: 18px"></div>
      <div class="squelette" style="height: 120px; border-radius: 14px"></div>
    </div>

    <template v-else-if="horizon">
      <section v-if="ventes && simule && reference" class="carte vedette apparait">
        <div class="entete-vedette">
          <div>
            <p class="surtitre">Projection à la {{ FINS[horizon.id] }} · {{ leJour(horizon.fin) }}</p>
            <p class="grand-chiffre">{{ gnf(simule.total) }}</p>
            <p v-if="simuleTouche" class="ecart-sim" :class="ecartSimulation >= 0 ? 'bon' : 'mauvais'">
              <HugeiconsIcon :icon="ecartSimulation >= 0 ? ArrowUp01Icon : ArrowDown01Icon" :size="16" />
              {{ ecartSimulation >= 0 ? "+" : "−" }}{{ gnf(Math.abs(ecartSimulation)) }} par rapport à la projection estimée
              ({{ gnf(reference.total) }})
            </p>
            <p v-else class="explication">Réalisé + pipeline pondéré + nouvelles affaires estimées d'après les 6 derniers mois.</p>
          </div>
          <div class="temps">
            <span>{{ horizon.jours_restants }} jour(s) restant(s)</span>
            <div class="jauge" role="progressbar" :aria-valuenow="avancement" aria-valuemin="0" aria-valuemax="100" aria-label="Temps écoulé">
              <div :style="{ width: `${avancement}%` }"></div>
            </div>
            <small>{{ avancement }} % de la période écoulée</small>
          </div>
        </div>

        <div class="empilement" aria-hidden="true">
          <div class="p-realise" :style="{ width: `${parts.realise}%` }"></div>
          <div class="p-pipeline" :style="{ width: `${parts.pipeline}%` }"></div>
          <div class="p-futur" :style="{ width: `${parts.futur}%` }"></div>
        </div>
        <dl class="composantes">
          <div>
            <dt><i class="puce p-realise"></i> Déjà gagné</dt>
            <dd>{{ gnf(simule.realise) }}</dd>
          </div>
          <div>
            <dt><i class="puce p-pipeline"></i> Pipeline pondéré</dt>
            <dd>{{ gnf(simule.pipeline) }}</dd>
            <small>{{ horizon.nb_affaires_prevues }} affaire(s) prévue(s) · {{ gnfCompact(horizon.pipeline_brut ?? 0) }} brut</small>
          </div>
          <div>
            <dt><i class="puce p-futur"></i> Nouvelles affaires estimées</dt>
            <dd>{{ historiqueSuffisant ? gnf(simule.futur) : "—" }}</dd>
            <small v-if="!historiqueSuffisant">Pas encore assez d'historique de ventes.</small>
          </div>
          <div>
            <dt><HugeiconsIcon :icon="ChartLineData02Icon" :size="14" /> Au rythme actuel</dt>
            <dd>{{ rythme !== null ? gnf(rythme) : "—" }}</dd>
            <small>réalisé ÷ jours écoulés × durée</small>
          </div>
        </dl>
      </section>

      <section v-else class="carte">
        <EtatVide
          :icone="ChartLineData02Icon"
          titre="Projection des ventes réservée aux rôles commerciaux"
          texte="Votre rôle n'a pas accès aux ventes. Les encaissements restent visibles ci-dessous si vous gérez la facturation."
        />
      </section>

      <div v-if="ventes && hist && !presentation" class="colonnes">
        <section class="carte simulation">
          <div class="titre-bloc">
            <h2>Et si… ?</h2>
            <button v-if="simuleTouche" type="button" class="btn btn-fantome petit" @click="reinitialiser">Revenir aux chiffres réels</button>
          </div>
          <p class="aide">Déplacez les curseurs : rien n'est enregistré ni envoyé, seule la projection change.</p>
          <label class="curseur">
            <span>Nouvelles affaires par mois <strong>{{ nombre(sim.nouvelles) }}</strong></span>
            <input v-model.number="sim.nouvelles" type="range" min="0" :max="bornes.nouvelles" step="0.5" @input="simuleTouche = true" />
            <small>Actuellement : {{ nombre(hist.nouvelles_par_mois) }} par mois</small>
          </label>
          <label class="curseur">
            <span>Taux de transformation <strong>{{ sim.taux }} %</strong></span>
            <input v-model.number="sim.taux" type="range" min="0" max="100" step="1" @input="simuleTouche = true" />
            <small>Actuellement : {{ hist.taux_transformation ?? "—" }} %</small>
          </label>
          <label class="curseur">
            <span>Panier moyen <strong>{{ gnfCompact(sim.panier) }}</strong></span>
            <input v-model.number="sim.panier" type="range" min="0" :max="bornes.panier" step="100000" @input="simuleTouche = true" />
            <small>Actuellement : {{ hist.panier_moyen !== null ? gnf(hist.panier_moyen) : "—" }}</small>
          </label>
          <label class="curseur">
            <span>Pipeline réellement signé <strong>{{ sim.pipeline }} %</strong></span>
            <input v-model.number="sim.pipeline" type="range" min="0" max="200" step="5" @input="simuleTouche = true" />
            <small>100 % = les probabilités actuelles des affaires</small>
          </label>
        </section>

        <section class="carte reperes">
          <h2>Repères (180 derniers jours)</h2>
          <ul>
            <li><span>Durée moyenne d'une vente</span><strong>{{ hist.cycle_jours === null ? "—" : hist.cycle_jours < 1 ? "moins d'un jour" : `${hist.cycle_jours} jours` }}</strong></li>
            <li><span>Nouvelles affaires par mois</span><strong>{{ nombre(hist.nouvelles_par_mois) }}</strong></li>
            <li><span>Taux de transformation</span><strong>{{ hist.taux_transformation ?? "—" }} %</strong></li>
            <li><span>Panier moyen</span><strong>{{ hist.panier_moyen !== null ? gnf(hist.panier_moyen) : "—" }}</strong></li>
          </ul>
          <p v-if="hist.pipeline_en_retard || hist.pipeline_sans_date" class="vigilance">
            À fiabiliser : {{ hist.pipeline_en_retard }} affaire(s) avec une date de signature dépassée et
            {{ hist.pipeline_sans_date }} sans date. Elles ne comptent pas dans le pipeline pondéré.
          </p>
        </section>
      </div>

      <section v-if="donnees?.reste_a_encaisser !== null && donnees?.reste_a_encaisser !== undefined" class="carte tresorerie">
        <h2>Trésorerie</h2>
        <div class="tuiles">
          <div><span>Encaissé {{ NOMS[horizon.id].toLowerCase() }}</span><strong>{{ gnf(horizon.encaisse ?? 0) }}</strong></div>
          <div><span>Reste à encaisser (toutes factures émises)</span><strong>{{ gnf(donnees.reste_a_encaisser) }}</strong></div>
        </div>
      </section>

      <p class="note">
        Chiffres calculés en direct avec les droits de votre rôle<span v-if="heure"> (à {{ heure }})</span>. Les nouvelles affaires
        estimées ne comptent que celles qui ont le temps d'être conclues avant l'échéance, d'après la durée moyenne d'une vente.
      </p>
    </template>
  </div>
</template>

<style scoped>
.projection {
  max-width: 1080px;
}
.onglets-horizon {
  display: inline-flex;
  padding: 4px;
  border-radius: 12px;
  background: #eef2f7;
}
.onglets-horizon button {
  padding: 8px 14px;
  border: 0;
  border-radius: 9px;
  background: transparent;
  color: var(--texte-doux);
  font: inherit;
  font-size: 14px;
  cursor: pointer;
}
.onglets-horizon button.actif {
  background: #fff;
  color: var(--bleu-700, #1d4ed8);
  font-weight: 600;
  box-shadow: 0 1px 3px rgba(15, 23, 42, 0.12);
}
.squelettes {
  display: grid;
  gap: 14px;
}
.vedette {
  margin-bottom: 18px;
  padding: 24px;
  background: linear-gradient(135deg, #eff6ff 0%, #fff 60%);
}
.entete-vedette {
  display: flex;
  flex-wrap: wrap;
  justify-content: space-between;
  gap: 18px;
}
.surtitre {
  margin: 0;
  color: var(--texte-doux);
  font-size: 14px;
  font-weight: 600;
}
.grand-chiffre {
  margin: 6px 0;
  color: #1e3a8a;
  font-size: 40px;
  font-weight: 800;
  letter-spacing: -0.02em;
  overflow-wrap: anywhere;
}
.explication {
  margin: 0;
  color: var(--texte-discret);
  font-size: 13px;
}
.ecart-sim {
  display: inline-flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px;
  margin: 0;
  padding: 4px 10px;
  border-radius: 999px;
  font-size: 13px;
  font-weight: 600;
}
.ecart-sim.bon {
  background: #dcfce7;
  color: #15803d;
}
.ecart-sim.mauvais {
  background: #fee2e2;
  color: #b91c1c;
}
.temps {
  display: flex;
  flex-direction: column;
  gap: 6px;
  min-width: 200px;
  font-size: 14px;
  font-weight: 600;
}
.temps small {
  color: var(--texte-discret);
  font-weight: 400;
}
.jauge {
  height: 8px;
  overflow: hidden;
  border-radius: 999px;
  background: #dbeafe;
}
.jauge div {
  height: 100%;
  border-radius: 999px;
  background: #1d4ed8;
}
.empilement {
  display: flex;
  height: 14px;
  margin: 22px 0 16px;
  overflow: hidden;
  border-radius: 999px;
  background: #eef2f7;
}
.empilement div {
  transition: width 0.4s ease;
}
.p-realise {
  background: #1d4ed8;
}
.p-pipeline {
  background: #60a5fa;
}
.p-futur {
  background: repeating-linear-gradient(45deg, #bfdbfe 0 6px, #dbeafe 6px 12px);
}
.composantes {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 12px;
  margin: 0;
}
.composantes div {
  min-width: 0;
}
.composantes dt {
  display: flex;
  align-items: center;
  gap: 6px;
  color: var(--texte-discret);
  font-size: 13px;
}
.composantes dd {
  margin: 4px 0 2px;
  font-size: 18px;
  font-weight: 700;
  overflow-wrap: anywhere;
}
.composantes small {
  color: var(--texte-discret);
  font-size: 12px;
}
.puce {
  display: inline-block;
  flex: none;
  width: 10px;
  height: 10px;
  border-radius: 3px;
}
.colonnes {
  display: grid;
  grid-template-columns: 3fr 2fr;
  gap: 16px;
  margin-bottom: 18px;
}
.simulation,
.reperes,
.tresorerie {
  padding: 18px 20px;
}
h2 {
  margin: 0 0 10px;
  font-size: 17px;
}
.titre-bloc {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}
.titre-bloc h2 {
  margin: 0;
}
.petit {
  padding: 6px 10px;
  font-size: 13px;
}
.aide {
  margin: 6px 0 14px;
  color: var(--texte-discret);
  font-size: 13px;
}
.curseur {
  display: grid;
  gap: 6px;
  margin-bottom: 16px;
  font-size: 14px;
}
.curseur span {
  display: flex;
  justify-content: space-between;
  gap: 8px;
}
.curseur strong {
  color: var(--bleu-700, #1d4ed8);
}
.curseur input {
  width: 100%;
  accent-color: #1d4ed8;
}
.curseur small {
  color: var(--texte-discret);
  font-size: 12px;
}
.reperes ul {
  margin: 0;
  padding: 0;
  list-style: none;
}
.reperes li {
  display: flex;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 0;
  border-bottom: 1px solid #eef2f7;
  font-size: 14px;
}
.reperes li span {
  color: var(--texte-doux);
}
.vigilance {
  margin: 14px 0 0;
  padding: 10px 12px;
  border-radius: 10px;
  background: #fff7ed;
  color: #9a3412;
  font-size: 13px;
}
.tresorerie {
  margin-bottom: 18px;
}
.tuiles {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 12px;
}
.tuiles div {
  display: grid;
  gap: 4px;
  padding: 12px 14px;
  border-radius: 12px;
  background: var(--bleu-50);
}
.tuiles span {
  color: var(--texte-discret);
  font-size: 13px;
}
.tuiles strong {
  font-size: 18px;
  overflow-wrap: anywhere;
}
.note {
  margin: 0;
  color: var(--texte-discret);
  font-size: 13px;
}
.tourne {
  animation: tourner 1s linear infinite;
}
@keyframes tourner {
  to {
    transform: rotate(360deg);
  }
}

/* Plein écran pour les réunions : tout en grand, sur fond blanc. */
.presentation {
  max-width: none;
  min-height: 100vh;
  padding: 4vh 5vw;
  overflow: auto;
  background: #f8fafc;
}
.projection.presentation:not(:fullscreen) {
  position: fixed;
  inset: 0;
  z-index: 1000;
}
.presentation .grand-chiffre {
  font-size: clamp(48px, 9vw, 120px);
}
.presentation .surtitre {
  font-size: clamp(16px, 2vw, 26px);
}
.presentation .vedette {
  padding: 4vh 3vw;
}
.presentation .composantes dd {
  font-size: clamp(18px, 2.4vw, 34px);
}
.presentation .composantes dt,
.presentation .temps {
  font-size: clamp(13px, 1.4vw, 20px);
}
.presentation .tuiles strong {
  font-size: clamp(18px, 2.2vw, 30px);
}

@media (max-width: 860px) {
  .colonnes {
    grid-template-columns: 1fr;
  }
  .composantes {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}
@media (max-width: 640px) {
  .onglets-horizon {
    display: flex;
    flex: 1 1 100%;
  }
  .onglets-horizon button {
    flex: 1;
    padding: 8px 6px;
  }
  .vedette {
    padding: 18px 16px;
  }
  .grand-chiffre {
    font-size: 30px;
  }
  .temps {
    min-width: 0;
    flex: 1 1 100%;
  }
  .composantes dd {
    font-size: 16px;
  }
  .simulation,
  .reperes,
  .tresorerie {
    padding: 14px;
  }
  .tuiles {
    grid-template-columns: 1fr;
  }
}
</style>
