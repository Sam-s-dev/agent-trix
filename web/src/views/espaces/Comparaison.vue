<script setup lang="ts">
// Tableau de bord › Comparaison de périodes : les mêmes indicateurs sur deux périodes, calculés par
// la base avec les droits du rôle (un commercial compare ses propres affaires). Rien n'est saisi.
import { ArrowDown01Icon, ArrowUp01Icon, Calendar03Icon, SparklesIcon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref, watch } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import { api } from "@/lib/api";
import { demanderATrix } from "@/lib/assistant";
import { gnf, gnfCompact } from "@/lib/format";
import { essayer } from "@/lib/requete";

type Valeurs = Record<string, number | null>;
interface Resultat {
  a: { debut: string; fin: string };
  b: { debut: string; fin: string };
  ventes: { a: Valeurs; b: Valeurs } | null;
  facturation: { a: Valeurs; b: Valeurs } | null;
  par_produit: { produit: string; nom: string; a: number; b: number }[] | null;
  courbe: {
    indicateur: "ventes_gagnees" | "encaissements";
    pas_jours: number;
    points: { jour: number; a: number | null; b: number | null }[];
  } | null;
}

type Format = "gnf" | "nombre" | "pourcent";
interface Indicateur {
  cle: string;
  libelle: string;
  format: Format;
  inverse?: boolean; // une hausse est une mauvaise nouvelle
}
const VENTES: Indicateur[] = [
  { cle: "gagne_montant", libelle: "Ventes gagnées", format: "gnf" },
  { cle: "gagne_nombre", libelle: "Affaires gagnées", format: "nombre" },
  { cle: "taux_transformation", libelle: "Taux de transformation", format: "pourcent" },
  { cle: "panier_moyen", libelle: "Panier moyen", format: "gnf" },
  { cle: "nouvelles_montant", libelle: "Nouvelles affaires (montant)", format: "gnf" },
  { cle: "nouvelles_nombre", libelle: "Nouvelles affaires", format: "nombre" },
  { cle: "perdu_nombre", libelle: "Affaires perdues", format: "nombre", inverse: true },
  { cle: "activites", libelle: "Activités (appels, RDV, messages)", format: "nombre" },
  { cle: "nouveaux_contacts", libelle: "Nouveaux contacts", format: "nombre" },
];
const FACTURATION: Indicateur[] = [
  { cle: "facture", libelle: "Facturé", format: "gnf" },
  { cle: "encaisse", libelle: "Encaissé", format: "gnf" },
  { cle: "nb_factures", libelle: "Factures émises", format: "nombre" },
];

