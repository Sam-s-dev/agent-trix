<script setup lang="ts">
import {
  Cancel01Icon,
  CheckmarkBadge01Icon,
  Clock01Icon,
  Mail01Icon,
  Tick02Icon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { type ActionTrix, apercu, NIVEAUX, nomOutil, STATUTS } from "@/lib/actions";
import { api } from "@/lib/api";
import { dateEtHeure, ilYa } from "@/lib/format";
import { essayer, json } from "@/lib/requete";
import { actualiserChiffres, session } from "@/lib/session";

const props = defineProps<{ mode: "attente" | "decisions" | "historique" | "expirees" }>();

const actions = ref<ActionTrix[]>([]);
const chargement = ref(true);
const refus = ref<ActionTrix | null>(null);
const commentaire = ref("");
const enCours = ref<string | null>(null);

const titreVide = computed(
  () =>
    ({
      attente: "Aucune décision en attente",
      decisions: "Vous n'avez encore rien décidé",
      historique: "Aucune action pour l'instant",
      expirees: "Aucune demande expirée",
    })[props.mode],
);

async function charger() {
  chargement.value = true;
  let liste: ActionTrix[] | null;
  if (props.mode === "attente") liste = await essayer(() => api<ActionTrix[]>("/approbations?limite=200"));
  else if (props.mode === "expirees") liste = await essayer(() => api<ActionTrix[]>("/trix/actions?statut=expiree&limite=200"));
  else liste = await essayer(() => api<ActionTrix[]>("/trix/actions?limite=200"));
  if (liste && props.mode === "decisions") liste = liste.filter((a) => a.decided_by === session.profil?.id);
  actions.value = liste ?? [];
  chargement.value = false;
}
onMounted(charger);

const moi = computed(() => session.profil?.id);

async function approuver(a: ActionTrix) {
  enCours.value = a.id;
  const ok = await essayer(() => api(`/approbations/${a.id}/approuver`, json({})), "Approuvé : TRIX exécute l'action.");
  enCours.value = null;
  if (ok) {
    actions.value = actions.value.filter((x) => x.id !== a.id);
    actualiserChiffres();
  }
}

async function confirmerRefus() {
  const a = refus.value!;
  enCours.value = a.id;
  const ok = await essayer(
    () => api(`/approbations/${a.id}/refuser`, json({ commentaire: commentaire.value || null })),
    "Refusé : rien ne sera envoyé.",
  );
  enCours.value = null;
  refus.value = null;
  commentaire.value = "";
  if (ok) {
    actions.value = actions.value.filter((x) => x.id !== a.id);
    actualiserChiffres();
  }
}
</script>

<template>
  <div>
    <div v-if="chargement" class="pile">
      <div v-for="i in 3" :key="i" class="squelette" style="height: 150px; border-radius: 16px"></div>
    </div>
    <section v-else-if="!actions.length" class="carte">
      <EtatVide
        :icone="mode === 'expirees' ? Clock01Icon : CheckmarkBadge01Icon"
        :titre="titreVide"
        :texte="mode === 'attente' ? 'Quand TRIX préparera un envoi important, il apparaîtra ici pour votre accord.' : undefined"
      />
    </section>
    <TransitionGroup v-else tag="div" name="liste" class="pile">
      <article v-for="(a, i) in actions" :key="a.id" v-reflet class="carte carte-vivante demande apparait" :style="{ '--i': Math.min(i, 10) }">
        <header>
          <span class="icone-outil"><HugeiconsIcon :icon="Mail01Icon" :size="20" /></span>
          <div class="entete">
            <p class="outil">{{ nomOutil(a.tool) }}</p>
            <h3>{{ a.summary }}</h3>
          </div>
          <span class="pastille-etat" :class="STATUTS[a.status]?.classe">{{ STATUTS[a.status]?.libelle ?? a.status }}</span>
        </header>

        <div v-if="a.recipients.length" class="destinataires">
          <span>À :</span>
          <span v-for="d in a.recipients" :key="d" class="destinataire">{{ d }}</span>
        </div>

        <div v-if="apercu(a.payload).objet || apercu(a.payload).corps" class="apercu">
          <p v-if="apercu(a.payload).objet" class="objet">{{ apercu(a.payload).objet }}</p>
          <p v-if="apercu(a.payload).corps" class="corps">{{ apercu(a.payload).corps }}</p>
        </div>

        <ul v-if="a.level_reasons.length" class="raisons">
          <li v-for="r in a.level_reasons" :key="r">{{ r }}</li>
        </ul>

        <footer>
          <span class="meta">
            Niveau {{ NIVEAUX[a.level] }} · demandé {{ ilYa(a.created_at) }}
            <template v-if="a.expires_at && a.status === 'en_attente'"> · expire le {{ dateEtHeure(a.expires_at) }}</template>
            <template v-if="a.decision_comment"> · « {{ a.decision_comment }} »</template>
          </span>
          <div v-if="mode === 'attente'" class="boutons">
            <span v-if="a.requested_by === moi" class="propre">Votre demande : une autre personne doit décider.</span>
            <template v-else>
              <button type="button" class="btn btn-danger btn-petit" :disabled="enCours === a.id" @click="refus = a">
                <HugeiconsIcon :icon="Cancel01Icon" :size="16" /> Refuser
              </button>
              <button type="button" class="btn btn-primaire btn-petit" :disabled="enCours === a.id" @click="approuver(a)">
                <HugeiconsIcon :icon="Tick02Icon" :size="16" /> Approuver
              </button>
            </template>
          </div>
        </footer>
      </article>
    </TransitionGroup>

    <Modale :ouverte="!!refus" titre="Refuser cette demande" @fermer="refus = null">
      <p class="aide">Rien ne sera envoyé. Un commentaire aide TRIX et votre collègue à comprendre.</p>
      <label class="champ">Commentaire (facultatif)
        <textarea v-model="commentaire" class="entree" maxlength="1000"></textarea>
      </label>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="refus = null">Annuler</button>
        <button type="button" class="btn btn-danger" @click="confirmerRefus">Refuser</button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.pile {
  display: flex;
  flex-direction: column;
  gap: 14px;
  max-width: 900px;
}
.demande {
  padding: 18px 20px;
}
header {
  display: flex;
  align-items: flex-start;
  gap: 12px;
}
.icone-outil {
  display: grid;
  place-items: center;
  width: 40px;
  height: 40px;
  border-radius: 12px;
  background: var(--degrade-doux);
  border: 1px solid var(--bordure-bleue);
  color: var(--primaire);
  flex-shrink: 0;
}
.entete {
  flex: 1;
  min-width: 0;
}
.outil {
  margin: 0;
  font-size: 12px;
  font-weight: 600;
  color: var(--primaire);
}
h3 {
  margin: 2px 0 0;
  font-size: 16px;
}
.destinataires {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px;
  margin-top: 14px;
  font-size: 13px;
  color: var(--texte-discret);
}
.destinataire {
  padding: 2px 10px;
  border-radius: 999px;
  background: var(--surface);
  border: 1px solid var(--bordure);
  color: var(--texte);
}
.apercu {
  margin-top: 12px;
  padding: 12px 14px;
  border-radius: 12px;
  background: var(--surface);
  border-left: 3px solid var(--bleu-400);
}
.objet {
  margin: 0 0 4px;
  font-weight: 600;
}
.corps {
  margin: 0;
  white-space: pre-wrap;
  font-size: 14px;
  color: var(--texte-doux);
  max-height: 160px;
  overflow: auto;
}
.raisons {
  margin: 12px 0 0;
  padding-left: 18px;
  font-size: 13px;
  color: var(--alerte);
}
footer {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  margin-top: 16px;
}
.meta {
  font-size: 12px;
  color: var(--texte-discret);
}
.boutons {
  display: flex;
  gap: 8px;
  align-items: center;
}
.propre {
  font-size: 12px;
  color: var(--texte-discret);
}
.aide {
  margin: 0 0 14px;
  color: var(--texte-doux);
}
</style>
