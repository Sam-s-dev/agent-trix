<script setup lang="ts">
// Tableau de bord › Objectifs et trajectoire.
// Les chiffres (réalisé, attendu, projection, besoin par mois) sont calculés par la base avec les
// droits du membre ; cet écran ne fait qu'afficher et expliquer. Création et modification :
// accès « total » (revérifié par la base) ; jamais de suppression, seulement l'archivage.
import {
  Add01Icon,
  Archive02Icon,
  ArrowTurnBackwardIcon,
  PencilEdit02Icon,
  SparklesIcon,
  Target02Icon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, reactive, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api } from "@/lib/api";
import { demanderATrix } from "@/lib/assistant";
import { gnf, gnfCompact, laDate } from "@/lib/format";
import { libelleMois } from "@/lib/graphiques";
import { essayer, json } from "@/lib/requete";

const props = defineProps<{ peutEcrire?: boolean; peutGerer?: boolean }>();

type Indicateur = "ventes_gagnees" | "affaires_gagnees" | "encaissements";
type Statut = "atteint" | "a_venir" | "non_atteint" | "en_avance" | "dans_les_temps" | "en_retard" | "sans_acces";

interface Objectif {
  id: string;
  titre: string;
  indicateur: Indicateur;
  cible: number;
  debut: string;
  fin: string;
  note: string;
  archive: boolean;
  produit: string | null;
  produit_nom: string | null;
  realise: number | null;
  attendu_a_date: number;
  projection: number | null;
  reste: number | null;
  jours_ecoules: number;
  jours_restants: number;
  duree_jours: number;
  besoin_par_mois: number | null;
  pipeline_pondere: number | null;
  statut: Statut;
  serie: { mois: string; ideal: number; realise: number | null }[];
}

const INDICATEURS: Record<Indicateur, string> = {
  ventes_gagnees: "Ventes gagnées (montant)",
  affaires_gagnees: "Affaires gagnées (nombre)",
  encaissements: "Encaissements",
};
const STATUTS: Record<Statut, { texte: string; classe: string }> = {
  atteint: { texte: "Atteint", classe: "succes" },
  en_avance: { texte: "En avance", classe: "succes" },
  dans_les_temps: { texte: "Dans les temps", classe: "neutre" },
  en_retard: { texte: "En retard", classe: "danger" },
  a_venir: { texte: "À venir", classe: "neutre" },
  non_atteint: { texte: "Non atteint", classe: "danger" },
  sans_acces: { texte: "Chiffres réservés", classe: "neutre" },
};

const objectifs = ref<Objectif[]>([]);
const produits = ref<{ id: string; name: string }[]>([]);
const chargement = ref(true);
const voirArchives = ref(false);

async function charger() {
  chargement.value = true;
  objectifs.value = (await essayer(() => api<Objectif[]>(`/objectifs?archives=${voirArchives.value}`))) ?? [];
  chargement.value = false;
}
onMounted(async () => {
  await charger();
  if (props.peutGerer) produits.value = await api<{ id: string; name: string }[]>("/crm/produits").catch(() => []);
});

const valeur = (o: Objectif, n: number | null) =>
  n === null ? "—" : o.indicateur === "affaires_gagnees" ? `${n} affaire${n > 1 ? "s" : ""}` : gnfCompact(n);
const pourcent = (o: Objectif, n: number | null) => (n === null || !o.cible ? 0 : Math.round((n / o.cible) * 100));

/** Une phrase claire, calculée à partir des chiffres de la base (jamais inventée). */
function constat(o: Objectif): string {
  if (o.statut === "sans_acces") return "Votre rôle ne donne pas accès aux chiffres de cet objectif.";
  if (o.statut === "a_venir") return `Commence le ${laDate(o.debut)}.`;
  if (o.statut === "atteint") return `Objectif atteint : ${valeur(o, o.realise)} pour ${valeur(o, o.cible)} visés.`;
  if (o.statut === "non_atteint") return `Période terminée à ${pourcent(o, o.realise)} % de l'objectif.`;
  const projete = o.projection === null ? "" : `Au rythme actuel : ${valeur(o, o.projection)} à l'échéance (${pourcent(o, o.projection)} %). `;
  if (!o.reste) return projete;
  // Moins d'un mois restant : un « besoin par mois » serait trompeur, on donne le reste à faire.
  const besoin = moinsDUnMois(o)
    ? `Il reste ${valeur(o, o.reste)} à faire en ${o.jours_restants} jour${o.jours_restants > 1 ? "s" : ""}.`
    : `Il faut ${valeur(o, o.besoin_par_mois)} par mois d'ici le ${laDate(o.fin)}.`;
  return projete + besoin;
}
const moinsDUnMois = (o: Objectif) => o.jours_restants <= 31;