// --- Périodes -------------------------------------------------------------------------------
const iso = (d: Date) =>
  `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
/** Même jour, n mois plus tôt (borné à la fin du mois : 31 mars → 28 février). */
function moisAvant(d: Date, n: number) {
  const r = new Date(d.getFullYear(), d.getMonth() - n, 1);
  const dernier = new Date(r.getFullYear(), r.getMonth() + 1, 0).getDate();
  r.setDate(Math.min(d.getDate(), dernier));
  return r;
}
const plusJours = (d: Date, n: number) => new Date(d.getFullYear(), d.getMonth(), d.getDate() + n);

type Preset = "mois" | "mois_an" | "trimestre" | "annee" | "30j" | "perso";
const PRESETS: { id: Preset; libelle: string }[] = [
  { id: "mois", libelle: "Ce mois / mois précédent" },
  { id: "mois_an", libelle: "Ce mois / il y a un an" },
  { id: "trimestre", libelle: "Ce trimestre / précédent" },
  { id: "annee", libelle: "Cette année / l'an dernier" },
  { id: "30j", libelle: "30 derniers jours" },
  { id: "perso", libelle: "Personnalisée" },
];

/** Périodes « à date » : on compare le même nombre de jours écoulés, pour être juste. */
function periodes(p: Preset): [string, string, string, string] | null {
  const auj = new Date();
  auj.setHours(0, 0, 0, 0);
  const debutMois = new Date(auj.getFullYear(), auj.getMonth(), 1);
  switch (p) {
    case "mois":
      return [iso(debutMois), iso(auj), iso(moisAvant(debutMois, 1)), iso(moisAvant(auj, 1))];
    case "mois_an":
      return [iso(debutMois), iso(auj), iso(moisAvant(debutMois, 12)), iso(moisAvant(auj, 12))];
    case "trimestre": {
      const debutT = new Date(auj.getFullYear(), Math.floor(auj.getMonth() / 3) * 3, 1);
      const ecart = Math.round((auj.getTime() - debutT.getTime()) / 86_400_000);
      const debutB = moisAvant(debutT, 3);
      return [iso(debutT), iso(auj), iso(debutB), iso(new Date(Math.min(plusJours(debutB, ecart).getTime(), plusJours(debutT, -1).getTime())))];
    }
    case "annee": {
      const debutA = new Date(auj.getFullYear(), 0, 1);
      return [iso(debutA), iso(auj), iso(new Date(auj.getFullYear() - 1, 0, 1)), iso(moisAvant(auj, 12))];
    }
    case "30j":
      return [iso(plusJours(auj, -29)), iso(auj), iso(plusJours(auj, -59)), iso(plusJours(auj, -30))];
    default:
      return null;
  }
}

const preset = ref<Preset>("mois");
const perso = ref({ aDebut: "", aFin: "", bDebut: "", bFin: "" });
const resultat = ref<Resultat | null>(null);
const chargement = ref(false);
const erreurPerso = ref("");

async function charger() {
  let p = periodes(preset.value);
  if (!p) {
    const { aDebut, aFin, bDebut, bFin } = perso.value;
    if (!aDebut || !aFin || !bDebut || !bFin) {
      erreurPerso.value = "Choisissez les quatre dates.";
      return;
    }
    if (aFin < aDebut || bFin < bDebut) {
      erreurPerso.value = "Pour chaque période, la fin doit suivre le début.";
      return;
    }
    p = [aDebut, aFin, bDebut, bFin];
  }
  erreurPerso.value = "";
  chargement.value = true;
  const [a_debut, a_fin, b_debut, b_fin] = p;
  const q = new URLSearchParams({ a_debut, a_fin, b_debut, b_fin });
  resultat.value = (await essayer(() => api<Resultat>(`/moi/comparaison?${q}`))) ?? resultat.value;
  chargement.value = false;
}
onMounted(charger);
watch(preset, (p) => {
  if (p === "perso") {
    // Point de départ : les périodes actuellement affichées.
    if (resultat.value && !perso.value.aDebut) {
      perso.value = {
        aDebut: resultat.value.a.debut,
        aFin: resultat.value.a.fin,
        bDebut: resultat.value.b.debut,
        bFin: resultat.value.b.fin,
      };
    }
  } else {
    charger();
  }
});

// --- Affichage ------------------------------------------------------------------------------
const court = new Intl.DateTimeFormat("fr-FR", { day: "numeric", month: "short", year: "numeric" });
const plage = (p: { debut: string; fin: string }) =>
  `${court.format(new Date(`${p.debut}T00:00:00`))} → ${court.format(new Date(`${p.fin}T00:00:00`))}`;

function valeur(v: number | null | undefined, f: Format) {
  if (v === null || v === undefined) return "—";
  if (f === "gnf") return gnf(v);
  if (f === "pourcent") return `${v} %`;
  return new Intl.NumberFormat("fr-FR").format(v);
}

interface Ecart {
  texte: string;
  sens: "hausse" | "baisse" | "egal";
  bon: boolean | null;
}
function ecart(a: number | null | undefined, b: number | null | undefined, ind: Indicateur): Ecart | null {
  if (a === null || a === undefined || b === null || b === undefined) return null;
  if (a === b) return { texte: "Stable", sens: "egal", bon: null };
  const sens = a > b ? "hausse" : "baisse";
  const bon = (sens === "hausse") !== Boolean(ind.inverse);
  let texte: string;
  if (ind.format === "pourcent") texte = `${a > b ? "+" : "−"}${Math.abs(a - b)} pt`;
  else if (b === 0) texte = "Nouveau";
  else texte = `${a > b ? "+" : "−"}${new Intl.NumberFormat("fr-FR", { maximumFractionDigits: 0 }).format(Math.abs(((a - b) / b) * 100))} %`;
  return { texte, sens, bon };
}

const blocs = computed(() => {
  const r = resultat.value;
  if (!r) return [];
  const liste: { titre: string; a: Valeurs; b: Valeurs; indicateurs: Indicateur[] }[] = [];
  if (r.ventes) liste.push({ titre: "Ventes", a: r.ventes.a, b: r.ventes.b, indicateurs: VENTES });
  if (r.facturation) liste.push({ titre: "Facturation et trésorerie", a: r.facturation.a, b: r.facturation.b, indicateurs: FACTURATION });
  return liste;
});

// Courbe cumulée : A en trait plein, B en pointillé, sur la même échelle.
const courbe = computed(() => {
  const c = resultat.value?.courbe;
  if (!c || !c.points.length) return null;
  const dernierJour = c.points[c.points.length - 1].jour || 1;
  const max = Math.max(1, ...c.points.flatMap((p) => [p.a ?? 0, p.b ?? 0]));
  const trace = (cle: "a" | "b") =>
    c.points
      .filter((p) => p[cle] !== null)
      .map((p) => `${((p.jour / dernierJour) * 100).toFixed(2)},${(48 - ((p[cle] as number) / max) * 44).toFixed(2)}`)
      .join(" ");
  const fin = (cle: "a" | "b") => [...c.points].reverse().find((p) => p[cle] !== null)?.[cle] ?? 0;
  return {
    libelle: c.indicateur === "ventes_gagnees" ? "Ventes gagnées cumulées" : "Encaissements cumulés",
    a: trace("a"),
    b: trace("b"),
    finA: fin("a"),
    finB: fin("b"),
    max,
    jours: dernierJour + 1,
  };
});

const produits = computed(() => resultat.value?.par_produit ?? []);
const rien = computed(() => resultat.value !== null && !blocs.value.length);

function analyser() {
  const r = resultat.value;
  if (!r) return;
  const lignes = blocs.value.flatMap((bl) =>
    bl.indicateurs.map((i) => `- ${i.libelle} : ${valeur(bl.a[i.cle], i.format)} contre ${valeur(bl.b[i.cle], i.format)}`),
  );
  const prod = produits.value.map((p) => `- ${p.nom} : ${gnf(p.a)} contre ${gnf(p.b)}`);
  demanderATrix(
    `Compare ces deux périodes de TRILLIONX. Période étudiée : ${plage(r.a)} ; référence : ${plage(r.b)}.\n` +
      `${lignes.join("\n")}${prod.length ? `\nVentes gagnées par produit :\n${prod.join("\n")}` : ""}\n\n` +
      "Explique ce qui a changé et pourquoi c'est probable, sans inventer de chiffre, puis propose 3 actions concrètes pour la suite.",
  );
}
</script>

<template>
  <div class="comparaison">
    <div class="barre-outils">
      <label class="choix">
        <HugeiconsIcon :icon="Calendar03Icon" :size="18" />
        <span class="sr-only">Périodes à comparer</span>
        <select v-model="preset">
          <option v-for="p in PRESETS" :key="p.id" :value="p.id">{{ p.libelle }}</option>
        </select>
      </label>
      <button v-if="blocs.length" type="button" class="btn btn-secondaire" @click="analyser">
        <HugeiconsIcon :icon="SparklesIcon" :size="18" /> Analyser avec TRIX
      </button>
    </div>

    <form v-if="preset === 'perso'" class="carte perso" @submit.prevent="charger">
      <fieldset>
        <legend>Période étudiée</legend>
        <label>Du <input v-model="perso.aDebut" type="date" required /></label>
        <label>au <input v-model="perso.aFin" type="date" required /></label>
      </fieldset>
      <fieldset>
        <legend>Comparée à</legend>
        <label>Du <input v-model="perso.bDebut" type="date" required /></label>
        <label>au <input v-model="perso.bFin" type="date" required /></label>
      </fieldset>
      <button type="submit" class="btn btn-primaire" :disabled="chargement">Comparer</button>
      <p v-if="erreurPerso" class="erreur" role="alert">{{ erreurPerso }}</p>
    </form>

    <p v-if="resultat" class="periodes">
      <span class="pastille a">{{ plage(resultat.a) }}</span>
      <span class="contre">comparée à</span>
      <span class="pastille b">{{ plage(resultat.b) }}</span>
    </p>

    <div v-if="chargement && !resultat" class="grille">
      <div v-for="i in 6" :key="i" class="squelette" style="height: 104px; border-radius: 14px"></div>
    </div>
    <section v-else-if="rien" class="carte">
      <EtatVide
        :icone="Calendar03Icon"
        titre="Rien à comparer pour votre rôle"
        texte="Cette comparaison porte sur les ventes et la facturation, auxquelles votre rôle n'a pas accès."
      />
    </section>

    <template v-else-if="resultat">
      <section v-for="bl in blocs" :key="bl.titre" class="bloc" :class="{ attenue: chargement }">
        <h2>{{ bl.titre }}</h2>
        <div class="grille">
          <article v-for="(ind, i) in bl.indicateurs" :key="ind.cle" class="carte indicateur apparait" :style="{ '--i': i }">
            <p class="libelle">{{ ind.libelle }}</p>
            <p class="valeur">{{ valeur(bl.a[ind.cle], ind.format) }}</p>
            <p class="reference">
              <span>avant : {{ valeur(bl.b[ind.cle], ind.format) }}</span>
              <span
                v-if="ecart(bl.a[ind.cle], bl.b[ind.cle], ind)"
                class="ecart"
                :class="{
                  bon: ecart(bl.a[ind.cle], bl.b[ind.cle], ind)!.bon === true,
                  mauvais: ecart(bl.a[ind.cle], bl.b[ind.cle], ind)!.bon === false,
                }"
              >
                <HugeiconsIcon
                  v-if="ecart(bl.a[ind.cle], bl.b[ind.cle], ind)!.sens !== 'egal'"
                  :icon="ecart(bl.a[ind.cle], bl.b[ind.cle], ind)!.sens === 'hausse' ? ArrowUp01Icon : ArrowDown01Icon"
                  :size="14"
                />
                {{ ecart(bl.a[ind.cle], bl.b[ind.cle], ind)!.texte }}
              </span>
            </p>
          </article>
        </div>
      </section>

      <section v-if="courbe" class="carte graphique" :class="{ attenue: chargement }">
        <h2>{{ courbe.libelle }}</h2>
        <svg viewBox="0 0 100 50" preserveAspectRatio="none" role="img" :aria-label="`${courbe.libelle} : ${gnf(courbe.finA)} contre ${gnf(courbe.finB)}`">
          <line x1="0" y1="48" x2="100" y2="48" class="axe" />
          <polyline v-if="courbe.b" :points="courbe.b" class="ligne-b" />
          <polyline v-if="courbe.a" :points="courbe.a" class="ligne-a" />
        </svg>
        <div class="legende">
          <span><i class="trait a"></i> Période étudiée : <strong>{{ gnfCompact(courbe.finA) }}</strong></span>
          <span><i class="trait b"></i> Référence : <strong>{{ gnfCompact(courbe.finB) }}</strong></span>
          <span class="discret">jour 1 → jour {{ courbe.jours }}</span>
        </div>
      </section>

      <section v-if="produits.length" class="carte produits" :class="{ attenue: chargement }">
        <h2>Ventes gagnées par produit</h2>
        <div class="defile">
          <table class="tableau">
            <thead>
              <tr><th>Produit</th><th class="nombre">Période étudiée</th><th class="nombre">Référence</th><th class="nombre">Écart</th></tr>
            </thead>
            <tbody>
              <tr v-for="p in produits" :key="p.produit">
                <td class="nom">{{ p.nom }}</td>
                <td class="nombre" data-libelle="Période étudiée">{{ gnf(p.a) }}</td>
                <td class="nombre" data-libelle="Référence">{{ gnf(p.b) }}</td>
                <td class="nombre">
                  <span
                    class="ecart"
                    :class="{ bon: p.a > p.b, mauvais: p.a < p.b }"
                  >{{ ecart(p.a, p.b, VENTES[0])?.texte }}</span>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </section>
      <p class="note">
        Les périodes prédéfinies comparent le même nombre de jours écoulés (par exemple du 1er au 21 de ce mois contre du
        1er au 21 du mois précédent). Chiffres calculés en direct avec les droits de votre rôle.
      </p>
    </template>
  </div>
</template>

<style scoped>
.comparaison {
  max-width: 1080px;
}
.choix {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  padding: 0 12px;
  border: 1px solid var(--bordure, #e2e8f0);
  border-radius: 12px;
  background: #fff;
  color: var(--bleu-700, #1d4ed8);
}
.choix select {
  min-height: 42px;
  border: 0;
  background: transparent;
  color: var(--texte, #0f172a);
  font: inherit;
  font-weight: 600;
  cursor: pointer;
}
.choix select:focus {
  outline: none;
}
.choix:focus-within {
  outline: 2px solid var(--bleu-600, #2563eb);
  outline-offset: 2px;
}
.perso {
  display: flex;
  flex-wrap: wrap;
  align-items: flex-end;
  gap: 14px;
  margin-bottom: 14px;
}
.perso fieldset {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  margin: 0;
  padding: 0;
  border: 0;
}
.perso legend {
  margin-bottom: 6px;
  font-size: 13px;
  font-weight: 600;
}
.perso label {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 14px;
}
.erreur {
  flex-basis: 100%;
  margin: 0;
  color: #b91c1c;
  font-size: 14px;
}
.periodes {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
  margin: 0 0 18px;
  font-size: 14px;
}
.pastille {
  padding: 4px 12px;
  border-radius: 999px;
  font-weight: 600;
}
.pastille.a {
  background: #1d4ed8;
  color: #fff;
}
.pastille.b {
  background: #e2e8f0;
  color: #334155;
}
.contre {
  color: var(--texte-discret);
}
.bloc {
  margin-bottom: 22px;
  transition: opacity 0.2s;
}
h2 {
  margin: 0 0 12px;
  font-size: 17px;
}
.grille {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(220px, 1fr));
  gap: 12px;
}
.indicateur {
  min-width: 0;
  padding: 14px 16px;
}
.libelle {
  margin: 0;
  color: var(--texte-discret);
  font-size: 13px;
}
.valeur {
  margin: 4px 0 6px;
  font-size: 22px;
  font-weight: 700;
  overflow-wrap: anywhere;
}
.reference {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 4px 8px;
  margin: 0;
  color: var(--texte-discret);
  font-size: 13px;
}
.ecart {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  padding: 2px 8px;
  border-radius: 999px;
  background: #f1f5f9;
  color: #475569;
  font-size: 12px;
  font-weight: 700;
  white-space: nowrap;
}
.ecart.bon {
  background: #dcfce7;
  color: #15803d;
}
.ecart.mauvais {
  background: #fee2e2;
  color: #b91c1c;
}
.graphique,
.produits {
  margin-bottom: 22px;
  padding: 18px 20px;
}
.graphique svg {
  display: block;
  width: 100%;
  height: 180px;
}
.axe {
  stroke: #cbd5e1;
  stroke-width: 1;
  vector-effect: non-scaling-stroke;
}
.ligne-a {
  fill: none;
  stroke: #1d4ed8;
  stroke-width: 2.5;
  stroke-linejoin: round;
  vector-effect: non-scaling-stroke;
}
.ligne-b {
  fill: none;
  stroke: #94a3b8;
  stroke-width: 2;
  stroke-dasharray: 5 4;
  vector-effect: non-scaling-stroke;
}
.legende {
  display: flex;
  flex-wrap: wrap;
  gap: 6px 18px;
  margin-top: 10px;
  font-size: 13px;
}
.trait {
  display: inline-block;
  width: 18px;
  height: 0;
  margin-right: 4px;
  vertical-align: middle;
  border-top: 3px solid #1d4ed8;
}
.trait.b {
  border-top: 2px dashed #94a3b8;
}
.discret {
  color: var(--texte-discret);
}
.defile {
  overflow-x: auto;
}
.tableau {
  width: 100%;
  border-collapse: collapse;
  font-size: 14px;
}
.tableau th,
.tableau td {
  padding: 10px 8px;
  border-bottom: 1px solid #eef2f7;
  text-align: left;
  white-space: nowrap;
}
.tableau th {
  color: var(--texte-discret);
  font-size: 12px;
  font-weight: 600;
}
.tableau .nombre {
  text-align: right;
}
.note {
  margin: 14px 0 0;
  color: var(--texte-discret);
  font-size: 13px;
}
.attenue {
  opacity: 0.55;
}
.sr-only {
  position: absolute;
  width: 1px;
  height: 1px;
  overflow: hidden;
  clip: rect(0 0 0 0);
}
@media (max-width: 640px) {
  .choix {
    flex: 1 1 100%;
  }
  .choix select {
    flex: 1;
    min-width: 0;
  }
  .grille {
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 10px;
  }
  .indicateur {
    padding: 12px;
  }
  .valeur {
    font-size: 17px;
  }
  .graphique,
  .produits {
    padding: 14px;
  }
  /* Tableau des produits : une fiche par produit, sans défilement horizontal. */
  .tableau thead {
    display: none;
  }
  .tableau tr {
    display: grid;
    grid-template-columns: 1fr auto;
    gap: 4px 10px;
    padding: 10px 0;
    border-bottom: 1px solid #eef2f7;
  }
  .tableau td {
    padding: 0;
    border: 0;
    white-space: normal;
  }
  .tableau td.nom {
    font-weight: 600;
  }
  .tableau td[data-libelle] {
    grid-column: 1 / -1;
    display: flex;
    justify-content: space-between;
    color: var(--texte-doux);
    font-size: 13px;
  }
  .tableau td[data-libelle]::before {
    content: attr(data-libelle);
    color: var(--texte-discret);
  }
  .tableau td:last-child {
    grid-row: 1;
    grid-column: 2;
  }
  .perso fieldset,
  .perso label {
    flex: 1 1 100%;
  }
  .perso input {
    flex: 1;
    min-width: 0;
  }
}
</style>
