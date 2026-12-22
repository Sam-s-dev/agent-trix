<script setup lang="ts">
import { PauseIcon, PlayIcon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { onMounted, reactive, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import { api } from "@/lib/api";
import { essayer, json } from "@/lib/requete";
import { actualiserChiffres } from "@/lib/session";

interface Reglages {
  paused: boolean;
  delai_moyen_secondes: number;
  plafond_moyen_membre_heure: number;
  plafond_moyen_global_heure: number;
  max_destinataires_moyen: number;
  rappel_approbation_heures: number;
  escalade_approbation_heures: number;
  expiration_approbation_heures: number;
  ia_messages_membre_heure: number;
  resume_quotidien_heure: number;
  relance_jours: number;
  surveillance_mails: boolean;
  remise_max_pct: number;
}

const CHAMPS: { cle: keyof Reglages; libelle: string; aide: string; min: number; max: number }[] = [
  { cle: "delai_moyen_secondes", libelle: "Délai d'annulation d'un envoi « moyen »", aide: "en secondes", min: 60, max: 86400 },
  { cle: "plafond_moyen_membre_heure", libelle: "Envois « moyens » par membre et par heure", aide: "au-delà : approbation", min: 0, max: 1000 },
  { cle: "plafond_moyen_global_heure", libelle: "Envois « moyens » pour toute l'équipe, par heure", aide: "au-delà : approbation", min: 0, max: 10000 },
  { cle: "max_destinataires_moyen", libelle: "Destinataires maximum d'un envoi « moyen »", aide: "au-delà : approbation", min: 1, max: 100 },
  { cle: "rappel_approbation_heures", libelle: "Rappel d'une approbation en attente", aide: "après … heures", min: 1, max: 23 },
  { cle: "escalade_approbation_heures", libelle: "Escalade à l'administrateur", aide: "après … heures", min: 1, max: 23 },
  { cle: "expiration_approbation_heures", libelle: "Expiration d'une demande", aide: "après … heures (24 max)", min: 1, max: 24 },
  { cle: "ia_messages_membre_heure", libelle: "Messages à TRIX par membre et par heure", aide: "protège l'offre gratuite du modèle", min: 0, max: 1000 },
  { cle: "resume_quotidien_heure", libelle: "Heure du résumé du matin", aide: "heure de Conakry", min: 0, max: 23 },
  { cle: "relance_jours", libelle: "Opportunité sans suivi signalée après", aide: "jours", min: 1, max: 90 },
  { cle: "remise_max_pct", libelle: "Remise maximum sur un devis", aide: "en %, toujours relue par l'approbateur", min: 0, max: 50 },
];

const reglages = ref<Reglages | null>(null);
const form = reactive<Partial<Reglages>>({});
const chargement = ref(true);
const enCours = ref(false);

onMounted(async () => {
  reglages.value = await essayer(() => api<Reglages>("/admin/trix/reglages"));
  if (reglages.value) Object.assign(form, reglages.value);
  chargement.value = false;
});

async function basculerPause() {
  const r = await essayer(
    () => api<Reglages>("/admin/trix/pause", json({ pause: !reglages.value!.paused })),
    reglages.value!.paused ? "TRIX reprend le travail." : "TRIX est en pause : rien n'est envoyé ni modifié.",
  );
  if (r) {
    reglages.value = r;
    actualiserChiffres();
  }
}

async function enregistrer() {
  enCours.value = true;
  const modifs = Object.fromEntries(
    Object.entries(form).filter(([k, v]) => k !== "paused" && v !== reglages.value![k as keyof Reglages]),
  );
  if (Object.keys(modifs).length) {
    const r = await essayer(() => api<Reglages>("/admin/trix/reglages", json(modifs, "PATCH")), "Réglages enregistrés.");
    if (r) {
      reglages.value = r;
      Object.assign(form, r);
    }
  }
  enCours.value = false;
}
</script>

<template>
  <div class="cadre">
    <div v-if="chargement" class="squelette" style="height: 120px; border-radius: 16px"></div>
    <section v-else-if="!reglages" class="carte">
      <EtatVide :icone="PauseIcon" titre="Accès réservé" texte="Les réglages de TRIX sont gérés par l'administration." />
    </section>
    <template v-else>
      <section class="carte pause apparait" :class="{ active: reglages.paused }">
        <div class="aurore"></div>
        <span class="indicateur" :class="{ pulse: !reglages.paused }">
          <HugeiconsIcon :icon="reglages.paused ? PauseIcon : PlayIcon" :size="24" />
        </span>
        <div class="texte">
          <h3>{{ reglages.paused ? "TRIX est en pause" : "TRIX est actif" }}</h3>
          <p>{{ reglages.paused ? "Aucun envoi, aucune modification, aucune surveillance." : "Le bouton pause arrête immédiatement toute action de TRIX." }}</p>
        </div>
        <button type="button" class="btn" :class="reglages.paused ? 'btn-primaire' : 'btn-danger'" @click="basculerPause">
          <HugeiconsIcon :icon="reglages.paused ? PlayIcon : PauseIcon" :size="18" />
          {{ reglages.paused ? "Reprendre" : "Mettre en pause" }}
        </button>
      </section>

      <form class="carte formulaire apparait" style="--i: 1" @submit.prevent="enregistrer">
        <label v-for="c in CHAMPS" :key="c.cle" class="champ">
          {{ c.libelle }}
          <input v-model.number="form[c.cle] as number" class="entree" type="number" :min="c.min" :max="c.max" />
          <span class="aide">{{ c.aide }}</span>
        </label>
        <label class="interrupteur">
          <input v-model="form.surveillance_mails" type="checkbox" />
          <span class="glissiere"></span>
          Signaler les mails importants des contacts du CRM
        </label>
        <div class="bas">
          <button type="submit" class="btn btn-primaire" :disabled="enCours">Enregistrer</button>
        </div>
      </form>
    </template>
  </div>
</template>

<style scoped>
.cadre {
  max-width: 880px;
  display: flex;
  flex-direction: column;
  gap: 16px;
}
.pause {
  position: relative;
  display: flex;
  align-items: center;
  gap: 16px;
  padding: 22px;
  overflow: hidden;
}
.pause > *:not(.aurore) {
  position: relative;
}
.indicateur {
  display: grid;
  place-items: center;
  width: 52px;
  height: 52px;
  border-radius: 50%;
  background: var(--succes-fond);
  color: var(--succes);
}
.pause.active .indicateur {
  background: var(--alerte-fond);
  color: var(--alerte);
}
.texte {
  flex: 1;
}
h3 {
  margin: 0;
}
.texte p {
  margin: 2px 0 0;
  color: var(--texte-doux);
  font-size: 14px;
}
.formulaire {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 18px;
  padding: 22px;
}
.aide {
  font-weight: 400;
  font-size: 12px;
  color: var(--texte-discret);
}
.interrupteur {
  grid-column: 1 / -1;
  display: flex;
  align-items: center;
  gap: 12px;
  font-weight: 500;
  cursor: pointer;
}
.interrupteur input {
  position: absolute;
  opacity: 0;
}
.glissiere {
  position: relative;
  width: 44px;
  height: 24px;
  border-radius: 999px;
  background: #cbd5e1;
  transition: background var(--moyen);
}
.glissiere::after {
  content: "";
  position: absolute;
  top: 3px;
  left: 3px;
  width: 18px;
  height: 18px;
  border-radius: 50%;
  background: #fff;
  box-shadow: 0 1px 3px rgb(0 0 0 / 0.2);
  transition: transform var(--moyen) var(--rebond);
}
.interrupteur input:checked + .glissiere {
  background: var(--primaire);
}
.interrupteur input:checked + .glissiere::after {
  transform: translateX(20px);
}
.interrupteur input:focus-visible + .glissiere {
  box-shadow: var(--focus);
}
.bas {
  grid-column: 1 / -1;
  display: flex;
  justify-content: flex-end;
}
@media (max-width: 720px) {
  .formulaire {
    grid-template-columns: 1fr;
  }
}
</style>
