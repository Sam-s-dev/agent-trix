<script setup lang="ts">
// Tableau de bord des ventes : tout est calculé par la base avec les droits du membre.
import {
  Award01Icon,
  ChartIncreaseIcon,
  Clock01Icon,
  Coins01Icon,
  Target02Icon,
  WaterfallUp01Icon,
} from "@hugeicons/core-free-icons";
import { computed, onMounted, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Anneau from "@/components/graphiques/Anneau.vue";
import Constats from "@/components/graphiques/Constats.vue";
import Entonnoir from "@/components/graphiques/Entonnoir.vue";
import GraphiqueAire from "@/components/graphiques/GraphiqueAire.vue";
import GraphiqueBarres from "@/components/graphiques/GraphiqueBarres.vue";
import Jauge from "@/components/graphiques/Jauge.vue";
import TuileKpi from "@/components/graphiques/TuileKpi.vue";
import { type Analyses, constats } from "@/lib/analyses";
import { api } from "@/lib/api";
import { gnf, gnfCompact } from "@/lib/format";
import { libelleMois, SERIES } from "@/lib/graphiques";
import { essayer } from "@/lib/requete";

const a = ref<Analyses | null>(null);
const chargement = ref(true);

onMounted(async () => {
  a.value = await essayer(() => api<Analyses>("/moi/analyses-ventes"));
  chargement.value = false;
});

const vide = computed(() => !!a.value && !a.value.entonnoir.some((e) => e.nombre > 0));
const gagneMois = computed(() =>
  (a.value?.gagne_par_mois ?? []).map((m) => ({ etiquette: libelleMois(m.mois), detail: libelleMois(m.mois, true), valeur: m.montant })),
);
const previsions = computed(() => a.value?.previsions ?? []);
const DEMANDE =
  "Analyse mes ventes avec l'outil crm_analyses : points forts, risques, et les 3 actions prioritaires pour cette semaine.";
</script>

<template>
  <div class="tableau">
    <div v-if="chargement" class="grille-kpi">
      <div v-for="i in 6" :key="i" class="squelette" style="height: 136px; border-radius: 16px"></div>
    </div>
    <section v-else-if="!a" class="carte">
      <EtatVide :icone="ChartIncreaseIcon" titre="Analyses indisponibles" texte="Votre rôle ne donne pas accès aux ventes, ou le serveur ne répond pas." />
    </section>
    <template v-else>
      <Constats class="apparait" :constats="constats(a)" :demande="DEMANDE" />

      <section class="grille-kpi">
        <TuileKpi class="apparait" style="--i: 1" titre="Pipeline ouvert" :valeur="a.kpis.pipeline_ouvert" :format="gnfCompact" :icone="WaterfallUp01Icon" :detail="`${a.kpis.nb_ouvertes} opportunité(s)`" />
        <TuileKpi class="apparait" style="--i: 2" titre="Prévision pondérée" :valeur="a.kpis.pondere" :format="gnfCompact" :icone="Target02Icon" detail="montant × probabilité" />
        <TuileKpi
          class="apparait"
          style="--i: 3"
          titre="Gagné ce mois"
          :valeur="a.kpis.gagne_mois"
          :precedent="a.kpis.gagne_mois_precedent"
          :format="gnfCompact"
          :icone="Award01Icon"
          detail="vs mois dernier"
          :serie="a.gagne_par_mois.map((m) => m.montant)"
        />
        <TuileKpi class="apparait" style="--i: 4" titre="Panier moyen" :valeur="a.kpis.panier_moyen" :format="gnfCompact" :icone="Coins01Icon" detail="affaires gagnées, 12 mois" />
        <TuileKpi class="apparait" style="--i: 5" titre="Cycle de vente" :valeur="a.kpis.cycle_moyen_jours" :format="(n) => `${n} j`" :icone="Clock01Icon" detail="de la création au gain" />
        <TuileKpi
          class="apparait"
          style="--i: 6"
          titre="Nouvelles opportunités"
          :valeur="a.kpis.nouvelles_30j"
          :precedent="a.kpis.nouvelles_30j_precedent"
          :format="(n) => `${n}`"
          :icone="ChartIncreaseIcon"
          detail="30 jours"
          :serie="a.creees_par_semaine.map((s) => s.nombre)"
        />
      </section>

      <section v-if="vide" class="carte">
        <EtatVide
          :icone="ChartIncreaseIcon"
          titre="Les graphiques apparaîtront avec vos premières opportunités"
          texte="Créez des entreprises et des opportunités dans « Opportunités » : chaque chiffre ici est calculé à partir d'elles."
        />
      </section>
      <template v-else>
        <div class="ligne deux-un">
          <section class="carte bloc apparait" style="--i: 7">
            <header><h3>Chiffre gagné · 12 derniers mois</h3><p>{{ gnf(a.gagne_par_mois.reduce((s, m) => s + m.montant, 0)) }} au total</p></header>
            <GraphiqueAire :points="gagneMois" :format="gnfCompact" libelle="Chiffre gagné par mois sur 12 mois" />
          </section>
          <section class="carte bloc apparait" style="--i: 8">
            <header><h3>Taux de conversion</h3><p>affaires conclues, 90 jours</p></header>
            <Jauge :valeur="a.kpis.taux_conversion" libelle="des affaires conclues sont gagnées" />
            <div class="mini-stats">
              <div><strong>{{ a.kpis.nb_gagnees_mois }}</strong><span>gagnée(s) ce mois</span></div>
              <div><strong>{{ a.kpis.nb_ouvertes }}</strong><span>en cours</span></div>
            </div>
          </section>
        </div>

        <div class="ligne un-un">
          <section class="carte bloc apparait" style="--i: 9">
            <header><h3>Entonnoir du pipeline</h3><p>montant par étape et taux de passage</p></header>
            <Entonnoir :etapes="a.entonnoir" :format="gnfCompact" />
          </section>
          <section class="carte bloc apparait" style="--i: 10">
            <header><h3>Prévisions · 6 prochains mois</h3><p>selon la date de clôture prévue</p></header>
            <GraphiqueBarres
              :etiquettes="previsions.map((p) => ({ court: libelleMois(p.mois), long: libelleMois(p.mois, true) }))"
              :series="[
                { nom: 'Montant', couleur: '#bfdbfe', valeurs: previsions.map((p) => p.montant) },
                { nom: 'Pondéré', couleur: SERIES[0]!, valeurs: previsions.map((p) => p.pondere) },
              ]"
              :format="gnfCompact"
              libelle="Prévisions de clôture sur 6 mois"
            />
            <p v-if="a.sans_date.nombre" class="note">+ {{ a.sans_date.nombre }} opportunité(s) sans date ({{ gnfCompact(a.sans_date.montant) }})</p>
          </section>
        </div>

        <div class="ligne un-un">
          <section class="carte bloc apparait" style="--i: 11">
            <header><h3>Pipeline par produit</h3><p>montant des opportunités ouvertes</p></header>
            <Anneau v-if="a.par_produit.length" :parts="a.par_produit.map((p) => ({ nom: p.nom, valeur: p.montant }))" :format="gnfCompact" titre-centre="pipeline ouvert" />
            <p v-else class="note">Aucune opportunité ouverte.</p>
          </section>
          <section class="carte bloc apparait" style="--i: 12">
            <header><h3>À relancer</h3><p>sans suivi depuis plus de {{ a.kpis.relance_jours }} jours</p></header>
            <p v-if="!a.a_relancer.length" class="note succes-texte">Tout est à jour : aucune opportunité oubliée.</p>
            <ul v-else class="liste">
              <li v-for="o in a.a_relancer" :key="o.id">
                <div><strong>{{ o.titre }}</strong><span>{{ o.entreprise ?? "—" }}</span></div>
                <span class="montant">{{ gnfCompact(o.montant) }}</span>
                <span class="jours">{{ o.jours }} j</span>
              </li>
            </ul>
          </section>
        </div>

        <div class="ligne" :class="a.equipe ? 'un-un' : 'un'">
          <section class="carte bloc apparait" style="--i: 13">
            <header><h3>Plus grosses opportunités</h3><p>ouvertes, par montant</p></header>
            <table class="tableau-donnees">
              <thead><tr><th>Opportunité</th><th>Étape</th><th>Probabilité</th><th style="text-align: right">Montant</th></tr></thead>
              <tbody>
                <tr v-for="o in a.top" :key="o.id">
                  <td><div class="cellule-principale">{{ o.titre }}</div><div class="cellule-secondaire">{{ o.entreprise ?? "—" }}</div></td>
                  <td><span class="pastille-etat">{{ o.etape }}</span></td>
                  <td>
                    <div class="proba"><span :style="{ width: `${o.probabilite}%` }"></span></div>
                    <small>{{ o.probabilite }} %</small>
                  </td>
                  <td class="montant-cellule">{{ gnfCompact(o.montant) }}</td>
                </tr>
              </tbody>
            </table>
          </section>
          <section v-if="a.equipe" class="carte bloc apparait" style="--i: 14">
            <header><h3>Équipe commerciale</h3><p>gagné ce trimestre et pipeline ouvert</p></header>
            <GraphiqueBarres
              :etiquettes="a.equipe.map((m) => ({ court: m.nom.split(' ')[0]!, long: m.nom }))"
              :series="[
                { nom: 'Gagné (trimestre)', couleur: SERIES[0]!, valeurs: a.equipe.map((m) => m.gagne_trimestre) },
                { nom: 'Pipeline ouvert', couleur: SERIES[1]!, valeurs: a.equipe.map((m) => m.ouvert) },
              ]"
              :format="gnfCompact"
              libelle="Résultats par membre de l'équipe"
            />
          </section>
        </div>
      </template>
    </template>
  </div>
