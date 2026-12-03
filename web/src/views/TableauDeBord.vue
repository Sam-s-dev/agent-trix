<script setup lang="ts">
import {
  CheckmarkBadge01Icon,
  Link01Icon,
  Notification03Icon,
  PauseIcon,
  Robot01Icon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed } from "vue";

import CompteurAnime from "@/components/CompteurAnime.vue";
import { session } from "@/lib/session";

const STATUTS: Record<string, string> = {
  prete: "Prêtes",
  programmee: "Programmées (annulables)",
  en_attente: "En attente d'approbation",
  approuvee: "Approuvées",
  en_cours: "En cours",
  a_reessayer: "À réessayer",
  executee: "Exécutées",
  echec: "En échec",
  refusee: "Refusées",
  annulee: "Annulées",
  expiree: "Expirées",
  bloquee: "Bloquées",
};

const t = computed(() => session.tableau);
const prenom = computed(() => session.profil?.full_name.split(" ")[0] || "");
const aujourdHui = new Intl.DateTimeFormat("fr-FR", {
  weekday: "long",
  day: "numeric",
  month: "long",
}).format(new Date());

const gnf = new Intl.NumberFormat("fr-FR", { maximumFractionDigits: 0 });
const gnfCompact = new Intl.NumberFormat("fr-FR", {
  notation: "compact",
  maximumFractionDigits: 1,
});

const tuiles = computed(() => [
  {
    titre: "Décisions à prendre",
    valeur: t.value?.approbations_a_decider ?? 0,
    detail: "demandes de TRIX attendent votre approbation",
    icone: CheckmarkBadge01Icon,
    vers: { name: "sous-espace", params: { espace: "approbations", sous: "app_en_attente" } },
  },
  {
    titre: "Notifications",
    valeur: t.value?.notifications_non_lues ?? 0,
    detail: "non lues",
    icone: Notification03Icon,
    vers: {
      name: "sous-espace",
      params: { espace: "notifications_journal", sous: "noj_notifications" },
    },
  },
  {
    titre: "Connexions",
    valeur: t.value?.connexions_a_reparer ?? 0,
    detail: "outils à reconnecter",
    icone: Link01Icon,
    vers: null,
  },
]);

const mesActions = computed(() =>
  Object.entries(t.value?.mes_actions_7_jours ?? {})
    .map(([statut, nombre]) => ({ statut, libelle: STATUTS[statut] ?? statut, nombre }))
    .sort((a, b) => b.nombre - a.nombre),
);

const pipeline = computed(() => t.value?.pipeline ?? null);
const maxPipeline = computed(() =>
  Math.max(1, ...(pipeline.value ?? []).map((e) => e.montant_gnf)),
);
const totalPondere = computed(() =>
  (pipeline.value ?? []).reduce((s, e) => s + e.montant_pondere_gnf, 0),
);
</script>

<template>
  <div v-if="t" class="tableau">
    <section class="accueil carte heros apparait">
      <div class="aurore"></div>
      <div>
        <p class="date">{{ aujourdHui }}</p>
        <h2>Bonjour {{ prenom }}</h2>
      </div>
      <p v-if="t.trix_en_pause" class="bandeau-pause" role="status">
        <HugeiconsIcon :icon="PauseIcon" :size="18" /> TRIX est en pause : rien n'est envoyé ni
        modifié.
      </p>
    </section>

    <section class="tuiles">
      <component
        :is="tuile.vers ? 'RouterLink' : 'div'"
        v-for="(tuile, i) in tuiles"
        :key="tuile.titre"
        v-reflet
        :style="{ '--i': i + 1 }"
        :to="tuile.vers ?? undefined"
        class="tuile carte-vivante apparait"
        :class="{ alerte: tuile.valeur > 0 && tuile.titre === 'Connexions' }"
      >
        <span class="tuile-icone"><HugeiconsIcon :icon="tuile.icone" :size="20" /></span>
        <p class="tuile-titre">{{ tuile.titre }}</p>
        <p class="tuile-valeur"><CompteurAnime :valeur="tuile.valeur" /></p>
        <p class="tuile-detail">{{ tuile.detail }}</p>
      </component>
    </section>

    <div class="grille">
      <section class="carte apparait" style="--i: 4">
        <header>
          <h3>Pipeline commercial</h3>
          <p v-if="pipeline" class="sous-titre">
            Montant pondéré : <strong>{{ gnf.format(totalPondere) }} GNF</strong>
          </p>
        </header>
        <p v-if="!pipeline" class="vide">Le pipeline n'est pas accessible avec votre rôle.</p>
        <p v-else-if="!pipeline.length" class="vide">Aucune opportunité en cours pour l'instant.</p>
        <ul v-else class="barres" aria-label="Montant des opportunités par étape">
          <li
            v-for="(etape, i) in pipeline"
            :key="etape.etape"
            :title="`${etape.nom} : ${etape.nombre} opportunité(s) · ${gnf.format(etape.montant_gnf)} GNF · pondéré ${gnf.format(etape.montant_pondere_gnf)} GNF`"
          >
            <span class="etape">{{ etape.nom }}</span>
            <span class="piste">
              <span
                class="barre"
                :style="{ width: `${Math.max(1.5, (etape.montant_gnf / maxPipeline) * 100)}%`, animationDelay: `${300 + i * 90}ms` }"
              ></span>
            </span>
            <span class="montant">{{ gnfCompact.format(etape.montant_gnf) }} GNF</span>
            <span class="nombre">{{ etape.nombre }}</span>
          </li>
        </ul>
      </section>

      <section class="carte apparait" style="--i: 5">
        <header>
          <h3>Mes demandes à TRIX</h3>
          <p class="sous-titre">7 derniers jours</p>
        </header>
        <div v-if="!mesActions.length" class="vide trix">
          <HugeiconsIcon :icon="Robot01Icon" :size="28" />
          <p>Aucune demande cette semaine. Parlez à TRIX avec le bouton bleu, en bas à droite.</p>
        </div>
        <ul v-else class="statuts">
          <li v-for="a in mesActions" :key="a.statut">
            <span>{{ a.libelle }}</span>
            <strong>{{ a.nombre }}</strong>
          </li>
        </ul>
      </section>
    </div>
  </div>