// Courbe cumulée : réalisé (plein) et trajectoire idéale (pointillés), en SVG simple.
function courbes(o: Objectif) {
  const n = o.serie.length;
  const max = Math.max(o.cible, ...o.serie.map((p) => p.realise ?? 0), 1);
  const x = (i: number) => (n < 2 ? 50 : 4 + (i / (n - 1)) * 92);
  const y = (v: number) => 46 - (v / max) * 40;
  const ideal = o.serie.map((p, i) => `${x(i)},${y(p.ideal)}`).join(" ");
  const reel = o.serie
    .map((p, i) => (p.realise === null ? null : `${x(i)},${y(p.realise)}`))
    .filter(Boolean)
    .join(" ");
  return { ideal, reel, cible: y(o.cible) };
}

function demanderPlan(o: Objectif) {
  demanderATrix(
    `Objectif « ${o.titre} » : ${valeur(o, o.cible)} entre le ${laDate(o.debut)} et le ${laDate(o.fin)}, ` +
      `réalisé ${valeur(o, o.realise)}, il reste ${valeur(o, o.reste)}. ` +
      "Avec les outils crm_analyses et crm_catalogue, propose un plan d'action concret et chiffré pour l'atteindre, " +
      "uniquement à partir de nos vraies données.",
  );
}

// ------------------------------------------------------------------ création et modification
const modale = ref(false);
const enCours = ref(false);
const edition = ref<string | null>(null);
const vide = () => {
  const j = new Date();
  const debut = new Date(j.getFullYear(), j.getMonth(), 1);
  const fin = new Date(j.getFullYear(), 11, 31);
  const iso = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
  return { titre: "", indicateur: "ventes_gagnees" as Indicateur, cible: "", debut: iso(debut), fin: iso(fin), product_id: "", note: "" };
};
const form = reactive(vide());
const erreurForm = ref("");
const cibleNombre = computed(() => Number(String(form.cible).replace(/[^\d]/g, "")) || 0);

function ouvrir(o?: Objectif) {
  Object.assign(form, vide());
  erreurForm.value = "";
  edition.value = o?.id ?? null;
  if (o) {
    Object.assign(form, {
      titre: o.titre,
      indicateur: o.indicateur,
      cible: String(o.cible),
      debut: o.debut,
      fin: o.fin,
      product_id: o.produit ?? "",
      note: o.note,
    });
  }
  modale.value = true;
}

async function enregistrer() {
  erreurForm.value = "";
  if (form.titre.trim().length < 3) return (erreurForm.value = "Donnez un nom à l'objectif (3 caractères au moins).");
  if (!cibleNombre.value) return (erreurForm.value = "Indiquez la cible (un nombre supérieur à 0).");
  if (!form.debut || !form.fin || form.fin < form.debut) return (erreurForm.value = "La date de fin doit suivre la date de début.");
  const corps = {
    titre: form.titre.trim(),
    indicateur: form.indicateur,
    cible: cibleNombre.value,
    debut: form.debut,
    fin: form.fin,
    product_id: form.indicateur === "encaissements" ? null : form.product_id || null,
    note: form.note.trim(),
  };
  enCours.value = true;
  const ok = await essayer(
    () => (edition.value ? api(`/objectifs/${edition.value}`, json(corps, "PATCH")) : api("/objectifs", json(corps))),
    edition.value ? "Objectif enregistré." : "Objectif créé.",
  );
  enCours.value = false;
  if (ok) {
    modale.value = false;
    await charger();
  }
}

async function basculerArchive(o: Objectif) {
  const action = o.archive ? "restaurer" : "archiver";
  if (await essayer(() => api(`/objectifs/${o.id}/${action}`, json({})), o.archive ? "Objectif restauré." : "Objectif archivé.")) {
    await charger();
  }
}
</script>