</template>

<style scoped>
.tableau {
  display: flex;
  flex-direction: column;
  gap: 18px;
  max-width: 1320px;
}
.grille-kpi {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(168px, 1fr));
  gap: 14px;
}
.ligne {
  display: grid;
  gap: 18px;
}
.deux-un {
  grid-template-columns: minmax(0, 2fr) minmax(260px, 1fr);
}
.un-un {
  grid-template-columns: repeat(2, minmax(0, 1fr));
}
.un {
  grid-template-columns: 1fr;
}
.bloc {
  padding: 20px;
  min-width: 0;
}
.bloc header {
  margin-bottom: 14px;
}
h3 {
  margin: 0;
  font-size: 15px;
}
.bloc header p {
  margin: 2px 0 0;
  font-size: 12px;
  color: var(--texte-discret);
}
.mini-stats {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 10px;
  margin-top: 14px;
}
.mini-stats div {
  display: flex;
  flex-direction: column;
  align-items: center;
  padding: 10px;
  border-radius: 12px;
  background: var(--surface-bleue);
}
.mini-stats strong {
  font-size: 20px;
}
.mini-stats span {
  font-size: 12px;
  color: var(--texte-discret);
}
.note {
  margin: 10px 0 0;
  font-size: 13px;
  color: var(--texte-discret);
}
.succes-texte {
  color: var(--succes);
  font-weight: 600;
}
.liste {
  margin: 0;
  padding: 0;
  list-style: none;
}
.liste li {
  display: grid;
  grid-template-columns: minmax(0, 1fr) auto 46px;
  align-items: center;
  gap: 12px;
  padding: 10px 0;
  border-bottom: 1px solid var(--bordure);
}
.liste li:last-child {
  border-bottom: 0;
}
.liste li div {
  display: flex;
  flex-direction: column;
  min-width: 0;
}
.liste li div span {
  font-size: 12px;
  color: var(--texte-discret);
}
.montant {
  font-weight: 700;
  font-variant-numeric: tabular-nums;
}
.jours {
  padding: 2px 8px;
  border-radius: 999px;
  background: var(--alerte-fond);
  color: var(--alerte);
  font-size: 12px;
  font-weight: 700;
  text-align: center;
}
.proba {
  width: 80px;
  height: 6px;
  border-radius: 999px;
  background: var(--bleu-50);
  overflow: hidden;
}
.proba span {
  display: block;
  height: 100%;
  border-radius: 999px;
  background: var(--degrade);
}
.montant-cellule {
  text-align: right;
  font-weight: 700;
  font-variant-numeric: tabular-nums;
}
@media (max-width: 1100px) {
  .deux-un,
  .un-un {
    grid-template-columns: 1fr;
  }
}
</style>