</template>

<style scoped>
.tableau {
  display: flex;
  flex-direction: column;
  gap: 24px;
  max-width: 1200px;
}

.accueil {
  display: flex;
  flex-wrap: wrap;
  align-items: flex-end;
  justify-content: space-between;
  gap: 12px;
}

.heros {
  position: relative;
  padding: 26px 28px;
  overflow: hidden;
  background: linear-gradient(135deg, #fff 0%, var(--bleu-50) 100%);
  border-color: var(--bordure-bleue);
}

.heros > *:not(.aurore) {
  position: relative;
}

.barre {
  transform-origin: left center;
  animation: remplir 0.9s var(--sortie) both;
}

@keyframes remplir {
  from {
    transform: scaleX(0);
  }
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
  font-size: 26px;
  letter-spacing: -0.02em;
}

.bandeau-pause {
  display: flex;
  align-items: center;
  gap: 8px;
  margin: 0;
  padding: 10px 14px;
  border-radius: var(--rayon);
  background: rgb(217 119 6 / 0.1);
  color: var(--alerte);
  font-weight: 600;
}

.tuiles {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 16px;
}

.tuile {
  display: block;
  padding: 20px;
  border: 1px solid var(--bordure);
  border-radius: 16px;
  background: var(--blanc);
  color: inherit;
  text-decoration: none;
  transition:
    border-color 0.15s,
    box-shadow 0.15s;
}

a.tuile:hover {
  border-color: rgb(29 78 216 / 0.35);
  box-shadow: var(--ombre);
}

.tuile.alerte {
  border-color: rgb(217 119 6 / 0.4);
}

.tuile-icone {
  display: grid;
  place-items: center;
  width: 38px;
  height: 38px;
  margin-bottom: 14px;
  border-radius: 10px;
  background: rgb(29 78 216 / 0.08);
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
  font-weight: 700;
  letter-spacing: -0.02em;
  font-variant-numeric: tabular-nums;
}

.tuile-detail {
  margin: 0;
  font-size: 13px;
  color: var(--texte-discret);
}

.grille {
  display: grid;
  grid-template-columns: minmax(0, 1.4fr) minmax(0, 1fr);
  gap: 16px;
}

.carte {
  padding: 22px;
  border: 1px solid var(--bordure);
  border-radius: 16px;
  background: var(--blanc);
}

.carte header {
  margin-bottom: 18px;
}

h3 {
  margin: 0;
  font-size: 16px;
}

.sous-titre {
  margin: 2px 0 0;
  font-size: 13px;
  color: var(--texte-discret);
}

.vide {
  margin: 0;
  color: var(--texte-discret);
  font-size: 14px;
}

.vide.trix {
  display: flex;
  align-items: center;
  gap: 12px;
  color: var(--texte-discret);
}

.vide.trix p {
  margin: 0;
}

.barres {
  margin: 0;
  padding: 0;
  list-style: none;
}

.barres li {
  display: grid;
  grid-template-columns: 110px minmax(0, 1fr) 90px 28px;
  align-items: center;
  gap: 12px;
  padding: 7px 0;
  font-size: 13px;
}

.etape {
  color: var(--texte-doux);
}

.piste {
  height: 10px;
  border-radius: 4px;
  background: var(--surface);
}

.barre {
  display: block;
  height: 100%;
  border-radius: 4px;
  background: var(--primaire);
}

.barres li:hover .barre {
  background: var(--primaire-survol);
}

.montant {
  text-align: right;
  font-weight: 600;
  font-variant-numeric: tabular-nums;
}

.nombre {
  text-align: right;
  color: var(--texte-discret);
  font-variant-numeric: tabular-nums;
}

.statuts {
  margin: 0;
  padding: 0;
  list-style: none;
}

.statuts li {
  display: flex;
  justify-content: space-between;
  padding: 10px 0;
  border-bottom: 1px solid var(--bordure);
  font-size: 14px;
}

.statuts li:last-child {
  border-bottom: 0;
}

@media (max-width: 1100px) {
  .grille {
    grid-template-columns: 1fr;
  }
}

@media (max-width: 720px) {
  .tuiles {
    grid-template-columns: 1fr;
  }
  .barres li {
    grid-template-columns: 90px minmax(0, 1fr) 80px;
  }
  .nombre {
    display: none;
  }
}
</style>
