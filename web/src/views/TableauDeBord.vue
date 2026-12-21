<script setup lang="ts">
// Vue générale : ce qui m'attend, les ventes (si mon rôle y a accès) et l'activité de TRIX.
// Chaque chiffre vient de la base, calculé avec les droits du membre.
import {
  Award01Icon,
  CheckmarkBadge01Icon,
  HourglassIcon,
  Invoice01Icon,
  Link01Icon,
  MoneyReceive01Icon,
  Notification03Icon,
  PauseIcon,
  Target02Icon,
  Wallet01Icon,
  WaterfallUp01Icon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref } from "vue";

import CompteurAnime from "@/components/CompteurAnime.vue";
import Constats from "@/components/graphiques/Constats.vue";
import Entonnoir from "@/components/graphiques/Entonnoir.vue";
import GraphiqueAire from "@/components/graphiques/GraphiqueAire.vue";
import GraphiqueBarres from "@/components/graphiques/GraphiqueBarres.vue";
import TuileKpi from "@/components/graphiques/TuileKpi.vue";
import { type Analyses, constats } from "@/lib/analyses";
import { api } from "@/lib/api";
import { gnfCompact } from "@/lib/format";
import { ETATS, libelleJour, libelleMois } from "@/lib/graphiques";
import { session } from "@/lib/session";

const t = computed(() => session.tableau);
const prenom = computed(() => session.profil?.full_name.split(" ")[0] || "");
const aujourdHui = new Intl.DateTimeFormat("fr-FR", { weekday: "long", day: "numeric", month: "long" }).format(new Date());
const accesVentes = computed(() => session.navigation.some((e) => e.id === "ventes_crm" && e.acces !== "aucun"));

const accesFacturation = computed(() => session.navigation.some((e) => e.id === "facturation" && e.acces !== "aucun"));

interface Tresorerie {
  facture_mois: number;
  facture_mois_precedent: number;
  encaisse_mois: number;
  encaisse_mois_precedent: number;
  reste_a_encaisser: number;
  nb_impayees: number;
  en_retard_30j: number;
  a_approuver: number;
  encaisse_par_mois: { mois: string; montant: number }[];
}

const analyses = ref<Analyses | null>(null);
const tresorerie = ref<Tresorerie | null>(null);
const activite = ref<{ jour: string; executees: number; en_attente: number; refusees: number }[]>([]);

onMounted(async () => {
  const [a, tr, act] = await Promise.all([
    accesVentes.value ? api<Analyses>("/moi/analyses-ventes").catch(() => null) : Promise.resolve(null),
    accesFacturation.value ? api<Tresorerie | null>("/moi/synthese-facturation").catch(() => null) : Promise.resolve(null),
    api<typeof activite.value>("/moi/activite-trix").catch(() => []),
  ]);
  analyses.value = a;
  tresorerie.value = tr;
  activite.value = act;
});

const encaisseMois = computed(() =>
  (tresorerie.value?.encaisse_par_mois ?? []).map((m) => ({ etiquette: libelleMois(m.mois), detail: libelleMois(m.mois, true), valeur: m.montant })),
);
const versFacturation = (sous: string) => ({ name: "sous-espace", params: { espace: "facturation", sous } });

const tuiles = computed(() => [
  {
    titre: "Décisions à prendre",
    valeur: t.value?.approbations_a_decider ?? 0,
    detail: "demandes de TRIX attendent votre accord",
    icone: CheckmarkBadge01Icon,
    vers: { name: "sous-espace", params: { espace: "approbations", sous: "app_en_attente" } },
  },
  {
    titre: "Notifications",
    valeur: t.value?.notifications_non_lues ?? 0,
    detail: "non lues",
    icone: Notification03Icon,
    vers: { name: "sous-espace", params: { espace: "notifications_journal", sous: "noj_notifications" } },
  },
  {
    titre: "Connexions",
    valeur: t.value?.connexions_a_reparer ?? 0,
    detail: "outils à reconnecter",
    icone: Link01Icon,
    vers: null,
  },
]);

const totalActivite = computed(() => activite.value.reduce((s, j) => s + j.executees + j.en_attente + j.refusees, 0));
const gagneMois = computed(() =>
  (analyses.value?.gagne_par_mois ?? []).map((m) => ({ etiquette: libelleMois(m.mois), detail: libelleMois(m.mois, true), valeur: m.montant })),
);
const ventesVides = computed(() => !!analyses.value && !analyses.value.entonnoir.some((e) => e.nombre > 0));
const DEMANDE = "Fais-moi le point de la journée : mes priorités, les décisions en attente et l'état de mes ventes (outil crm_analyses).";
</script>

