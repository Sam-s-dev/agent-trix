<script setup lang="ts">
// Ventes et CRM › Prévisions : la prévision pondérée (montant × probabilité) des opportunités
// ouvertes, mois par mois, classée en engagé / probable / possible ; comparée aux résultats
// réels des 12 derniers mois (calibration) ; opportunités à fiabiliser. Tout est calculé par
// la base avec les droits du membre (un commercial : ses propres opportunités).
import {
  AlertCircleIcon,
  ChartLineData02Icon,
  PencilEdit01Icon,
  RefreshIcon,
  SparklesIcon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref, watch } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api } from "@/lib/api";
import { demanderATrix } from "@/lib/assistant";
import { gnf, gnfCompact, laDate } from "@/lib/format";
import { essayer, json } from "@/lib/requete";

const props = defineProps<{ peutEcrire: boolean }>();

type Categorie = "engage" | "probable" | "possible";
interface Somme {
  nombre: number;
  brut: number;
  pondere: number;
}
interface Tranche extends Somme {
  cle: string;
  engage: number;
  probable: number;
  possible: number;
}
interface Affaire {
  id: string;
  titre: string;
  entreprise: string | null;
  etape: string;
  montant: number;
  probabilite: number;
  proba_perso: boolean;
  proba_etape: number;
  pondere: number;
  date_prevue: string | null;
  tranche: string;
  categorie: Categorie;
  responsable: string | null;
  derniere_activite: string | null;
  a_fiabiliser: boolean;
}
interface Previsions {
  debut: string;
  fin: string;
  total: Somme & { proba_moyenne: number };
  realise_mois: { montant: number; nombre: number };
  tranches: Tranche[];
  categories: Record<Categorie, Somme>;
  par_etape: (Somme & { etape_id: string; etape: string; proba_etape: number })[];
  par_produit: (Somme & {
    produit_id: string;
    produit: string;
    proba_moyenne: number | null;
    gagnees: number;
    perdues: number;
    taux_reel: number | null;
    cycle_jours: number | null;
    panier: number | null;
    ajuste: number | null;
  })[];
  calibration: { gagnees: number; perdues: number; taux_reel: number | null; suffisant: boolean };
  par_responsable: (Somme & { responsable_id: string; responsable: string | null; engage: number })[];
  affaires: Affaire[];
  peut_ajuster_etapes: boolean;
}

const CATEGORIES: Record<Categorie, { libelle: string; aide: string; couleur: string }> = {
  engage: { libelle: "Engagé", aide: "probabilité de 70 % ou plus", couleur: "#1d4ed8" },
  probable: { libelle: "Probable", aide: "de 40 à 69 %", couleur: "#60a5fa" },
  possible: { libelle: "Possible", aide: "moins de 40 %", couleur: "#bfdbfe" },
};
const LISTE_CAT = Object.keys(CATEGORIES) as Categorie[];

const filtres = ref({ mois: 6, produit: "", responsable: "" });
const donnees = ref<Previsions | null>(null);
const produits = ref<{ id: string; name: string }[]>([]);
const chargement = ref(true);
const vue = ref<"fiabiliser" | "toutes">("fiabiliser");

async function charger() {
  chargement.value = true;
  const p = new URLSearchParams({ mois: String(filtres.value.mois) });
  if (filtres.value.produit) p.set("produit", filtres.value.produit);
  if (filtres.value.responsable) p.set("responsable", filtres.value.responsable);
  const r = await essayer(() => api<Previsions>(`/crm/previsions?${p}`));
  if (r) {
    donnees.value = r;
    if (!r.affaires.some((a) => a.a_fiabiliser)) vue.value = "toutes";
  }
  chargement.value = false;
}
onMounted(async () => {
  await charger();
  produits.value = (await essayer(() => api<{ id: string; name: string }[]>("/crm/produits"))) ?? [];
});
watch(filtres, charger, { deep: true });

