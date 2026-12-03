<script setup lang="ts">
import {
  Add01Icon,
  Archive02Icon,
  Search01Icon,
  UserGroupIcon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, reactive, ref, watch } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api } from "@/lib/api";
import {
  classeConsentement,
  CONSENTEMENTS,
  type Contact,
  CYCLES,
  type Entreprise,
  nettoyer,
} from "@/lib/crm";
import { initiales } from "@/lib/format";
import { essayer, json } from "@/lib/requete";

const props = defineProps<{ cycle?: "prospect"; peutEcrire: boolean }>();

const contacts = ref<Contact[]>([]);
const entreprises = ref<Entreprise[]>([]);
const chargement = ref(true);
const recherche = ref("");
const modale = ref(false);
const enCours = ref(false);
const edition = ref<Contact | null>(null);
const vide = () => ({
  full_name: "",
  email: "",
  phone: "",
  company_id: "",
  job_title: "",
  city: "",
  lifecycle_stage: props.cycle ?? "prospect",
  consent: "inconnu" as Contact["consent"],
  consent_source: "",
});
const form = reactive(vide());

const nomEntreprise = computed(
  () => new Map(entreprises.value.map((e) => [e.id, e.name] as const)),
);

async function charger() {
  chargement.value = true;
  const params = new URLSearchParams({ limite: "200" });
  if (props.cycle) params.set("cycle", props.cycle);
  if (recherche.value.trim()) params.set("q", recherche.value.trim());
  const [c, e] = await Promise.all([
    essayer(() => api<Contact[]>(`/crm/contacts?${params}`)),
    essayer(() => api<Entreprise[]>("/crm/entreprises?limite=200")),
  ]);
  contacts.value = c ?? [];
  entreprises.value = e ?? [];
  chargement.value = false;
}

let minuterie: number | undefined;
watch(recherche, () => {
  window.clearTimeout(minuterie);
  minuterie = window.setTimeout(charger, 300);
});
onMounted(charger);

function ouvrir(contact?: Contact) {
  edition.value = contact ?? null;
  Object.assign(form, vide(), contact ? { ...contact, company_id: contact.company_id ?? "" } : {});
  modale.value = true;
}

async function enregistrer() {
  enCours.value = true;
  const corps = nettoyer({ ...form, consent_source: form.consent === "oui" ? form.consent_source : "" });
  const resultat = edition.value
    ? await essayer(
        () => api<Contact>(`/crm/contacts/${edition.value!.id}`, json(corps, "PATCH")),
        "Contact mis à jour.",
      )
    : await essayer(() => api<Contact>("/crm/contacts", json(corps)), "Contact ajouté.");
  enCours.value = false;
  if (resultat) {
    modale.value = false;
    await charger();
  }
}

async function archiver(contact: Contact) {
  if (await essayer(() => api(`/crm/contacts/${contact.id}/archiver`, { method: "POST" }), "Contact archivé.")) {
    contacts.value = contacts.value.filter((c) => c.id !== contact.id);
  }
}
</script>