<template>
  <div v-if="t" class="tableau">
    <section class="carte heros apparait">
      <div class="aurore"></div>
      <div>
        <p class="date">{{ aujourdHui }}</p>
        <h2>Bonjour {{ prenom }}</h2>
        <p class="sous-heros">Voici l'essentiel de votre activité, calculé en direct.</p>
      </div>
      <p v-if="t.trix_en_pause" class="bandeau-pause" role="status">
        <HugeiconsIcon :icon="PauseIcon" :size="18" /> TRIX est en pause : rien n'est envoyé ni modifié.
      </p>
    </section>

    <Constats v-if="analyses" class="apparait" style="--i: 1" :constats="constats(analyses)" :demande="DEMANDE" />

    <section class="tuiles">
      <component
        :is="tuile.vers ? 'RouterLink' : 'div'"
        v-for="(tuile, i) in tuiles"
        :key="tuile.titre"
        v-reflet
        :style="{ '--i': i + 2 }"
        :to="tuile.vers ?? undefined"
        class="tuile carte carte-vivante apparait"
        :class="{ alerte: tuile.valeur > 0 && tuile.titre === 'Connexions' }"
      >
        <span class="tuile-icone"><HugeiconsIcon :icon="tuile.icone" :size="20" /></span>
        <p class="tuile-titre">{{ tuile.titre }}</p>
        <p class="tuile-valeur"><CompteurAnime :valeur="tuile.valeur" /></p>
        <p class="tuile-detail">{{ tuile.detail }}</p>
      </component>
    </section>

    <template v-if="analyses">
      <section class="grille-kpi">
        <TuileKpi class="apparait" style="--i: 5" titre="Pipeline ouvert" :valeur="analyses.kpis.pipeline_ouvert" :format="gnfCompact" :icone="WaterfallUp01Icon" :detail="`${analyses.kpis.nb_ouvertes} opportunité(s)`" />
        <TuileKpi class="apparait" style="--i: 6" titre="Prévision pondérée" :valeur="analyses.kpis.pondere" :format="gnfCompact" :icone="Target02Icon" detail="montant × probabilité" />
        <TuileKpi
          class="apparait"
          style="--i: 7"
          titre="Gagné ce mois"
          :valeur="analyses.kpis.gagne_mois"
          :precedent="analyses.kpis.gagne_mois_precedent"
          :format="gnfCompact"
          :icone="Award01Icon"
          detail="vs mois dernier"
          :serie="analyses.gagne_par_mois.map((m) => m.montant)"
        />
      </section>

      <div v-if="!ventesVides" class="ligne deux-un">
        <section class="carte bloc apparait" style="--i: 8">
          <header>
            <h3>Chiffre gagné · 12 mois</h3>
            <RouterLink :to="{ name: 'sous-espace', params: { espace: 'ventes_crm', sous: 'crm_tableau_de_bord' } }" class="lien">Tableau de bord des ventes →</RouterLink>
          </header>
          <GraphiqueAire :points="gagneMois" :format="gnfCompact" :hauteur="220" libelle="Chiffre gagné par mois" />
        </section>
        <section class="carte bloc apparait" style="--i: 9">
          <header><h3>Pipeline par étape</h3></header>
          <Entonnoir :etapes="analyses.entonnoir" :format="gnfCompact" />
        </section>
      </div>
    </template>

    <template v-if="tresorerie">
      <section class="grille-kpi">
        <TuileKpi
          class="apparait"
          style="--i: 10"
          titre="Facturé ce mois"
          :valeur="tresorerie.facture_mois"
          :precedent="tresorerie.facture_mois_precedent"
          :format="gnfCompact"
          :icone="Invoice01Icon"
          detail="factures définitives émises, vs mois dernier"
        />
        <TuileKpi
          class="apparait"
          style="--i: 11"
          titre="Encaissé ce mois"
          :valeur="tresorerie.encaisse_mois"
          :precedent="tresorerie.encaisse_mois_precedent"
          :format="gnfCompact"
          :icone="MoneyReceive01Icon"
          detail="paiements reçus, vs mois dernier"
          :serie="tresorerie.encaisse_par_mois.map((m) => m.montant)"
        />
        <TuileKpi
          class="apparait"
          style="--i: 12"
          titre="Reste à encaisser"
          :valeur="tresorerie.reste_a_encaisser"
          :format="gnfCompact"
          :icone="Wallet01Icon"
          :detail="`${tresorerie.nb_impayees} facture(s) non soldée(s)`"
        />
      </section>
      <section class="carte bloc apparait" style="--i: 13">
        <header>
          <h3>Encaissements · 6 mois</h3>
          <RouterLink :to="versFacturation('fac_paiements')" class="lien">Paiements reçus →</RouterLink>
        </header>
        <ul class="points-tresorerie">
          <li v-if="tresorerie.en_retard_30j > 0" class="alerte">
            <HugeiconsIcon :icon="HourglassIcon" :size="16" />
            {{ gnfCompact(tresorerie.en_retard_30j) }} attendus depuis plus de 30 jours ·
            <RouterLink :to="versFacturation('fac_impayes')">voir les impayés</RouterLink>
          </li>
          <li v-if="tresorerie.a_approuver > 0">
            <HugeiconsIcon :icon="CheckmarkBadge01Icon" :size="16" />
            {{ tresorerie.a_approuver }} facture(s) attendent une approbation ·
            <RouterLink :to="versFacturation('fac_factures')">ouvrir</RouterLink>
          </li>
        </ul>
        <p v-if="!encaisseMois.some((m) => m.valeur > 0)" class="vide">Aucun paiement enregistré sur les 6 derniers mois.</p>
        <GraphiqueAire v-else :points="encaisseMois" :format="gnfCompact" :hauteur="200" libelle="Montant encaissé par mois" />
      </section>
    </template>

    <section class="carte bloc apparait" style="--i: 14">
      <header>
        <h3>Activité de TRIX · 30 jours</h3>
        <p>{{ totalActivite }} action(s) visibles pour vous</p>
      </header>
      <p v-if="!totalActivite" class="vide">TRIX n'a encore rien fait. Écrivez-lui avec le bouton bleu, en bas à droite.</p>
      <GraphiqueBarres
        v-else
        empile
        :hauteur="200"
        :etiquettes="activite.map((j) => ({ court: libelleJour(j.jour), long: libelleJour(j.jour) }))"
        :series="[
          { nom: 'Exécutées', couleur: ETATS.succes, valeurs: activite.map((j) => j.executees) },
          { nom: 'En attente', couleur: ETATS.alerte, valeurs: activite.map((j) => j.en_attente) },
          { nom: 'Refusées ou en échec', couleur: ETATS.danger, valeurs: activite.map((j) => j.refusees) },
        ]"
        :format="(n) => `${n}`"
        libelle="Actions de TRIX par jour et par statut"
      />
    </section>
  </div>