// --- Affichage ------------------------------------------------------------------------------
const formatMois = new Intl.DateTimeFormat("fr-FR", { month: "short", year: "2-digit" });
function libelleTranche(cle: string) {
  if (cle === "en_retard") return "En retard";
  if (cle === "plus_tard") return "Plus tard";
  if (cle === "sans_date") return "Sans date";
  const t = formatMois.format(new Date(`${cle}-15T12:00:00`));
  return t.charAt(0).toUpperCase() + t.slice(1);
}
const pct = (n: number | null | undefined) => (n == null ? "—" : `${n} %`);
const maxTranche = computed(() => Math.max(1, ...(donnees.value?.tranches ?? []).map((t) => t.pondere)));
const horizon = computed(() => {
  const d = donnees.value;
  if (!d) return 0;
  return d.tranches
    .filter((t) => t.cle !== "plus_tard" && t.cle !== "sans_date")
    .reduce((s, t) => s + t.pondere, 0);
});
const aFiabiliser = computed(() => donnees.value?.affaires.filter((a) => a.a_fiabiliser) ?? []);
const affichees = computed(() => (vue.value === "fiabiliser" ? aFiabiliser.value : donnees.value?.affaires ?? []));
const ecart = computed(() => {
  const d = donnees.value;
  if (!d || !d.calibration.suffisant || d.calibration.taux_reel == null || !d.total.nombre) return null;
  return d.total.proba_moyenne - d.calibration.taux_reel;
});
const ajusteTotal = computed(() => {
  const l = donnees.value?.par_produit.filter((p) => p.nombre > 0) ?? [];
  if (!l.length || l.some((p) => p.ajuste == null)) return null;
  return l.reduce((s, p) => s + (p.ajuste ?? 0), 0);
});
function raisons(a: Affaire) {
  const r: string[] = [];
  if (a.tranche === "en_retard") r.push("date dépassée");
  if (a.tranche === "sans_date") r.push("sans date de signature");
  if (!a.montant) r.push("montant à zéro");
  const ref = a.derniere_activite ? new Date(a.derniere_activite).getTime() : 0;
  if (!ref || Date.now() - ref > 30 * 86400000) r.push(a.derniere_activite ? "sans suivi depuis 30 jours" : "aucune activité");
  return r;
}

// --- Mise à jour d'une opportunité ---------------------------------------------------------
const edition = ref<Affaire | null>(null);
const form = ref({ date: "", proba: "" as string | number, montant: 0 });
const enCours = ref(false);
const erreurForm = ref("");
function modifier(a: Affaire) {
  edition.value = a;
  form.value = { date: a.date_prevue ?? "", proba: a.proba_perso ? a.probabilite : "", montant: a.montant };
  erreurForm.value = "";
}
async function enregistrer() {
  const a = edition.value;
  if (!a) return;
  const proba = form.value.proba === "" ? null : Number(form.value.proba);
  if (proba !== null && (!Number.isInteger(proba) || proba < 0 || proba > 100))
    return void (erreurForm.value = "La probabilité doit être un nombre entier entre 0 et 100.");
  if (!Number.isFinite(form.value.montant) || form.value.montant < 0)
    return void (erreurForm.value = "Le montant doit être positif.");
  enCours.value = true;
  const r = await essayer(
    () =>
      api(
        `/crm/opportunites/${a.id}`,
        json({ expected_close_date: form.value.date || null, probability: proba, amount_gnf: Math.round(form.value.montant) }, "PATCH"),
      ),
    "Opportunité mise à jour.",
  );
  enCours.value = false;
  if (r) {
    edition.value = null;
    await charger();
  }
}

// --- Probabilités des étapes (administration / responsable commercial) ----------------------
const modaleEtapes = ref(false);
const probasEtapes = ref<Record<string, number>>({});
const etapes = ref<{ id: string; name: string; default_probability: number; is_won: boolean; is_lost: boolean; archived_at: string | null }[]>([]);
async function ouvrirEtapes() {
  const r = await essayer(() => api<typeof etapes.value>("/crm/etapes"));
  if (!r) return;
  etapes.value = r.filter((e) => !e.is_won && !e.is_lost && !e.archived_at);
  probasEtapes.value = Object.fromEntries(etapes.value.map((e) => [e.id, e.default_probability]));
  modaleEtapes.value = true;
}
async function enregistrerEtapes() {
  enCours.value = true;
  let ok = true;
  for (const e of etapes.value) {
    const v = Number(probasEtapes.value[e.id]);
    if (v === e.default_probability) continue;
    if (!Number.isInteger(v) || v < 0 || v > 100) {
      ok = false;
      break;
    }
    const r = await essayer(() => api(`/crm/etapes/${e.id}`, json({ default_probability: v }, "PATCH")));
    if (!r) ok = false;
  }
  enCours.value = false;
  if (ok) {
    modaleEtapes.value = false;
    await charger();
  }
}

