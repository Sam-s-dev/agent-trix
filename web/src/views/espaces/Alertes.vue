<script setup lang="ts">
// Tableau de bord › Alertes : ce qui demande votre attention, calculé en direct par la base avec
// les droits de votre rôle (rien n'est stocké ni inventé). Chaque alerte mène à l'écran concerné.
import {
  Alert02Icon,
  ArrowRight01Icon,
  CheckmarkCircle02Icon,
  InformationCircleIcon,
  RefreshIcon,
  SparklesIcon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import { api } from "@/lib/api";
import { demanderATrix } from "@/lib/assistant";
import { gnf } from "@/lib/format";
import { essayer } from "@/lib/requete";
import { session } from "@/lib/session";

type Niveau = "critique" | "attention" | "info";
interface Alerte {
  cle: string;
  niveau: Niveau;
  espace: string;
  sous_espace: string | null;
  titre: string;
  detail?: string;
  montant?: number;
  nombre?: number;
  depuis?: string;
}

const NIVEAUX: Record<Niveau, { libelle: string; icone: object }> = {
  critique: { libelle: "Urgent", icone: Alert02Icon },
  attention: { libelle: "À traiter", icone: Alert02Icon },
  info: { libelle: "À surveiller", icone: InformationCircleIcon },
};

const alertes = ref<Alerte[]>([]);
const chargement = ref(true);
const filtre = ref<Niveau | "toutes">("toutes");
const misAJour = ref<Date | null>(null);

async function charger() {
  chargement.value = true;
  alertes.value = (await essayer(() => api<Alerte[]>("/moi/alertes"))) ?? [];
  misAJour.value = new Date();
  chargement.value = false;
}
onMounted(charger);

const compte = (n: Niveau) => alertes.value.filter((a) => a.niveau === n).length;
const visibles = computed(() => (filtre.value === "toutes" ? alertes.value : alertes.value.filter((a) => a.niveau === filtre.value)));
const heure = computed(() =>
  misAJour.value ? new Intl.DateTimeFormat("fr-FR", { hour: "2-digit", minute: "2-digit" }).format(misAJour.value) : "",
);

/** Lien vers l'écran concerné, seulement s'il figure dans le menu du rôle. */
function lien(a: Alerte) {
  if (!a.sous_espace) return null;
  const autorise = session.navigation.some((e) => e.id === a.espace && e.sous_espaces.some((s) => s.id === a.sous_espace));
  return autorise ? { name: "sous-espace", params: { espace: a.espace, sous: a.sous_espace } } : null;
}
const nomEspace = (id: string) => session.navigation.find((e) => e.id === id)?.nom ?? "";

function priorites() {
  const liste = alertes.value
    .slice(0, 15)
    .map((a) => `- [${NIVEAUX[a.niveau].libelle}] ${a.titre}${a.detail ? ` (${a.detail})` : ""}${a.montant ? ` : ${gnf(a.montant)}` : ""}`)
    .join("\n");
  demanderATrix(
    `Voici mes alertes du jour :\n${liste}\n\nClasse-les par priorité et dis-moi quoi faire en premier, concrètement. ` +
      "Pour les relances, prépare les messages (sans rien envoyer sans mon accord).",
  );
}
</script>

<template>
  <div class="alertes">
    <div class="barre-outils">
      <div class="filtres espace-flex" role="tablist" aria-label="Filtrer par gravité">
        <button type="button" role="tab" :aria-selected="filtre === 'toutes'" :class="{ actif: filtre === 'toutes' }" @click="filtre = 'toutes'">
          Toutes <span class="compte">{{ alertes.length }}</span>
        </button>
        <button
          v-for="n in (['critique', 'attention', 'info'] as Niveau[])"
          :key="n"
          type="button"
          role="tab"
          :aria-selected="filtre === n"
          :class="[n, { actif: filtre === n }]"
          @click="filtre = n"
        >
          {{ NIVEAUX[n].libelle }} <span class="compte">{{ compte(n) }}</span>
        </button>
      </div>
      <button v-if="alertes.length" type="button" class="btn btn-secondaire" @click="priorites">
        <HugeiconsIcon :icon="SparklesIcon" :size="18" /> Priorités avec TRIX
      </button>
      <button type="button" class="btn btn-fantome" :disabled="chargement" aria-label="Actualiser" @click="charger">
        <HugeiconsIcon :icon="RefreshIcon" :size="18" :class="{ tourne: chargement }" />
      </button>
    </div>
    <p v-if="heure" class="maj">Calculées en direct à {{ heure }} avec les droits de votre rôle.</p>

    <div v-if="chargement && !alertes.length" class="liste">
      <div v-for="i in 4" :key="i" class="squelette" style="height: 76px; border-radius: 14px"></div>
    </div>
    <section v-else-if="!visibles.length" class="carte">
      <EtatVide
        :icone="CheckmarkCircle02Icon"
        :titre="alertes.length ? 'Rien dans cette catégorie' : 'Tout est en ordre'"
        :texte="alertes.length ? '' : 'Aucune décision en retard, aucune facture impayée, aucune affaire oubliée. TRIX vérifie à chaque ouverture de cet écran.'"
      />
    </section>
    <TransitionGroup v-else tag="ul" name="liste" class="liste">
      <li v-for="(a, i) in visibles" :key="a.cle" class="apparait" :style="{ '--i': i }">
        <component :is="lien(a) ? 'RouterLink' : 'div'" :to="lien(a) ?? undefined" class="alerte carte" :class="a.niveau">
          <span class="pictogramme"><HugeiconsIcon :icon="NIVEAUX[a.niveau].icone" :size="20" /></span>
          <div class="corps">
            <p class="titre">{{ a.titre }}</p>
            <p class="detail">
              <span class="etiquette">{{ NIVEAUX[a.niveau].libelle }}</span>
              <span v-if="nomEspace(a.espace)">{{ nomEspace(a.espace) }}</span>
              <span v-if="a.detail">{{ a.detail }}</span>
            </p>
          </div>
          <strong v-if="a.montant" class="montant">{{ gnf(a.montant) }}</strong>
          <HugeiconsIcon v-if="lien(a)" :icon="ArrowRight01Icon" :size="18" class="fleche" />
        </component>
      </li>
    </TransitionGroup>
  </div>
</template>

<style scoped>
.alertes {
  max-width: 980px;
}
.filtres {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
.filtres button {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 8px 14px;
  border: 1px solid var(--bordure, #e2e8f0);
  border-radius: 999px;
  background: #fff;
  color: var(--texte-doux);
  font: inherit;
  font-size: 14px;
  cursor: pointer;
}
.filtres button.actif {
  border-color: var(--bleu-600, #2563eb);
  background: var(--bleu-50);
  color: var(--bleu-700, #1d4ed8);
  font-weight: 600;
}
.compte {
  min-width: 22px;
  padding: 1px 7px;
  border-radius: 999px;
  background: #f1f5f9;
  font-size: 12px;
  text-align: center;
}
.filtres .critique .compte {
  background: #fee2e2;
  color: #b91c1c;
}
.filtres .attention .compte {
  background: #ffedd5;
  color: #c2410c;
}
.maj {
  margin: -4px 0 14px;
  color: var(--texte-discret);
  font-size: 13px;
}
.liste {
  display: flex;
  flex-direction: column;
  gap: 10px;
  margin: 0;
  padding: 0;
  list-style: none;
}
.alerte {
  display: flex;
  align-items: center;
  gap: 14px;
  min-width: 0;
  padding: 14px 16px;
  border-left: 4px solid #94a3b8;
  color: inherit;
  text-decoration: none;
  transition: transform 0.15s ease, box-shadow 0.15s ease;
}
a.alerte:hover {
  transform: translateY(-1px);
  box-shadow: 0 8px 24px rgba(29, 78, 216, 0.1);
}
.alerte.critique {
  border-left-color: #dc2626;
}
.alerte.attention {
  border-left-color: #f97316;
}
.alerte.info {
  border-left-color: #3b82f6;
}
.pictogramme {
  display: grid;
  flex: none;
  place-items: center;
  width: 38px;
  height: 38px;
  border-radius: 12px;
  background: var(--bleu-50);
  color: #1d4ed8;
}
.critique .pictogramme {
  background: #fee2e2;
  color: #b91c1c;
}
.attention .pictogramme {
  background: #ffedd5;
  color: #c2410c;
}
.corps {
  flex: 1;
  min-width: 0;
}
.titre {
  margin: 0;
  font-weight: 600;
  overflow-wrap: anywhere;
}
.detail {
  display: flex;
  flex-wrap: wrap;
  gap: 2px 10px;
  margin: 4px 0 0;
  color: var(--texte-discret);
  font-size: 13px;
}
.etiquette {
  font-weight: 600;
}
.critique .etiquette {
  color: #b91c1c;
}
.attention .etiquette {
  color: #c2410c;
}
.montant {
  flex: none;
  white-space: nowrap;
}
.fleche {
  flex: none;
  color: var(--texte-discret);
}
.tourne {
  animation: tourner 1s linear infinite;
}
@keyframes tourner {
  to {
    transform: rotate(360deg);
  }
}
@media (max-width: 640px) {
  .filtres {
    flex-wrap: nowrap;
    overflow-x: auto;
    padding-bottom: 4px;
    scrollbar-width: none;
    flex-basis: 100%;
  }
  .filtres button {
    flex: none;
  }
  .alerte {
    flex-wrap: wrap;
    align-items: flex-start;
    gap: 8px 12px;
  }
  .corps {
    flex-basis: calc(100% - 52px);
  }
  .montant {
    margin-left: 50px;
  }
  .fleche {
    display: none;
  }
}
@media (hover: none) {
  a.alerte:hover {
    transform: none;
  }
}
</style>