</template>

<style scoped>
.points-tresorerie {
  display: flex;
  flex-direction: column;
  gap: 6px;
  margin: 0 0 12px;
  padding: 0;
  list-style: none;
}
.points-tresorerie:empty {
  display: none;
}
.points-tresorerie li {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  padding: 8px 12px;
  border-radius: 10px;
  background: var(--bleu-50);
  color: var(--texte-doux);
  font-size: 14px;
}
.points-tresorerie li.alerte {
  background: #fff7ed;
  color: #9a3412;
}
.tableau {
  display: flex;
  flex-direction: column;
  gap: 18px;
  max-width: 1320px;
}
.heros {
  position: relative;
  display: flex;
  flex-wrap: wrap;
  align-items: flex-end;
  justify-content: space-between;
  gap: 12px;
  padding: 26px 28px;
  overflow: hidden;
  background: linear-gradient(135deg, #fff 0%, var(--bleu-50) 100%);
  border-color: var(--bordure-bleue);
}
.heros > *:not(.aurore) {
  position: relative;
}
.date {
  margin: 0;
  color: var(--texte-discret);
}
.date::first-letter {
  text-transform: uppercase;
}
h2 {
  margin: 2px 0 0;
  font-size: 28px;
  letter-spacing: -0.02em;
}
.sous-heros {
  margin: 4px 0 0;
  color: var(--texte-doux);
  font-size: 14px;
}
.bandeau-pause {
  display: flex;
  align-items: center;
  gap: 8px;
  margin: 0;
  padding: 10px 14px;
  border-radius: var(--rayon);
  background: var(--alerte-fond);
  color: var(--alerte);
  font-weight: 600;
}
.tuiles {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 14px;
}
.tuile {
  display: block;
  padding: 20px;
  color: inherit;
  text-decoration: none;
}
.tuile.alerte {
  border-color: rgb(217 119 6 / 0.45);
}
.tuile-icone {
  display: grid;
  place-items: center;
  width: 38px;
  height: 38px;
  margin-bottom: 14px;
  border-radius: 10px;
  background: var(--degrade-doux);
  border: 1px solid var(--bordure-bleue);
  color: var(--primaire);
}
.tuile-titre {
  margin: 0;
  font-size: 13px;
  font-weight: 600;
  color: var(--texte-doux);
}
.tuile-valeur {
  margin: 4px 0 2px;
  font-size: 32px;
  font-weight: 800;
  letter-spacing: -0.02em;
  font-variant-numeric: tabular-nums;
}
.tuile-detail {
  margin: 0;
  font-size: 13px;
  color: var(--texte-discret);
}
.grille-kpi {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 14px;
}
.ligne {
  display: grid;
  gap: 18px;
}
.deux-un {
  grid-template-columns: minmax(0, 1.6fr) minmax(0, 1fr);
}
.bloc {
  padding: 20px;
  min-width: 0;
}
.bloc header {
  display: flex;
  flex-wrap: wrap;
  justify-content: space-between;
  align-items: baseline;
  gap: 8px;
  margin-bottom: 14px;
}
h3 {
  margin: 0;
  font-size: 15px;
}
.bloc header p {
  margin: 0;
  font-size: 12px;
  color: var(--texte-discret);
}
.lien {
  font-size: 13px;
  font-weight: 600;
  color: var(--primaire);
  text-decoration: none;
}
.lien:hover {
  text-decoration: underline;
}
.vide {
  margin: 0;
  color: var(--texte-discret);
  font-size: 14px;
}
@media (max-width: 1100px) {
  .deux-un {
    grid-template-columns: 1fr;
  }
}
@media (max-width: 760px) {
  .tuiles,
  .grille-kpi {
    grid-template-columns: 1fr;
  }
}
</style>
