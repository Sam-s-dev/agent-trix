<script setup lang="ts">
// « Ce que TRIX sait de moi » : visible, corrigeable, oubliable par le membre seul.
import { Add01Icon, AiBrain01Icon, Delete02Icon, PencilEdit02Icon, Robot01Icon, Tick02Icon, UserIcon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { onMounted, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import { api } from "@/lib/api";
import { ilYa } from "@/lib/format";
import { essayer, json } from "@/lib/requete";

interface Souvenir {
  id: string;
  contenu: string;
  origine: "membre" | "trix";
  created_at: string;
}

const souvenirs = ref<Souvenir[]>([]);
const chargement = ref(true);
const nouveau = ref("");
const edition = ref<string | null>(null);
const texteEdition = ref("");

onMounted(async () => {
  souvenirs.value = (await essayer(() => api<Souvenir[]>("/trix/memoire"))) ?? [];
  chargement.value = false;
});

async function ajouter() {
  const s = await essayer(() => api<Souvenir>("/trix/memoire", json({ contenu: nouveau.value })), "TRIX s'en souviendra.");
  if (s) {
    souvenirs.value.unshift(s);
    nouveau.value = "";
  }
}

function editer(s: Souvenir) {
  edition.value = s.id;
  texteEdition.value = s.contenu;
}

async function enregistrer(s: Souvenir) {
  const r = await essayer(() => api<Souvenir>(`/trix/memoire/${s.id}`, json({ contenu: texteEdition.value }, "PATCH")), "Souvenir corrigé.");
  if (r) s.contenu = r.contenu;
  edition.value = null;
}

async function oublier(s: Souvenir) {
  if (await essayer(() => api(`/trix/memoire/${s.id}/oublier`, json({})), "TRIX a oublié ce souvenir.")) {
    souvenirs.value = souvenirs.value.filter((x) => x.id !== s.id);
  }
}
</script>

<template>
  <div class="cadre">
    <section class="carte entete apparait">
      <div class="aurore"></div>
      <span class="cerveau"><HugeiconsIcon :icon="AiBrain01Icon" :size="26" /></span>
      <div>
        <h3>Mémoire de TRIX</h3>
        <p>Ce que TRIX retient de vous d'une conversation à l'autre. Vous seul le voyez ; vous pouvez tout corriger ou faire oublier.</p>
      </div>
    </section>

    <form class="ajout apparait" style="--i: 1" @submit.prevent="ajouter">
      <input v-model="nouveau" class="entree" maxlength="300" placeholder="Ex. : Je préfère les rendez-vous le matin." />
      <button type="submit" class="btn btn-primaire" :disabled="nouveau.trim().length < 3">
        <HugeiconsIcon :icon="Add01Icon" :size="18" /> Retenir
      </button>
    </form>

    <div v-if="chargement" class="liste">
      <div v-for="i in 3" :key="i" class="squelette" style="height: 62px"></div>
    </div>
    <section v-else-if="!souvenirs.length" class="carte">
      <EtatVide :icone="AiBrain01Icon" titre="La mémoire est vide" texte="Dites à TRIX « retiens que… » dans une conversation, ou ajoutez un souvenir ci-dessus." />
    </section>
    <TransitionGroup v-else tag="ul" name="liste" class="liste">
      <li v-for="(s, i) in souvenirs" :key="s.id" class="souvenir carte apparait" :style="{ '--i': Math.min(i, 12) }">
        <span class="origine" :class="s.origine" :title="s.origine === 'trix' ? 'Retenu par TRIX' : 'Ajouté par vous'">
          <HugeiconsIcon :icon="s.origine === 'trix' ? Robot01Icon : UserIcon" :size="16" />
        </span>
        <div class="texte">
          <input v-if="edition === s.id" v-model="texteEdition" class="entree" maxlength="300" @keydown.enter.prevent="enregistrer(s)" />
          <p v-else>{{ s.contenu }}</p>
          <span class="quand">{{ s.origine === "trix" ? "Retenu par TRIX" : "Ajouté par vous" }} · {{ ilYa(s.created_at) }}</span>
        </div>
        <button v-if="edition === s.id" type="button" class="btn btn-fantome btn-icone" aria-label="Enregistrer" @click="enregistrer(s)">
          <HugeiconsIcon :icon="Tick02Icon" :size="18" />
        </button>
        <button v-else type="button" class="btn btn-fantome btn-icone" aria-label="Corriger" @click="editer(s)">
          <HugeiconsIcon :icon="PencilEdit02Icon" :size="18" />
        </button>
        <button type="button" class="btn btn-fantome btn-icone oubli" aria-label="Oublier" title="Oublier" @click="oublier(s)">
          <HugeiconsIcon :icon="Delete02Icon" :size="18" />
        </button>
      </li>
    </TransitionGroup>
  </div>
</template>

<style scoped>
.cadre {
  max-width: 820px;
}
.entete {
  position: relative;
  display: flex;
  gap: 16px;
  align-items: center;
  padding: 22px;
  margin-bottom: 16px;
  overflow: hidden;
}
.entete > *:not(.aurore) {
  position: relative;
}
.cerveau {
  display: grid;
  place-items: center;
  width: 52px;
  height: 52px;
  border-radius: 16px;
  background: var(--degrade);
  color: #fff;
  flex-shrink: 0;
}
h3 {
  margin: 0;
}
.entete p {
  margin: 4px 0 0;
  color: var(--texte-doux);
  font-size: 14px;
}
.ajout {
  display: flex;
  gap: 10px;
  margin-bottom: 16px;
}
.liste {
  display: flex;
  flex-direction: column;
  gap: 10px;
  margin: 0;
  padding: 0;
  list-style: none;
}
.souvenir {
  display: flex;
  align-items: center;
  gap: 12px;
  padding: 12px 14px;
}
.origine {
  display: grid;
  place-items: center;
  width: 32px;
  height: 32px;
  border-radius: 10px;
  flex-shrink: 0;
  background: var(--surface);
  color: var(--texte-doux);
}
.origine.trix {
  background: var(--bleu-50);
  color: var(--primaire);
}
.texte {
  flex: 1;
  min-width: 0;
}
.texte p {
  margin: 0;
  font-weight: 500;
}
.quand {
  font-size: 12px;
  color: var(--texte-discret);
}
.oubli:hover {
  color: var(--danger);
  background: var(--danger-fond);
}
</style>