<template>
  <div>
    <div class="barre-outils">
      <label class="recherche espace-flex">
        <HugeiconsIcon :icon="Search01Icon" :size="18" />
        <input v-model="recherche" class="entree" type="search" placeholder="Rechercher un nom…" />
      </label>
      <button v-if="peutEcrire" type="button" class="btn btn-primaire" @click="ouvrir()">
        <HugeiconsIcon :icon="Add01Icon" :size="18" /> {{ cycle ? "Nouveau prospect" : "Nouveau contact" }}
      </button>
    </div>

    <section class="carte apparait">
      <div v-if="chargement" class="lignes-attente">
        <div v-for="i in 5" :key="i" class="squelette" :style="{ height: '44px', margin: '10px 16px' }"></div>
      </div>
      <EtatVide
        v-else-if="!contacts.length"
        :icone="UserGroupIcon"
        :titre="recherche ? 'Aucun résultat' : cycle ? 'Aucun prospect pour l\'instant' : 'Aucun contact pour l\'instant'"
        :texte="recherche ? 'Essayez un autre nom.' : 'Ajoutez votre premier contact : il apparaîtra ici, et TRIX pourra vous aider à le suivre.'"
      >
        <button v-if="peutEcrire && !recherche" type="button" class="btn btn-primaire" @click="ouvrir()">
          <HugeiconsIcon :icon="Add01Icon" :size="18" /> Ajouter
        </button>
      </EtatVide>
      <div v-else class="defilement">
        <table class="tableau-donnees">
          <thead>
            <tr>
              <th>Nom</th>
              <th>Entreprise</th>
              <th>Coordonnées</th>
              <th>Cycle</th>
              <th>Consentement</th>
              <th></th>
            </tr>
          </thead>
          <TransitionGroup tag="tbody" name="liste">
            <tr v-for="(c, i) in contacts" :key="c.id" class="cliquable apparait" :style="{ '--i': Math.min(i, 12) }" @click="peutEcrire && ouvrir(c)">
              <td>
                <div class="identite">
                  <span class="avatar-initiales">{{ initiales(c.full_name) }}</span>
                  <div>
                    <div class="cellule-principale">{{ c.full_name }}</div>
                    <div class="cellule-secondaire">{{ c.job_title || "—" }}</div>
                  </div>
                </div>
              </td>
              <td>{{ (c.company_id && nomEntreprise.get(c.company_id)) || "—" }}</td>
              <td>
                <div>{{ c.email || "—" }}</div>
                <div class="cellule-secondaire">{{ c.phone || "" }}</div>
              </td>
              <td><span class="pastille-etat">{{ CYCLES[c.lifecycle_stage] }}</span></td>
              <td>
                <span class="pastille-etat" :class="classeConsentement[c.consent]">{{ CONSENTEMENTS[c.consent] }}</span>
              </td>
              <td class="actions">
                <button
                  v-if="peutEcrire"
                  type="button"
                  class="btn btn-fantome btn-icone"
                  title="Archiver"
                  aria-label="Archiver"
                  @click.stop="archiver(c)"
                >
                  <HugeiconsIcon :icon="Archive02Icon" :size="18" />
                </button>
              </td>
            </tr>
          </TransitionGroup>
        </table>
      </div>
    </section>

    <Modale :ouverte="modale" :titre="edition ? 'Modifier le contact' : cycle ? 'Nouveau prospect' : 'Nouveau contact'" large @fermer="modale = false">
      <form id="form-contact" class="grille-formulaire" @submit.prevent="enregistrer">
        <label class="champ pleine">Nom complet *<input v-model="form.full_name" class="entree" required maxlength="200" /></label>
        <label class="champ">E-mail<input v-model="form.email" class="entree" type="email" maxlength="254" /></label>
        <label class="champ">Téléphone<input v-model="form.phone" class="entree" placeholder="+224…" maxlength="30" /></label>
        <label class="champ">Entreprise
          <select v-model="form.company_id" class="entree">
            <option value="">— Aucune —</option>
            <option v-for="e in entreprises" :key="e.id" :value="e.id">{{ e.name }}</option>
          </select>
        </label>
        <label class="champ">Poste<input v-model="form.job_title" class="entree" maxlength="100" /></label>
        <label class="champ">Ville<input v-model="form.city" class="entree" maxlength="100" /></label>
        <label class="champ">Cycle
          <select v-model="form.lifecycle_stage" class="entree">
            <option v-for="(libelle, cle) in CYCLES" :key="cle" :value="cle">{{ libelle }}</option>
          </select>
        </label>
        <label class="champ">Consentement à être contacté
          <select v-model="form.consent" class="entree">
            <option v-for="(libelle, cle) in CONSENTEMENTS" :key="cle" :value="cle">{{ libelle }}</option>
          </select>
        </label>
        <Transition name="fondu">
          <label v-if="form.consent === 'oui'" class="champ">Source du consentement *
            <input v-model="form.consent_source" class="entree" required placeholder="Ex. formulaire, salon…" maxlength="200" />
          </label>
        </Transition>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="modale = false">Annuler</button>
        <button type="submit" form="form-contact" class="btn btn-primaire" :disabled="enCours || !form.full_name">
          {{ edition ? "Enregistrer" : "Ajouter" }}
        </button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.defilement {
  overflow-x: auto;
}
.identite {
  display: flex;
  align-items: center;
  gap: 12px;
}
.cliquable {
  cursor: pointer;
}
.actions {
  text-align: right;
}
</style>
