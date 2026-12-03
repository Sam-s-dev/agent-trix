<script setup lang="ts">
import { Link01Icon, RefreshIcon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref } from "vue";

import { api } from "@/lib/api";
import { ilYa } from "@/lib/format";
import { logoOutil } from "@/lib/logos";
import { essayer, json } from "@/lib/requete";

interface Outil {
  id: string;
  nom: string;
}
interface Connexion {
  toolkit: string;
  kind: string;
  account_email: string | null;
  status: string;
  last_error: string | null;
  last_activity_at: string | null;
}
const ETATS: Record<string, { libelle: string; classe: string }> = {
  non_connecte: { libelle: "Non connecté", classe: "neutre" },
  connexion_en_cours: { libelle: "Connexion en cours", classe: "alerte" },
  actif: { libelle: "Actif", classe: "succes" },
  a_reconnecter: { libelle: "À reconnecter", classe: "danger" },
  erreur: { libelle: "Erreur", classe: "danger" },
  en_pause: { libelle: "En pause", classe: "alerte" },
};

defineProps<{ peutGerer: boolean }>();

const outils = ref<Outil[]>([]);
const connexions = ref<Connexion[]>([]);
const chargement = ref(true);
const enCours = ref<string | null>(null);

const parOutil = computed(
  () => new Map(connexions.value.filter((c) => c.kind === "entreprise").map((c) => [c.toolkit, c] as const)),
);

async function charger() {
  const [o, c] = await Promise.all([
    essayer(() => api<Outil[]>("/public/outils")),
    essayer(() => api<Connexion[]>("/integrations")),
  ]);
  outils.value = o ?? [];
  connexions.value = c ?? [];
  chargement.value = false;
}
onMounted(charger);

async function connecter(o: Outil) {
  enCours.value = o.id;
  const r = await essayer(() => api<{ lien: string; message: string }>(`/admin/integrations/${o.id}/connecter`, json({})));
  enCours.value = null;
  if (r) {
    window.open(r.lien, "_blank", "noopener,noreferrer");
    await charger();
  }
}

async function actualiser(o: Outil) {
  enCours.value = o.id;
  await essayer(() => api(`/admin/integrations/${o.id}/actualiser`, json({})), `État de ${o.nom} actualisé.`);
  enCours.value = null;
  await charger();
}
</script>

<template>
  <div>
    <p class="intro apparait">
      Connexions de l'entreprise. TRIX n'utilise que les actions autorisées de chaque outil ; les
      envois importants attendent toujours une approbation.
    </p>
    <div class="grille">
      <template v-if="chargement">
        <div v-for="i in 5" :key="i" class="squelette" style="height: 168px; border-radius: 16px"></div>
      </template>
      <article v-for="(o, i) in outils" v-else :key="o.id" v-reflet class="carte carte-vivante outil apparait" :style="{ '--i': i }">
        <header>
          <span class="logo"><img v-if="logoOutil(o.id)" :src="logoOutil(o.id)" alt="" /></span>
          <div>
            <h3>{{ o.nom }}</h3>
            <span class="pastille-etat" :class="ETATS[parOutil.get(o.id)?.status ?? 'non_connecte']?.classe">
              {{ ETATS[parOutil.get(o.id)?.status ?? "non_connecte"]?.libelle }}
            </span>
          </div>
        </header>
        <p class="detail">
          <template v-if="parOutil.get(o.id)?.account_email">{{ parOutil.get(o.id)?.account_email }}</template>
          <template v-else-if="parOutil.get(o.id)?.last_activity_at">Dernière activité {{ ilYa(parOutil.get(o.id)!.last_activity_at!) }}</template>
          <template v-else>Pas encore utilisé par TRIX.</template>
        </p>
        <p v-if="parOutil.get(o.id)?.last_error" class="erreur">{{ parOutil.get(o.id)?.last_error }}</p>
        <footer v-if="peutGerer">
          <button type="button" class="btn btn-secondaire btn-petit" :disabled="enCours === o.id" @click="connecter(o)">
            <HugeiconsIcon :icon="Link01Icon" :size="16" /> {{ parOutil.get(o.id)?.status === "actif" ? "Reconnecter" : "Connecter" }}
          </button>
          <button v-if="parOutil.get(o.id)" type="button" class="btn btn-fantome btn-petit" :disabled="enCours === o.id" @click="actualiser(o)">
            <HugeiconsIcon :icon="RefreshIcon" :size="16" /> Actualiser
          </button>
        </footer>
      </article>
    </div>
  </div>
</template>

<style scoped>
.intro {
  max-width: 70ch;
  margin: 0 0 18px;
  color: var(--texte-doux);
}
.grille {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(260px, 1fr));
  gap: 16px;
}
.outil {
  display: flex;
  flex-direction: column;
  gap: 12px;
  padding: 18px;
}
header {
  display: flex;
  align-items: center;
  gap: 14px;
}
.logo {
  display: grid;
  place-items: center;
  width: 52px;
  height: 52px;
  border-radius: 14px;
  background: var(--blanc);
  border: 1px solid var(--bordure);
  box-shadow: var(--ombre);
}
.logo img {
  width: 28px;
  height: 28px;
  object-fit: contain;
  transition: transform var(--lent) var(--rebond);
}
.outil:hover .logo img {
  transform: rotateY(360deg);
}
h3 {
  margin: 0 0 4px;
  font-size: 15px;
}
.detail {
  margin: 0;
  font-size: 13px;
  color: var(--texte-discret);
  flex: 1;
}
.erreur {
  margin: 0;
  font-size: 12px;
  color: var(--danger);
}
footer {
  display: flex;
  gap: 8px;
}
</style>
