<script setup lang="ts">
// Les outils en orbite autour de TRIX (le robot de l'image), chacun tournant sur lui-même.
// La LISTE vient de la base (table « outils », lue sans connexion via /public/outils) ;
// les logos officiels sont stockés localement : aucun chargement depuis un site extérieur.
import { computed, onMounted, ref } from "vue";

import image from "@/assets/trix-hologramme.jpg";
import { logoOutil } from "@/lib/logos";

const liste = ref<{ id: string; nom: string }[]>([]);
const outils = computed(() =>
  liste.value
    .map((o) => ({ ...o, logo: logoOutil(o.id) }))
    .filter((o): o is { id: string; nom: string; logo: string } => !!o.logo),
);

onMounted(async () => {
  try {
    const r = await fetch(`${import.meta.env.VITE_API_URL}/public/outils`);
    if (r.ok) liste.value = await r.json();
  } catch {
    /* sans réseau : l'image seule reste affichée */
  }
});
</script>

<template>
  <section class="panneau" :style="{ backgroundImage: `url(${image})` }">
    <div class="voile" aria-hidden="true"></div>

    <!-- Centre de l'orbite = le robot (même pourcentage que background-position). -->
    <div class="scene" aria-hidden="true">
      <div class="anneau">
        <div v-if="outils.length" class="trace"></div>
        <div
          v-for="(outil, i) in outils"
          :key="outil.id"
          class="porteur"
          :style="{ '--angle': `${(360 / outils.length) * i}deg` }"
        >
          <div class="redresseur">
            <div class="pastille" :style="{ '--decalage': `${-1.6 * i}s` }">
              <img :src="outil.logo" alt="" draggable="false" />
            </div>
          </div>
        </div>
      </div>
    </div>

    <div class="legende">
      <p class="surtitre">Connecté à vos outils</p>
      <p class="titre">TRIX travaille là où votre équipe travaille.</p>
      <ul class="noms">
        <li v-for="outil in outils" :key="outil.id">{{ outil.nom }}</li>
      </ul>
    </div>
  </section>
</template>

<style scoped>
.panneau {
  /* Centre = la taille du robot : l'anneau passe autour de son corps, sous son visage. */
  --x: 57.5%;
  --y: 46%;
  --rayon-orbite: clamp(130px, 16vw, 230px);
  --duree-orbite: 40s;
  --inclinaison: 72deg;
  position: relative;
  height: 100%;
  min-height: 520px;
  border-radius: var(--rayon-grand);
  overflow: hidden;
  background-size: cover;
  background-position: var(--x) var(--y);
  isolation: isolate;
}

.voile {
  position: absolute;
  inset: 0;
  background: linear-gradient(180deg, rgb(15 23 42 / 0) 45%, rgb(15 23 42 / 0.82) 100%);
  z-index: 0;
}

/* --------------------------------------------------------------- orbite */
.scene {
  position: absolute;
  left: var(--x);
  top: var(--y);
  width: 0;
  height: 0;
  perspective: 1200px;
  z-index: 1;
}

.anneau {
  position: absolute;
  transform-style: preserve-3d;
  animation: orbite var(--duree-orbite) linear infinite;
}

.trace {
  position: absolute;
  width: calc(var(--rayon-orbite) * 2);
  height: calc(var(--rayon-orbite) * 2);
  left: calc(var(--rayon-orbite) * -1);
  top: calc(var(--rayon-orbite) * -1);
  border-radius: 50%;
  border: 1px solid rgb(56 189 248 / 0.45);
  box-shadow:
    0 0 24px rgb(56 189 248 / 0.25),
    inset 0 0 24px rgb(56 189 248 / 0.15);
}

.porteur {
  position: absolute;
  transform-style: preserve-3d;
  transform: rotateZ(var(--angle)) translateX(var(--rayon-orbite));
}

/* Annule la rotation de l'orbite et l'inclinaison : la pastille fait face à l'écran. */
.redresseur {
  transform-style: preserve-3d;
  animation: contre-orbite var(--duree-orbite) linear infinite;
}

.porteur {
  animation: entree-orbite 0.9s var(--rebond) both;
}

@keyframes entree-orbite {
  from {
    opacity: 0;
    transform: rotateZ(var(--angle)) translateX(0) scale(0.2);
  }
}

.pastille {
  --taille: clamp(48px, 4.4vw, 64px);
  width: var(--taille);
  height: var(--taille);
  margin: calc(var(--taille) / -2) 0 0 calc(var(--taille) / -2);
  display: grid;
  place-items: center;
  border-radius: 50%;
  background: rgb(255 255 255 / 0.96);
  box-shadow:
    0 0 0 1px rgb(255 255 255 / 0.6),
    0 0 22px rgb(56 189 248 / 0.55),
    0 10px 24px rgb(2 6 23 / 0.35);
}

.pastille img {
  width: 54%;
  height: 54%;
  object-fit: contain;
  /* Chaque logo tourne sur lui-même. */
  animation: sur-soi 6s linear infinite;
  animation-delay: var(--decalage);
}

@keyframes orbite {
  from {
    transform: rotateX(var(--inclinaison)) rotateZ(0deg);
  }
  to {
    transform: rotateX(var(--inclinaison)) rotateZ(360deg);
  }
}

@keyframes contre-orbite {
  from {
    transform: rotateZ(calc(-1 * var(--angle))) rotateZ(0deg) rotateX(calc(-1 * var(--inclinaison)));
  }
  to {
    transform: rotateZ(calc(-1 * var(--angle))) rotateZ(-360deg)
      rotateX(calc(-1 * var(--inclinaison)));
  }
}

@keyframes sur-soi {
  to {
    transform: rotateY(360deg);
  }
}

/* --------------------------------------------------------------- légende */
.legende {
  position: absolute;
  left: 0;
  right: 0;
  bottom: 0;
  padding: 32px 36px;
  color: #fff;
  z-index: 2;
}

.surtitre {
  margin: 0 0 6px;
  font-size: 12px;
  font-weight: 600;
  letter-spacing: 0.08em;
  text-transform: uppercase;
  color: var(--accent);
}

.titre {
  margin: 0 0 14px;
  font-size: clamp(18px, 1.6vw, 22px);
  font-weight: 600;
  line-height: 1.3;
  max-width: 28ch;
}

.noms {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  margin: 0;
  padding: 0;
  list-style: none;
}

.noms li {
  padding: 4px 10px;
  border-radius: 999px;
  font-size: 12px;
  background: rgb(255 255 255 / 0.12);
  border: 1px solid rgb(255 255 255 / 0.18);
  backdrop-filter: blur(6px);
}

/* Respect du réglage « réduire les animations » du système. */
@media (prefers-reduced-motion: reduce) {
  .anneau,
  .redresseur,
  .pastille img {
    animation: none;
  }
  .anneau {
    transform: rotateX(var(--inclinaison));
  }
  .redresseur {
    transform: rotateZ(calc(-1 * var(--angle))) rotateX(calc(-1 * var(--inclinaison)));
  }
}

@media (max-width: 900px) {
  .panneau {
    min-height: 300px;
    --y: 44%;
    --rayon-orbite: 112px;
  }
  .pastille {
    --taille: 42px;
  }
  /* Petit écran : la légende se réduit à une ligne pour laisser l'orbite visible. */
  .titre,
  .noms {
    display: none;
  }
  .legende {
    padding: 14px 18px;
  }
  .surtitre {
    margin: 0;
  }
}
</style>
