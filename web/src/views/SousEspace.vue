<script setup lang="ts">
// Page d'un sous-espace : l'écran correspondant s'il existe, sinon une page « bientôt » honnête.
// Un sous-espace absent du menu du rôle n'est jamais affiché ; les droits d'écriture viennent de
// la base (niveau d'accès du sous-espace) et sont revérifiés par le serveur à chaque action.
import { Clock01Icon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { type Component, computed, defineAsyncComponent } from "vue";
import { useRoute } from "vue-router";

import { iconeEspace } from "@/lib/icones";
import { session } from "@/lib/session";

const route = useRoute();
const espace = computed(() => session.navigation.find((e) => e.id === route.params.espace));
const sous = computed(() => espace.value?.sous_espaces.find((s) => s.id === route.params.sous));

const charge = (chemin: () => Promise<{ default: Component }>) => defineAsyncComponent(chemin);
const Contacts = charge(() => import("./espaces/Contacts.vue"));
const Approbations = charge(() => import("./espaces/Approbations.vue"));
const ActiviteTrix = charge(() => import("./espaces/ActiviteTrix.vue"));

const Archives = charge(() => import("./espaces/Archives.vue"));
const Factures = charge(() => import("./espaces/Factures.vue"));

// Identifiant du sous-espace → écran et ses paramètres.
const ECRANS: Record<string, { ecran: Component; props?: Record<string, unknown> }> = {
  // Tableau de bord : la vue générale est l'écran d'accueil (même écran, mêmes droits).
  tdb_vue_generale: { ecran: charge(() => import("./TableauDeBord.vue")) },
  tdb_objectifs: { ecran: charge(() => import("./espaces/Objectifs.vue")) },
  tdb_alertes: { ecran: charge(() => import("./espaces/Alertes.vue")) },
  tdb_comparaison: { ecran: charge(() => import("./espaces/Comparaison.vue")) },
  tdb_projection: { ecran: charge(() => import("./espaces/Projection.vue")) },
  pro_prospects: { ecran: Contacts, props: { cycle: "prospect" } },
  pro_import: { ecran: charge(() => import("./espaces/ImportQualification.vue")) },
  pro_score: { ecran: charge(() => import("./espaces/ScoreProspects.vue")) },
  crm_tableau_de_bord: { ecran: charge(() => import("./espaces/TableauVentes.vue")) },
  crm_contacts: { ecran: Contacts },
  crm_entreprises: { ecran: charge(() => import("./espaces/Entreprises.vue")) },
  crm_opportunites: { ecran: charge(() => import("./espaces/Opportunites.vue")) },
  crm_devis: { ecran: charge(() => import("./espaces/Devis.vue")) },
  crm_activites: { ecran: charge(() => import("./espaces/Activites.vue")) },
  crm_previsions: { ecran: charge(() => import("./espaces/Previsions.vue")) },
  crm_catalogue: { ecran: charge(() => import("./espaces/Catalogue.vue")) },
  app_en_attente: { ecran: Approbations, props: { mode: "attente" } },
  app_mes_decisions: { ecran: Approbations, props: { mode: "decisions" } },
  app_historique: { ecran: Approbations, props: { mode: "historique" } },
  app_expirees: { ecran: Approbations, props: { mode: "expirees" } },
  noj_notifications: { ecran: charge(() => import("./espaces/Notifications.vue")) },
  noj_journal_audit: { ecran: charge(() => import("./espaces/Journal.vue")) },
  noj_activite_trix: { ecran: ActiviteTrix },
  tdb_activite_trix: { ecran: ActiviteTrix },
  noj_preferences: { ecran: charge(() => import("./espaces/Memoire.vue")) },
  doc_bibliotheque: { ecran: charge(() => import("./espaces/Bibliotheque.vue")) },
  doc_generes: { ecran: charge(() => import("./espaces/DocumentsGeneres.vue")) },
  doc_resumes: { ecran: charge(() => import("./espaces/Resumes.vue")) },
  doc_modeles: { ecran: charge(() => import("./espaces/Modeles.vue")) },
  adm_membres: { ecran: charge(() => import("./espaces/Membres.vue")) },
  adm_connexions: { ecran: charge(() => import("./espaces/Connexions.vue")) },
  adm_reglages_trix: { ecran: charge(() => import("./espaces/ReglagesTrix.vue")) },
  adm_skills_trix: { ecran: charge(() => import("./espaces/SkillsTrix.vue")) },
  // Facturation : proformas et définitives sur le modèle TRILLIONX, paiements, impayés.
  fac_factures: { ecran: Factures, props: { mode: "factures" } },
  fac_paiements: { ecran: Factures, props: { mode: "paiements" } },
  fac_impayes: { ecran: Factures, props: { mode: "impayes" } },
  // Archives : un seul moteur, une archive par espace qui en a besoin.
  tdb_archives: { ecran: Archives, props: { espace: "tableau_de_bord", types: ["rapport", "autre"] } },
  crm_archives: { ecran: Archives, props: { espace: "ventes_crm", types: ["devis", "proforma", "proposition", "contrat", "autre"] } },
  cli_archives: { ecran: Archives, props: { espace: "clients_support", types: ["document_client", "contrat", "compte_rendu", "autre"] } },
  reu_archives: { ecran: Archives, props: { espace: "reunions_agenda", types: ["compte_rendu", "rapport", "autre"] } },
  fac_archives: { ecran: Archives, props: { espace: "facturation", types: ["facture", "proforma", "avoir", "recu", "autre"] } },
  doc_archives: { ecran: Archives, props: { espace: "documents" } },
};

const ecran = computed(() => (sous.value ? ECRANS[sous.value.id] : undefined));
const droits = computed(() => ({
  peutEcrire: sous.value?.acces === "limite" || sous.value?.acces === "total",
  peutGerer: sous.value?.acces === "total",
}));

const ACCES: Record<string, string> = {
  lecture: "Consultation",
  limite: "Accès limité",
  total: "Accès complet",
};
</script>

<template>
  <component :is="ecran.ecran" v-if="ecran" :key="sous!.id" v-bind="{ ...droits, ...ecran.props }" />
  <section v-else-if="espace && sous" class="carte bientot-carte apparait">
    <div class="aurore"></div>
    <span class="icone"><HugeiconsIcon :icon="iconeEspace(espace.icone)" :size="26" /></span>
    <p class="espace">{{ espace.nom }}</p>
    <h2>{{ sous.nom }}</h2>
    <p class="acces">{{ ACCES[sous.acces] }}</p>
    <p class="bientot">
      <HugeiconsIcon :icon="Clock01Icon" :size="16" /> Cet écran arrive dans une prochaine étape.
    </p>
  </section>
  <section v-else class="carte bientot-carte">
    <h2>Espace introuvable</h2>
    <p class="bientot">Cet espace n'existe pas ou n'est pas accessible avec votre rôle.</p>
  </section>
</template>

<style scoped>
.bientot-carte {
  position: relative;
  max-width: 640px;
  padding: 36px;
  overflow: hidden;
}
.bientot-carte > *:not(.aurore) {
  position: relative;
}
.icone {
  display: grid;
  place-items: center;
  width: 52px;
  height: 52px;
  margin-bottom: 16px;
  border-radius: 14px;
  background: var(--degrade);
  color: #fff;
}
.espace {
  margin: 0;
  font-size: 13px;
  color: var(--texte-discret);
}
h2 {
  margin: 2px 0 8px;
  font-size: 24px;
}
.acces {
  display: inline-block;
  margin: 0 0 20px;
  padding: 3px 10px;
  border-radius: 999px;
  background: var(--blanc);
  border: 1px solid var(--bordure);
  font-size: 12px;
  font-weight: 600;
  color: var(--texte-doux);
}
.bientot {
  display: flex;
  align-items: center;
  gap: 8px;
  margin: 0;
  color: var(--texte-discret);
}
</style>
