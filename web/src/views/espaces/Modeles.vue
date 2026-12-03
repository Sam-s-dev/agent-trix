<script setup lang="ts">
import { Add01Icon, Archive02Icon, File02Icon, Tick02Icon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, reactive, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api } from "@/lib/api";
import { ilYa } from "@/lib/format";
import { essayer, json } from "@/lib/requete";
import { session } from "@/lib/session";

interface Modele {
  id: string;
  space_id: string;
  name: string;
  kind: "nouveau" | "reponse";
  subject: string;
  body: string;
  status: "brouillon" | "approuve";
  created_by: string;
  updated_at: string;
}
const VARIABLES = ["prenom", "nom_complet", "entreprise", "mon_prenom"];
const jeton = (v: string) => `{${"{"}${v}}${"}"}`;

const modeles = ref<Modele[]>([]);
const chargement = ref(true);
const modale = ref(false);
const enCours = ref(false);
const champCorps = ref<HTMLTextAreaElement | null>(null);
const form = reactive({ espace: "", nom: "", type: "nouveau" as Modele["kind"], objet: "", corps: "" });

const espacesEcriture = computed(() =>
  session.navigation.filter((e) => e.acces === "limite" || e.acces === "total"),
);
const nomEspace = computed(() => new Map(session.navigation.map((e) => [e.id, e.nom] as const)));

async function charger() {
  modeles.value = (await essayer(() => api<Modele[]>("/modeles"))) ?? [];
  chargement.value = false;
}
onMounted(charger);

function ouvrir() {
  Object.assign(form, { espace: espacesEcriture.value.find((e) => e.id === "prospection")?.id ?? espacesEcriture.value[0]?.id ?? "", nom: "", type: "nouveau", objet: "", corps: "" });
  modale.value = true;
}

function inserer(variable: string) {
  const champ = champCorps.value;
  const jeton = `{{${variable}}}`;
  if (!champ) return void (form.corps += jeton);
  const [d, f] = [champ.selectionStart, champ.selectionEnd];
  form.corps = form.corps.slice(0, d) + jeton + form.corps.slice(f);
  requestAnimationFrame(() => champ.setSelectionRange(d + jeton.length, d + jeton.length));
}

async function creer() {
  enCours.value = true;
  const ok = await essayer(() => api("/modeles", json(form)), "Modèle enregistré : il doit être approuvé par une autre personne.");
  enCours.value = false;
  if (ok) {
    modale.value = false;
    await charger();
  }
}

async function approuver(m: Modele) {
  if (await essayer(() => api(`/modeles/${m.id}/approuver`, json({})), "Modèle approuvé : TRIX peut l'utiliser.")) await charger();
}

async function archiver(m: Modele) {
  if (await essayer(() => api(`/modeles/${m.id}/archiver`, json({})), "Modèle archivé.")) {
    modeles.value = modeles.value.filter((x) => x.id !== m.id);
  }
}
</script>