function analyseTrix() {
  const d = donnees.value;
  if (!d) return;
  const lignes = [
    `Horizon : ${libelleTranche(d.debut.slice(0, 7))} à ${libelleTranche(d.fin.slice(0, 7))}`,
    `Pipeline ouvert : ${d.total.nombre} opportunités, ${gnf(d.total.brut)} brut, ${gnf(d.total.pondere)} pondéré (probabilité moyenne ${d.total.proba_moyenne} %)`,
    `Déjà gagné ce mois : ${gnf(d.realise_mois.montant)}`,
    ...LISTE_CAT.map((c) => `${CATEGORIES[c].libelle} : ${d.categories[c].nombre} opportunités, ${gnf(d.categories[c].pondere)} pondéré`),
    ...d.tranches.filter((t) => t.nombre).map((t) => `${libelleTranche(t.cle)} : ${t.nombre} opp., ${gnf(t.pondere)} pondéré`),
    `Taux réel de réussite sur 12 mois : ${pct(d.calibration.taux_reel)} (${d.calibration.gagnees} gagnées, ${d.calibration.perdues} perdues)`,
    ...d.par_produit.map((p) => `${p.produit} : ${gnf(p.pondere)} pondéré, taux réel ${pct(p.taux_reel)}`),
    `${aFiabiliser.value.length} opportunité(s) à fiabiliser : ` +
      aFiabiliser.value.slice(0, 15).map((a) => `${a.titre} (${raisons(a).join(", ")})`).join(" ; "),
  ];
  demanderATrix(
    `Voici notre prévision de ventes :\n${lignes.map((l) => `- ${l}`).join("\n")}\n\n` +
      "Dis-moi si la prévision est réaliste, quelles opportunités sécuriser en priorité pour l'atteindre, et quelles données fiabiliser d'abord. Base-toi uniquement sur ces chiffres.",
  );
}
</script>