<template>
  <div>
    <div class="barre-outils">
      <div class="onglets espace-flex" role="tablist">
        <button type="button" role="tab" :aria-selected="!voirArchives" :class="{ actif: !voirArchives }" @click="voirArchives = false; charger()">
          En cours
        </button>
        <button type="button" role="tab" :aria-selected="voirArchives" :class="{ actif: voirArchives }" @click="voirArchives = true; charger()">
          Archivés
        </button>
      </div>
      <button v-if="peutGerer" type="button" class="btn btn-primaire" @click="ouvrir()">
        <HugeiconsIcon :icon="Add01Icon" :size="18" /> Nouvel objectif
      </button>
    </div>

    <div v-if="chargement" class="liste">
      <div v-for="i in 2" :key="i" class="squelette" style="height: 260px; border-radius: 16px"></div>
    </div>
    <section v-else-if="!objectifs.length" class="carte">
      <EtatVide
        :icone="Target02Icon"
        :titre="voirArchives ? 'Aucun objectif archivé' : 'Aucun objectif pour l\'instant'"
        :texte="voirArchives ? '' : 'Fixez une cible (par exemple 15 000 000 GNF de ventes d\'ici la fin de l\'année) : TRIX calcule chaque jour où vous en êtes et ce qu\'il reste à faire.'"
      >
        <button v-if="peutGerer && !voirArchives" type="button" class="btn btn-primaire" @click="ouvrir()">
          <HugeiconsIcon :icon="Add01Icon" :size="18" /> Fixer un objectif
        </button>
      </EtatVide>
    </section>

    <div v-else class="liste">
      <article v-for="(o, i) in objectifs" :key="o.id" class="carte objectif apparait" :style="{ '--i': i }">
        <header>
          <div class="titre-bloc">
            <h3>{{ o.titre }}</h3>
            <p class="meta">
              {{ INDICATEURS[o.indicateur] }}<template v-if="o.produit_nom"> · {{ o.produit_nom }}</template>
              · du {{ laDate(o.debut) }} au {{ laDate(o.fin) }}
            </p>
          </div>
          <span class="pastille-etat" :class="STATUTS[o.statut].classe">{{ STATUTS[o.statut].texte }}</span>
        </header>

        <div class="progression">
          <p class="chiffres">
            <strong>{{ valeur(o, o.realise) }}</strong>
            <span>sur {{ o.indicateur === "affaires_gagnees" ? valeur(o, o.cible) : gnf(o.cible) }}</span>
            <span v-if="o.realise !== null" class="pc">{{ pourcent(o, o.realise) }} %</span>
          </p>
          <div
            class="barre"
            role="progressbar"
            :aria-valuenow="pourcent(o, o.realise)"
            aria-valuemin="0"
            aria-valuemax="100"
            :aria-label="`Avancement de ${o.titre}`"
          >
            <span class="rempli" :class="STATUTS[o.statut].classe" :style="{ width: `${Math.min(100, pourcent(o, o.realise))}%` }"></span>
            <span
              v-if="o.statut !== 'a_venir' && o.statut !== 'sans_acces'"
              class="repere"
              :style="{ left: `${Math.min(100, pourcent(o, o.attendu_a_date))}%` }"
              :title="`Attendu à ce jour : ${valeur(o, o.attendu_a_date)}`"
            ></span>
          </div>
          <p class="constat">{{ constat(o) }}</p>
        </div>

        <dl v-if="o.realise !== null" class="indicateurs">
          <div><dt>Attendu à ce jour</dt><dd>{{ valeur(o, o.attendu_a_date) }}</dd></div>
          <div><dt>Projection à l'échéance</dt><dd>{{ valeur(o, o.projection) }}</dd></div>
          <div><dt>Reste à faire</dt><dd>{{ valeur(o, o.reste) }}</dd></div>
          <div><dt>Jours restants</dt><dd>{{ o.jours_restants }}</dd></div>
          <div v-if="o.besoin_par_mois && !moinsDUnMois(o)"><dt>Besoin par mois</dt><dd>{{ valeur(o, o.besoin_par_mois) }}</dd></div>
          <div v-if="o.pipeline_pondere !== null">
            <dt>Pipeline pondéré avant l'échéance</dt><dd>{{ gnfCompact(o.pipeline_pondere) }}</dd>
          </div>
        </dl>

        <figure v-if="o.realise !== null && o.serie.length > 1" class="trajectoire">
          <svg viewBox="0 0 100 50" preserveAspectRatio="none" role="img" :aria-label="`Trajectoire de ${o.titre}`">
            <line x1="0" x2="100" :y1="courbes(o).cible" :y2="courbes(o).cible" class="ligne-cible" />
            <polyline :points="courbes(o).ideal" class="ligne-ideale" />
            <polyline v-if="courbes(o).reel" :points="courbes(o).reel" class="ligne-reelle" />
          </svg>
          <figcaption>
            <span>{{ libelleMois(o.serie[0].mois) }}</span>
            <span class="legende"><i class="plein"></i> réalisé cumulé <i class="pointille"></i> trajectoire idéale</span>
            <span>{{ libelleMois(o.serie[o.serie.length - 1].mois) }}</span>
          </figcaption>
        </figure>

        <p v-if="o.note" class="note">{{ o.note }}</p>

        <footer>
          <button
            v-if="!o.archive && o.indicateur !== 'encaissements' && o.statut !== 'atteint' && o.statut !== 'sans_acces'"
            type="button"
            class="btn btn-secondaire btn-petit"
            @click="demanderPlan(o)"
          >
            <HugeiconsIcon :icon="SparklesIcon" :size="16" /> Plan d'action avec TRIX
          </button>
          <span class="espace-flex"></span>
          <button v-if="peutGerer && !o.archive" type="button" class="btn btn-fantome btn-petit" @click="ouvrir(o)">
            <HugeiconsIcon :icon="PencilEdit02Icon" :size="16" /> Modifier
          </button>
          <button v-if="peutGerer" type="button" class="btn btn-fantome btn-petit" @click="basculerArchive(o)">
            <HugeiconsIcon :icon="o.archive ? ArrowTurnBackwardIcon : Archive02Icon" :size="16" />
            {{ o.archive ? "Restaurer" : "Archiver" }}
          </button>
        </footer>
      </article>
    </div>

    <Modale :ouverte="modale" :titre="edition ? 'Modifier l\'objectif' : 'Nouvel objectif'" large @fermer="modale = false">
      <form id="form-objectif" class="grille-formulaire" novalidate @submit.prevent="enregistrer">
        <label class="champ pleine">Nom de l'objectif *
          <input v-model="form.titre" class="entree" maxlength="120" placeholder="Ex. 15 millions de ventes en 2027" />
        </label>
        <label class="champ">Ce que l'on mesure *
          <select v-model="form.indicateur" class="entree">
            <option v-for="(libelle, cle) in INDICATEURS" :key="cle" :value="cle">{{ libelle }}</option>
          </select>
        </label>
        <label class="champ">{{ form.indicateur === "affaires_gagnees" ? "Nombre d'affaires visé *" : "Montant visé (GNF) *" }}
          <input v-model="form.cible" class="entree" inputmode="numeric" maxlength="16" placeholder="15000000" />
          <small v-if="cibleNombre && form.indicateur !== 'affaires_gagnees'" class="aide">{{ gnf(cibleNombre) }}</small>
        </label>
        <label class="champ">Début *<input v-model="form.debut" class="entree" type="date" /></label>
        <label class="champ">Fin *<input v-model="form.fin" class="entree" type="date" /></label>
        <label v-if="form.indicateur !== 'encaissements'" class="champ pleine">Produit (facultatif)
          <select v-model="form.product_id" class="entree">
            <option value="">Tous les produits</option>
            <option v-for="p in produits" :key="p.id" :value="p.id">{{ p.name }}</option>
          </select>
        </label>
        <label class="champ pleine">Note (facultatif)
          <textarea v-model="form.note" class="entree" maxlength="500" rows="2"></textarea>
        </label>
        <p v-if="erreurForm" class="erreur-form pleine" role="alert">{{ erreurForm }}</p>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="modale = false">Annuler</button>
        <button type="submit" form="form-objectif" class="btn btn-primaire" :disabled="enCours">
          {{ edition ? "Enregistrer" : "Créer l'objectif" }}
        </button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.onglets {
  display: flex;
  gap: 6px;
}
.onglets button {
  padding: 8px 14px;
  border: 1px solid var(--bordure, #e2e8f0);
  border-radius: 999px;
  background: #fff;
  color: var(--texte-doux);
  font: inherit;
  font-size: 14px;
  cursor: pointer;
}
.onglets button.actif {
  border-color: var(--bleu-600, #2563eb);
  background: var(--bleu-50);
  color: var(--bleu-700, #1d4ed8);
  font-weight: 600;
}
.liste {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(min(100%, 460px), 1fr));
  gap: 16px;
}
.objectif {
  display: flex;
  flex-direction: column;
  gap: 16px;
  min-width: 0;
  padding: 20px;
}
.objectif header {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 12px;
}
.titre-bloc {
  min-width: 0;
}
h3 {
  margin: 0;
  font-size: 17px;
  overflow-wrap: anywhere;
}
.meta {
  margin: 4px 0 0;
  color: var(--texte-discret);
  font-size: 13px;
}
.chiffres {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  gap: 6px 10px;
  margin: 0 0 10px;
}
.chiffres strong {
  font-size: 26px;
  letter-spacing: -0.02em;
}
.chiffres span {
  color: var(--texte-doux);
}
.chiffres .pc {
  margin-left: auto;
  color: var(--bleu-700, #1d4ed8);
  font-weight: 700;
}
.barre {
  position: relative;
  height: 12px;
  border-radius: 999px;
  background: var(--bleu-50);
  overflow: visible;
}
.rempli {
  display: block;
  height: 100%;
  border-radius: inherit;
  background: linear-gradient(90deg, #1d4ed8, #3b82f6);
  transition: width 0.8s ease;
}
.rempli.succes {
  background: linear-gradient(90deg, #15803d, #22c55e);
}
.rempli.danger {
  background: linear-gradient(90deg, #c2410c, #f97316);
}
.repere {
  position: absolute;
  top: -4px;
  width: 3px;
  height: 20px;
  margin-left: -1.5px;
  border-radius: 2px;
  background: #0f172a;
}
.constat {
  margin: 10px 0 0;
  color: var(--texte-doux);
  font-size: 14px;
}
.indicateurs {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(140px, 1fr));
  gap: 10px;
  margin: 0;
}
.indicateurs div {
  padding: 10px 12px;
  border-radius: 12px;
  background: var(--bleu-50);
}
.indicateurs dt {
  color: var(--texte-discret);
  font-size: 12px;
}
.indicateurs dd {
  margin: 2px 0 0;
  font-weight: 700;
}
.trajectoire {
  margin: 0;
}
.trajectoire svg {
  display: block;
  width: 100%;
  height: 120px;
}
.ligne-cible {
  stroke: #cbd5e1;
  stroke-width: 0.4;
  vector-effect: non-scaling-stroke;
}
.ligne-ideale {
  fill: none;
  stroke: #94a3b8;
  stroke-width: 1.5;
  stroke-dasharray: 5 4;
  vector-effect: non-scaling-stroke;
}
.ligne-reelle {
  fill: none;
  stroke: #1d4ed8;
  stroke-width: 2.5;
  stroke-linejoin: round;
  vector-effect: non-scaling-stroke;
}
figcaption {
  display: flex;
  flex-wrap: wrap;
  justify-content: space-between;
  gap: 4px 10px;
  margin-top: 6px;
  color: var(--texte-discret);
  font-size: 12px;
}
.legende {
  display: flex;
  align-items: center;
  gap: 6px;
}
.legende i {
  display: inline-block;
  width: 16px;
  height: 0;
  border-top: 2.5px solid #1d4ed8;
}
.legende i.pointille {
  margin-left: 6px;
  border-top: 2px dashed #94a3b8;
}
.note {
  margin: 0;
  padding: 10px 12px;
  border-left: 3px solid var(--bleu-200, #bfdbfe);
  color: var(--texte-doux);
  font-size: 14px;
}
.objectif footer {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
}
.espace-flex {
  flex: 1;
}
.aide {
  color: var(--texte-discret);
  font-size: 12px;
}
.erreur-form {
  margin: 0;
  color: #b91c1c;
  font-size: 14px;
}
@media (max-width: 640px) {
  .objectif {
    padding: 16px;
  }
  .chiffres strong {
    font-size: 22px;
  }
}
</style>