<template>
  <div>
    <div class="barre-outils">
      <p class="intro">Un modèle approuvé permet à TRIX d'envoyer seul (après 5 minutes d'annulation possible). Le serveur remplit lui-même les variables depuis le CRM.</p>
      <span class="espace-flex"></span>
      <button v-if="espacesEcriture.length" type="button" class="btn btn-primaire" @click="ouvrir">
        <HugeiconsIcon :icon="Add01Icon" :size="18" /> Nouveau modèle
      </button>
    </div>

    <div v-if="chargement" class="grille">
      <div v-for="i in 3" :key="i" class="squelette" style="height: 190px; border-radius: 16px"></div>
    </div>
    <section v-else-if="!modeles.length" class="carte">
      <EtatVide :icone="File02Icon" titre="Aucun modèle pour l'instant" texte="Écrivez un premier message type (relance, remerciement…). Une autre personne l'approuvera." />
    </section>
    <TransitionGroup v-else tag="div" name="liste" class="grille">
      <article v-for="(m, i) in modeles" :key="m.id" v-reflet class="carte carte-vivante modele apparait" :style="{ '--i': Math.min(i, 12) }">
        <header>
          <span class="pastille-etat" :class="m.status === 'approuve' ? 'succes' : 'alerte'">{{ m.status === "approuve" ? "Approuvé" : "Brouillon" }}</span>
          <span class="espace">{{ nomEspace.get(m.space_id) ?? m.space_id }} · {{ m.kind === "reponse" ? "Réponse" : "Nouveau message" }}</span>
        </header>
        <h3>{{ m.name }}</h3>
        <p v-if="m.subject" class="objet">{{ m.subject }}</p>
        <p class="corps">{{ m.body }}</p>
        <footer>
          <span class="quand">Modifié {{ ilYa(m.updated_at) }}</span>
          <div class="boutons">
            <button v-if="m.status === 'brouillon' && m.created_by !== session.profil?.id" type="button" class="btn btn-primaire btn-petit" @click="approuver(m)">
              <HugeiconsIcon :icon="Tick02Icon" :size="16" /> Approuver
            </button>
            <button type="button" class="btn btn-fantome btn-icone" title="Archiver" aria-label="Archiver" @click="archiver(m)">
              <HugeiconsIcon :icon="Archive02Icon" :size="18" />
            </button>
          </div>
        </footer>
      </article>
    </TransitionGroup>

    <Modale :ouverte="modale" titre="Nouveau modèle de message" large @fermer="modale = false">
      <form id="form-modele" class="grille-formulaire" @submit.prevent="creer">
        <label class="champ">Espace
          <select v-model="form.espace" class="entree" required>
            <option v-for="e in espacesEcriture" :key="e.id" :value="e.id">{{ e.nom }}</option>
          </select>
        </label>
        <label class="champ">Type
          <select v-model="form.type" class="entree">
            <option value="nouveau">Nouveau message</option>
            <option value="reponse">Réponse dans une conversation</option>
          </select>
        </label>
        <label class="champ pleine">Nom du modèle *<input v-model="form.nom" class="entree" required maxlength="120" placeholder="Ex. : Remerciement après démo" /></label>
        <label v-if="form.type === 'nouveau'" class="champ pleine">Objet *<input v-model="form.objet" class="entree" required maxlength="200" /></label>
        <label class="champ pleine">Message *
          <textarea ref="champCorps" v-model="form.corps" class="entree corps-saisie" required maxlength="10000"></textarea>
        </label>
        <div class="pleine variables">
          <span>Insérer :</span>
          <button v-for="v in VARIABLES" :key="v" type="button" class="variable" @click="inserer(v)" v-text="jeton(v)"></button>
        </div>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="modale = false">Annuler</button>
        <button type="submit" form="form-modele" class="btn btn-primaire" :disabled="enCours || !form.nom || !form.corps">Enregistrer</button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.intro {
  max-width: 70ch;
  margin: 0;
  color: var(--texte-doux);
  font-size: 14px;
}
.grille {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(300px, 1fr));
  gap: 16px;
}
.modele {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 18px;
}
header {
  display: flex;
  justify-content: space-between;
  align-items: center;
  gap: 8px;
}
.espace {
  font-size: 12px;
  color: var(--texte-discret);
}
h3 {
  margin: 4px 0 0;
  font-size: 16px;
}
.objet {
  margin: 0;
  font-weight: 600;
  font-size: 14px;
}
.corps {
  margin: 0;
  flex: 1;
  color: var(--texte-doux);
  font-size: 14px;
  white-space: pre-wrap;
  display: -webkit-box;
  -webkit-line-clamp: 4;
  -webkit-box-orient: vertical;
  overflow: hidden;
}
footer {
  display: flex;
  justify-content: space-between;
  align-items: center;
  margin-top: 6px;
}
.quand {
  font-size: 12px;
  color: var(--texte-discret);
}
.boutons {
  display: flex;
  gap: 6px;
  align-items: center;
}
.corps-saisie {
  min-height: 160px;
}
.variables {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 8px;
  font-size: 13px;
  color: var(--texte-discret);
}
.variable {
  padding: 4px 10px;
  border: 1px solid var(--bordure-bleue);
  border-radius: 999px;
  background: var(--bleu-50);
  color: var(--primaire);
  font-family: ui-monospace, monospace;
  font-size: 12px;
  cursor: pointer;
  transition: transform var(--rapide) var(--rebond);
}
.variable:hover {
  transform: translateY(-1px);
}
</style>