<template>
  <div class="previsions">
    <div class="barre-outils filtres">
      <select v-model.number="filtres.mois" class="entree" aria-label="Horizon">
        <option :value="3">3 prochains mois</option>
        <option :value="6">6 prochains mois</option>
        <option :value="12">12 prochains mois</option>
      </select>
      <select v-model="filtres.produit" class="entree" aria-label="Produit">
        <option value="">Tous les produits</option>
        <option v-for="p in produits" :key="p.id" :value="p.id">{{ p.name }}</option>
      </select>
      <select v-if="(donnees?.par_responsable.length ?? 0) > 1 || filtres.responsable" v-model="filtres.responsable" class="entree" aria-label="Responsable">
        <option value="">Toute l'équipe</option>
        <option v-for="r in donnees?.par_responsable ?? []" :key="r.responsable_id" :value="r.responsable_id">{{ r.responsable }}</option>
      </select>
      <span class="espace"></span>
      <button v-if="donnees?.total.nombre" type="button" class="btn btn-secondaire" @click="analyseTrix">
        <HugeiconsIcon :icon="SparklesIcon" :size="18" /> Analyse avec TRIX
      </button>
      <button type="button" class="btn btn-fantome" :disabled="chargement" aria-label="Actualiser" @click="charger">
        <HugeiconsIcon :icon="RefreshIcon" :size="18" />
      </button>
    </div>

    <div v-if="chargement && !donnees" class="squelettes">
      <div v-for="i in 3" :key="i" class="squelette" style="height: 110px; border-radius: 16px"></div>
    </div>

    <section v-else-if="donnees && !donnees.total.nombre && !donnees.par_produit.length" class="carte">
      <EtatVide :icone="ChartLineData02Icon" titre="Pas encore de prévision" texte="Ajoutez des opportunités avec un montant et une date de signature prévue : la prévision se calcule toute seule." />
    </section>

    <template v-else-if="donnees">
      <section class="chiffres" :class="{ attenue: chargement }">
        <div class="carte principal">
          <span>Prévision pondérée sur l'horizon</span>
          <strong>{{ gnfCompact(horizon) }}</strong>
          <small>{{ gnf(horizon) }} · retards inclus</small>
          <small>Pipeline ouvert : {{ donnees.total.nombre }} opportunité(s), {{ gnfCompact(donnees.total.brut) }} brut</small>
          <small v-if="donnees.realise_mois.montant">Déjà gagné ce mois : <b>{{ gnfCompact(donnees.realise_mois.montant) }}</b></small>
        </div>
        <div v-for="c in LISTE_CAT" :key="c" class="carte categorie" :style="{ '--c': CATEGORIES[c].couleur }">
          <span><i></i>{{ CATEGORIES[c].libelle }}</span>
          <strong>{{ gnfCompact(donnees.categories[c].pondere) }}</strong>
          <small>{{ donnees.categories[c].nombre }} opp. · {{ CATEGORIES[c].aide }}</small>
        </div>
      </section>

      <section class="carte bloc">
        <h2>Prévision mois par mois</h2>
        <p class="aide">Montant pondéré attendu selon la date de signature prévue de chaque opportunité.</p>
        <div class="graphe" role="img" aria-label="Prévision pondérée par mois">
          <div v-for="t in donnees.tranches" :key="t.cle" class="colonne" :class="{ speciale: ['en_retard', 'sans_date', 'plus_tard'].includes(t.cle), retard: t.cle === 'en_retard' && t.nombre }">
            <span class="valeur">{{ t.pondere ? gnfCompact(t.pondere).replace(' GNF', '') : '' }}</span>
            <div class="pile" :title="`${libelleTranche(t.cle)} : ${gnf(t.pondere)} (${t.nombre} opp.)`">
              <div v-for="c in LISTE_CAT" :key="c" :style="{ height: `${(t[c] / maxTranche) * 100}%`, background: CATEGORIES[c].couleur }"></div>
            </div>
            <span class="mois">{{ libelleTranche(t.cle) }}</span>
            <span class="nb">{{ t.nombre ? `${t.nombre} opp.` : '' }}</span>
          </div>
        </div>
        <ul class="legende">
          <li v-for="c in LISTE_CAT" :key="c"><i :style="{ background: CATEGORIES[c].couleur }"></i>{{ CATEGORIES[c].libelle }}</li>
        </ul>
      </section>

      <section class="carte bloc calibration">
        <h2>Vos probabilités face à vos résultats</h2>
        <template v-if="donnees.calibration.suffisant">
          <div class="comparaison">
            <div><span>Probabilité moyenne du pipeline</span><strong>{{ pct(donnees.total.proba_moyenne) }}</strong></div>
            <div><span>Taux réel de réussite (12 mois)</span><strong>{{ pct(donnees.calibration.taux_reel) }}</strong>
              <small>{{ donnees.calibration.gagnees }} gagnées · {{ donnees.calibration.perdues }} perdues</small></div>
            <div v-if="ajusteTotal != null"><span>Pipeline ajusté au taux réel</span><strong>{{ gnfCompact(ajusteTotal) }}</strong>
              <small>à comparer aux {{ gnfCompact(donnees.total.pondere) }} pondérés</small></div>
          </div>
          <p v-if="ecart != null && Math.abs(ecart) >= 10" class="message" :class="ecart > 0 ? 'optimiste' : 'prudent'">
            <HugeiconsIcon :icon="AlertCircleIcon" :size="16" />
            {{ ecart > 0
              ? `Vos probabilités sont plus optimistes de ${ecart} points que vos résultats réels : la prévision risque d'être trop haute.`
              : `Vos probabilités sont plus prudentes de ${-ecart} points que vos résultats réels : la prévision est sans doute basse.` }}
          </p>
          <p v-else-if="ecart != null" class="message juste">Vos probabilités sont proches de vos résultats réels.</p>
        </template>
        <p v-else class="aide">Il faut au moins 5 affaires gagnées ou perdues sur les 12 derniers mois pour comparer les probabilités aux résultats réels ({{ donnees.calibration.gagnees + donnees.calibration.perdues }} pour l'instant). En attendant, la prévision utilise les probabilités des étapes.</p>
      </section>

      <div class="deux">
        <section class="carte bloc">
          <h2>Par produit</h2>
          <div class="tableau-defile">
            <table>
              <thead><tr><th>Produit</th><th>Opp.</th><th>Pondéré</th><th>Proba moy.</th><th>Taux réel</th><th>Cycle</th></tr></thead>
              <tbody>
                <tr v-for="p in donnees.par_produit" :key="p.produit_id">
                  <td>{{ p.produit }}</td>
                  <td>{{ p.nombre }}</td>
                  <td>{{ gnfCompact(p.pondere) }}</td>
                  <td>{{ pct(p.proba_moyenne) }}</td>
                  <td>{{ pct(p.taux_reel) }}<small v-if="p.gagnees + p.perdues"> ({{ p.gagnees }}/{{ p.gagnees + p.perdues }})</small></td>
                  <td>{{ p.cycle_jours != null ? `${p.cycle_jours} j` : '—' }}</td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
        <section class="carte bloc">
          <div class="titre-bloc">
            <h2>Par étape</h2>
            <button v-if="donnees.peut_ajuster_etapes" type="button" class="btn btn-fantome btn-petit" @click="ouvrirEtapes">Ajuster les probabilités</button>
          </div>
          <ul class="etapes">
            <li v-for="e in donnees.par_etape" :key="e.etape_id">
              <span>{{ e.etape }} <small>{{ e.proba_etape }} %</small></span>
              <span>{{ e.nombre }} opp.</span>
              <strong>{{ gnfCompact(e.pondere) }}</strong>
            </li>
          </ul>
          <template v-if="donnees.par_responsable.length > 1">
            <h2 class="sous">Par responsable</h2>
            <ul class="etapes">
              <li v-for="r in donnees.par_responsable" :key="r.responsable_id">
                <span>{{ r.responsable ?? '—' }}</span>
                <span>dont engagé {{ gnfCompact(r.engage) }}</span>
                <strong>{{ gnfCompact(r.pondere) }}</strong>
              </li>
            </ul>
          </template>
        </section>
      </div>

      <section class="carte bloc">
        <div class="titre-bloc">
          <h2>Opportunités</h2>
          <div class="onglets" role="tablist">
            <button type="button" role="tab" :aria-selected="vue === 'fiabiliser'" :class="{ actif: vue === 'fiabiliser' }" @click="vue = 'fiabiliser'">À fiabiliser ({{ aFiabiliser.length }})</button>
            <button type="button" role="tab" :aria-selected="vue === 'toutes'" :class="{ actif: vue === 'toutes' }" @click="vue = 'toutes'">Toutes ({{ donnees.affaires.length }})</button>
          </div>
        </div>
        <p v-if="!affichees.length" class="aide">Toutes vos opportunités ont une date, un montant et un suivi récent.</p>
        <ul class="affaires">
          <li v-for="a in affichees" :key="a.id">
            <div class="infos">
              <p class="titre">{{ a.titre }}<span v-if="a.entreprise"> · {{ a.entreprise }}</span></p>
              <p class="meta">
                <span class="pastille-cat" :style="{ '--c': CATEGORIES[a.categorie].couleur }">{{ CATEGORIES[a.categorie].libelle }}</span>
                {{ a.etape }} · {{ a.probabilite }} %<template v-if="a.proba_perso"> (étape : {{ a.proba_etape }} %)</template>
                <template v-if="a.responsable"> · {{ a.responsable }}</template>
              </p>
              <p v-if="a.a_fiabiliser" class="raisons">{{ raisons(a).join(" · ") }}</p>
            </div>
            <div class="montants">
              <strong>{{ gnfCompact(a.pondere) }}</strong>
              <small>sur {{ gnfCompact(a.montant) }}</small>
              <small :class="{ rouge: a.tranche === 'en_retard' }">{{ a.date_prevue ? laDate(a.date_prevue) : 'Sans date' }}</small>
            </div>
            <button v-if="props.peutEcrire" type="button" class="btn btn-fantome btn-petit" :aria-label="`Mettre à jour ${a.titre}`" @click="modifier(a)">
              <HugeiconsIcon :icon="PencilEdit01Icon" :size="16" />
            </button>
          </li>
        </ul>
      </section>
    </template>

    <Modale :ouverte="!!edition" :titre="edition ? `Mettre à jour : ${edition.titre}` : ''" @fermer="edition = null">
      <form id="form-prevision" class="grille-formulaire" novalidate @submit.prevent="enregistrer">
        <label class="champ">Date de signature prévue
          <input v-model="form.date" class="entree" type="date" />
        </label>
        <label class="champ">Probabilité (%)
          <input v-model="form.proba" class="entree" type="number" min="0" max="100" step="1" :placeholder="edition ? `Étape : ${edition.proba_etape} %` : ''" />
        </label>
        <label class="champ pleine">Montant (GNF)
          <input v-model.number="form.montant" class="entree" type="number" min="0" step="1000" />
        </label>
        <p class="aide pleine">Laissez la probabilité vide pour reprendre celle de l'étape. La modification est inscrite au journal.</p>
        <p v-if="erreurForm" class="erreur-form pleine" role="alert">{{ erreurForm }}</p>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="edition = null">Annuler</button>
        <button type="submit" form="form-prevision" class="btn btn-primaire" :disabled="enCours">Enregistrer</button>
      </template>
    </Modale>

    <Modale :ouverte="modaleEtapes" titre="Probabilités des étapes" @fermer="modaleEtapes = false">
      <p class="aide">Probabilité appliquée aux opportunités qui n'ont pas la leur. Ajustez-les d'après le taux réel de réussite.</p>
      <div class="grille-formulaire">
        <label v-for="e in etapes" :key="e.id" class="champ">{{ e.name }} (%)
          <input v-model.number="probasEtapes[e.id]" class="entree" type="number" min="0" max="100" step="1" />
        </label>
      </div>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="modaleEtapes = false">Annuler</button>
        <button type="button" class="btn btn-primaire" :disabled="enCours" @click="enregistrerEtapes">Enregistrer</button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.previsions {
  max-width: 1080px;
}
.filtres {
  flex-wrap: wrap;
  margin-bottom: 14px;
}
.filtres select {
  width: auto;
}
.espace {
  flex: 1;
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
  grid-template-columns: 1.6fr repeat(3, 1fr);
  gap: 12px;
  margin-bottom: 14px;
}
.chiffres .carte {
  display: grid;
  align-content: start;
  gap: 4px;
  min-width: 0;
  padding: 16px 18px;
}
.chiffres span {
  display: flex;
  align-items: center;
  gap: 6px;
  color: var(--texte-discret);
  font-size: 13px;
}
.chiffres strong {
  font-size: 22px;
  white-space: nowrap;
}
.principal strong {
  color: var(--primaire, #1d4ed8);
  font-size: 30px;
}
.chiffres small {
  color: var(--texte-doux);
  font-size: 12px;
}
.categorie i {
  width: 10px;
  height: 10px;
  border-radius: 3px;
  background: var(--c);
}
.bloc {
  margin-bottom: 14px;
  padding: 18px 20px;
}
.bloc h2 {
  margin: 0 0 4px;
  font-size: 16px;
}
.bloc h2.sous {
  margin-top: 16px;
}
.aide {
  color: var(--texte-discret);
  font-size: 13px;
}
.graphe {
  display: flex;
  align-items: flex-end;
  gap: 8px;
  height: 220px;
  margin-top: 14px;
  overflow-x: auto;
}
.colonne {
  display: flex;
  flex: 1 0 56px;
  flex-direction: column;
  align-items: center;
  gap: 4px;
  height: 100%;
}
.pile {
  display: flex;
  flex: 1;
  flex-direction: column-reverse;
  justify-content: flex-start;
  width: 100%;
  max-width: 56px;
  overflow: hidden;
  border-radius: 6px 6px 0 0;
  background: #f1f5f9;
}
.speciale .pile {
  background: repeating-linear-gradient(45deg, #f8fafc, #f8fafc 6px, #f1f5f9 6px, #f1f5f9 12px);
}
.valeur,
.nb {
  min-height: 15px;
  color: var(--texte-doux);
  font-size: 11px;
  white-space: nowrap;
}
.mois {
  font-size: 12px;
  font-weight: 600;
  white-space: nowrap;
}
.retard .mois {
  color: #b91c1c;
}
.legende {
  display: flex;
  flex-wrap: wrap;
  gap: 14px;
  margin: 12px 0 0;
  padding: 0;
  list-style: none;
  font-size: 12px;
}
.legende li {
  display: flex;
  align-items: center;
  gap: 6px;
}
.legende i {
  width: 10px;
  height: 10px;
  border-radius: 3px;
}
.comparaison {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 12px;
  margin-top: 10px;
}
.comparaison div {
  display: grid;
  gap: 2px;
  padding: 12px 14px;
  border-radius: 12px;
  background: var(--bleu-50, #eff6ff);
}
.comparaison span,
.comparaison small {
  color: var(--texte-doux);
  font-size: 12px;
}
.comparaison strong {
  font-size: 22px;
}
.message {
  display: flex;
  align-items: flex-start;
  gap: 8px;
  margin: 12px 0 0;
  padding: 10px 12px;
  border-radius: 10px;
  font-size: 14px;
}
.message svg {
  flex: none;
  margin-top: 2px;
}
.optimiste {
  background: #fff7ed;
  color: #9a3412;
}
.prudent {
  background: #eff6ff;
  color: #1e40af;
}
.juste {
  background: #f0fdf4;
  color: #166534;
}
.deux {
  display: grid;
  grid-template-columns: 3fr 2fr;
  gap: 14px;
}
.deux .bloc {
  min-width: 0;
}
.tableau-defile {
  margin-top: 8px;
  overflow-x: auto;
}
table {
  width: 100%;
  border-collapse: collapse;
  font-size: 13px;
}
th {
  padding: 6px 8px;
  color: var(--texte-discret);
  font-weight: 600;
  text-align: left;
  white-space: nowrap;
}
td {
  padding: 8px;
  border-top: 1px solid #eef2f7;
  white-space: nowrap;
}
td small {
  color: var(--texte-discret);
}
.titre-bloc {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}
.etapes {
  margin: 8px 0 0;
  padding: 0;
  list-style: none;
  font-size: 13px;
}
.etapes li {
  display: grid;
  grid-template-columns: 1fr auto auto;
  gap: 12px;
  padding: 8px 0;
  border-top: 1px solid #eef2f7;
}
.etapes strong,
.montants strong {
  color: var(--texte, #0f172a);
  font-size: 15px;
  white-space: nowrap;
}
.etapes small {
  color: var(--texte-discret);
}
.onglets {
  display: flex;
  gap: 4px;
  padding: 3px;
  border-radius: 10px;
  background: #f1f5f9;
}
.onglets button {
  padding: 6px 12px;
  border: 0;
  border-radius: 8px;
  background: transparent;
  color: var(--texte-doux);
  font: inherit;
  font-size: 13px;
  cursor: pointer;
}
.onglets button.actif {
  background: #fff;
  color: var(--texte, #0f172a);
  font-weight: 600;
  box-shadow: 0 1px 2px rgb(15 23 42 / 8%);
}
.affaires {
  margin: 10px 0 0;
  padding: 0;
  list-style: none;
}
.affaires li {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 12px 0;
  border-top: 1px solid #eef2f7;
}
.infos {
  flex: 1;
  min-width: 0;
}
.infos p {
  margin: 0;
}
.titre {
  font-weight: 600;
  overflow-wrap: anywhere;
}
.titre span {
  color: var(--texte-doux);
  font-weight: 400;
}
.meta {
  margin-top: 3px !important;
  color: var(--texte-doux);
  font-size: 13px;
}
.pastille-cat {
  display: inline-block;
  margin-right: 4px;
  padding: 0 8px;
  border-left: 3px solid var(--c);
  border-radius: 6px;
  background: #f1f5f9;
  color: var(--texte);
  font-size: 12px;
  font-weight: 600;
}
.raisons {
  margin-top: 4px !important;
  color: #b45309;
  font-size: 12px;
}
.montants {
  display: grid;
  justify-items: end;
  text-align: right;
}
.montants small {
  color: var(--texte-discret);
  font-size: 12px;
}
.rouge {
  color: #b91c1c !important;
  font-weight: 600;
}
@media (max-width: 900px) {
  .chiffres {
    grid-template-columns: repeat(3, minmax(0, 1fr));
  }
  .principal {
    grid-column: 1 / -1;
  }
  .deux {
    grid-template-columns: 1fr;
  }
}
@media (max-width: 640px) {
  .chiffres strong {
    font-size: 16px;
  }
  .principal strong {
    font-size: 26px;
  }
  .chiffres .carte {
    padding: 12px;
  }
  .comparaison {
    grid-template-columns: 1fr;
  }
  .filtres select {
    flex: 1 1 calc(50% - 6px);
  }
  .espace {
    display: none;
  }
  .affaires li {
    flex-wrap: wrap;
  }
  .montants {
    justify-items: start;
    text-align: left;
  }
}
</style>
