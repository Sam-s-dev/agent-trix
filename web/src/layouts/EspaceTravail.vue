<script setup lang="ts">
import {
  Cancel01Icon,
  Menu01Icon,
  Notification03Icon,
  PauseIcon,
  CheckmarkCircle02Icon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref } from "vue";
import { useRoute, useRouter } from "vue-router";

import AssistantTrix from "@/components/AssistantTrix.vue";
import BarreLaterale from "@/components/BarreLaterale.vue";
import { ErreurApi } from "@/lib/api";
import { chargerEspace, deconnexion, session } from "@/lib/session";

const route = useRoute();
const router = useRouter();
const menuOuvert = ref(false);
const erreur = ref("");

onMounted(async () => {
  try {
    await chargerEspace();
  } catch (e) {
    if (e instanceof ErreurApi && (e.statut === 401 || e.statut === 403)) {
      await deconnexion();
      await router.replace({ name: "connexion" });
    } else {
      erreur.value = "Le serveur TRIX ne répond pas. Réessayez dans un instant.";
    }
  }
});

const titre = computed(() => {
  if (route.name === "accueil") return "Tableau de bord";
  const espace = session.navigation.find((e) => e.id === route.params.espace);
  const sous = espace?.sous_espaces.find((s) => s.id === route.params.sous);
  return sous?.nom ?? espace?.nom ?? "";
});

const espaceDuTitre = computed(() =>
  route.name === "accueil"
    ? ""
    : (session.navigation.find((e) => e.id === route.params.espace)?.nom ?? ""),
);

const nonLues = computed(() => session.tableau?.notifications_non_lues ?? 0);
const enPause = computed(() => session.tableau?.trix_en_pause ?? false);
</script>

<template>
  <div class="espace-travail" :class="{ 'menu-ouvert': menuOuvert }">
    <aside class="cote">
      <BarreLaterale @naviguer="menuOuvert = false" />
    </aside>
    <div class="voile-mobile" aria-hidden="true" @click="menuOuvert = false"></div>

    <div class="principal">
      <header class="haut">
        <button
          type="button"
          class="bouton-icone menu"
          :aria-label="menuOuvert ? 'Fermer le menu' : 'Ouvrir le menu'"
          @click="menuOuvert = !menuOuvert"
        >
          <HugeiconsIcon :icon="menuOuvert ? Cancel01Icon : Menu01Icon" :size="20" />
        </button>

        <div class="titres">
          <p v-if="espaceDuTitre" class="fil">{{ espaceDuTitre }}</p>
          <h1 :key="titre">{{ titre }}</h1>
        </div>

        <span v-if="session.tableau" class="etat" :class="{ pause: enPause }">
          <HugeiconsIcon :icon="enPause ? PauseIcon : CheckmarkCircle02Icon" :size="16" />
          {{ enPause ? "TRIX en pause" : "TRIX actif" }}
        </span>

        <RouterLink
          :to="{ name: 'sous-espace', params: { espace: 'notifications_journal', sous: 'noj_notifications' } }"
          class="bouton-icone cloche"
          :aria-label="`Notifications : ${nonLues} non lue(s)`"
        >
          <HugeiconsIcon :icon="Notification03Icon" :size="20" />
          <span v-if="nonLues" class="pastille">{{ nonLues > 9 ? "9+" : nonLues }}</span>
        </RouterLink>
      </header>

      <main class="contenu">
        <p v-if="erreur" class="erreur" role="alert">{{ erreur }}</p>
        <RouterView v-else-if="session.pret" v-slot="{ Component, route: r }">
          <Transition name="page" mode="out-in">
            <component :is="Component" :key="r.fullPath" />
          </Transition>
        </RouterView>
        <div v-else class="chargement" aria-live="polite" aria-label="Chargement de votre espace">
          <div class="squelette" style="height: 32px; width: 240px"></div>
          <div class="squelette" style="height: 140px; border-radius: 16px"></div>
          <div class="squelette" style="height: 260px; border-radius: 16px"></div>
        </div>
      </main>
    </div>
    <AssistantTrix v-if="session.pret" />
  </div>
</template>

<style scoped>
.espace-travail {
  display: grid;
  grid-template-columns: 272px minmax(0, 1fr);
  min-height: 100dvh;
  background: var(--surface);
}

.cote {
  position: sticky;
  top: 0;
  height: 100dvh;
}

.voile-mobile {
  display: none;
}

.principal {
  display: flex;
  flex-direction: column;
  min-width: 0;
}

.haut {
  position: sticky;
  top: 0;
  z-index: 5;
  display: flex;
  align-items: center;
  gap: 14px;
  min-height: 72px;
  padding: 12px 32px;
  background: rgb(255 255 255 / 0.9);
  backdrop-filter: blur(8px);
  border-bottom: 1px solid var(--bordure);
}

.titres {
  flex: 1;
  min-width: 0;
}

.fil {
  margin: 0;
  font-size: 12px;
  color: var(--texte-discret);
}

h1 {
  margin: 0;
  font-size: 20px;
  font-weight: 700;
  letter-spacing: -0.01em;
}

.etat {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 6px 12px;
  border-radius: 999px;
  background: rgb(22 163 74 / 0.08);
  color: var(--succes);
  font-size: 13px;
  font-weight: 600;
}

.etat.pause {
  background: rgb(217 119 6 / 0.1);
  color: var(--alerte);
}

.bouton-icone {
  position: relative;
  display: grid;
  place-items: center;
  width: 40px;
  height: 40px;
  border: 1px solid var(--bordure);
  border-radius: 10px;
  background: var(--blanc);
  color: var(--texte-doux);
  cursor: pointer;
}

.bouton-icone:hover {
  color: var(--texte);
  background: var(--surface);
}

.bouton-icone:focus-visible {
  outline: none;
  box-shadow: var(--focus);
}

.menu {
  display: none;
}

.pastille {
  position: absolute;
  top: -6px;
  right: -6px;
  min-width: 18px;
  height: 18px;
  padding: 0 5px;
  border-radius: 999px;
  background: var(--danger);
  color: #fff;
  font-size: 11px;
  font-weight: 700;
  line-height: 18px;
  text-align: center;
}

.contenu {
  flex: 1;
  padding: 28px 32px 40px;
}

.chargement {
  display: flex;
  flex-direction: column;
  gap: 14px;
}

.titres h1 {
  animation: apparaitre var(--moyen) var(--sortie) both;
}

.erreur {
  padding: 12px 14px;
  border-radius: var(--rayon);
  background: var(--danger-fond);
  color: var(--danger);
}

@media (max-width: 960px) {
  .espace-travail {
    grid-template-columns: 1fr;
  }
  .cote {
    position: fixed;
    inset: 0 auto 0 0;
    width: 280px;
    z-index: 20;
    transform: translateX(-100%);
    transition: transform 0.2s;
  }
  .menu-ouvert .cote {
    transform: none;
    box-shadow: var(--ombre);
  }
  .menu-ouvert .voile-mobile {
    display: block;
    position: fixed;
    inset: 0;
    z-index: 15;
    background: rgb(15 23 42 / 0.35);
  }
  .menu {
    display: grid;
  }
  .haut {
    padding: 10px 16px;
  }
  .etat {
    display: none;
  }
  .contenu {
    padding: 20px 16px 32px;
  }
}
</style>
