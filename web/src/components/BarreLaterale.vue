<script setup lang="ts">
// Barre latérale : les grands espaces et leurs sous-espaces autorisés pour le rôle, dans l'ordre
// défini par les données. Les compteurs viennent du tableau de bord (droits du membre).
import { ArrowDown01Icon, Logout01Icon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, ref, watch } from "vue";
import { useRoute, useRouter } from "vue-router";

import LogoTrix from "@/components/LogoTrix.vue";
import type { Espace } from "@/lib/api";
import { iconeEspace } from "@/lib/icones";
import { deconnexion, session } from "@/lib/session";

defineEmits<{ naviguer: [] }>();

const route = useRoute();
const router = useRouter();
const ouverts = ref<Set<string>>(new Set());

const espaceActif = computed(() =>
  route.name === "accueil" ? "tableau_de_bord" : String(route.params.espace ?? ""),
);

// L'espace de la page affichée reste ouvert.
watch(
  espaceActif,
  (id) => {
    if (id && id !== "tableau_de_bord") ouverts.value.add(id);
  },
  { immediate: true },
);

const initiales = computed(() => {
  const nom = session.profil?.full_name || session.profil?.email || "?";
  return nom
    .split(/\s+/)
    .slice(0, 2)
    .map((m) => m[0]?.toUpperCase())
    .join("");
});

function badge(espace: Espace) {
  return session.tableau?.badges[espace.id] ?? 0;
}

function basculer(espace: Espace) {
  if (espace.id === "tableau_de_bord") return;
  const s = new Set(ouverts.value);
  if (s.has(espace.id)) s.delete(espace.id);
  else s.add(espace.id);
  ouverts.value = s;
}

async function quitter() {
  await deconnexion();
  await router.replace({ name: "connexion" });
}
</script>

<template>
  <nav class="barre" aria-label="Espaces de travail">
    <header class="marque">
      <LogoTrix :taille="36" />
      <div>
        <p class="nom">TRIX</p>
        <p class="sous-nom">TRILLIONX</p>
      </div>
    </header>

    <ul class="espaces">
      <li v-for="espace in session.navigation" :key="espace.id">
        <RouterLink
          v-if="espace.id === 'tableau_de_bord'"
          :to="{ name: 'accueil' }"
          class="espace"
          :class="{ actif: espaceActif === espace.id }"
          @click="$emit('naviguer')"
        >
          <HugeiconsIcon :icon="iconeEspace(espace.icone)" :size="20" class="icone" />
          <span class="libelle">{{ espace.nom }}</span>
        </RouterLink>

        <template v-else>
          <button
            type="button"
            class="espace"
            :class="{ actif: espaceActif === espace.id }"
            :aria-expanded="ouverts.has(espace.id)"
            @click="basculer(espace)"
          >
            <HugeiconsIcon :icon="iconeEspace(espace.icone)" :size="20" class="icone" />
            <span class="libelle">{{ espace.nom }}</span>
            <span v-if="badge(espace)" class="badge" :aria-label="`${badge(espace)} à traiter`">
              {{ badge(espace) > 99 ? "99+" : badge(espace) }}
            </span>
            <HugeiconsIcon
              :icon="ArrowDown01Icon"
              :size="16"
              class="chevron"
              :class="{ ouvert: ouverts.has(espace.id) }"
            />
          </button>
          <Transition name="deplier">
          <ul v-if="ouverts.has(espace.id)" class="sous-espaces">
            <li v-for="sous in espace.sous_espaces" :key="sous.id">
              <RouterLink
                :to="{ name: 'sous-espace', params: { espace: espace.id, sous: sous.id } }"
                class="sous"
                active-class="actif"
                @click="$emit('naviguer')"
              >
                {{ sous.nom }}
                <span v-if="sous.acces === 'lecture'" class="lecture" title="Consultation seule">
                  lecture
                </span>
              </RouterLink>
            </li>
          </ul>
          </Transition>
        </template>
      </li>
    </ul>

    <footer v-if="session.profil" class="profil">
      <span class="avatar" aria-hidden="true">{{ initiales }}</span>
      <div class="identite">
        <p class="qui">{{ session.profil.full_name || session.profil.email }}</p>
        <p class="role">{{ session.profil.role.name }}</p>
      </div>
      <button type="button" class="sortie" aria-label="Se déconnecter" title="Se déconnecter" @click="quitter">
        <HugeiconsIcon :icon="Logout01Icon" :size="18" />
      </button>
    </footer>
  </nav>
</template>

<style scoped>
.barre {
  display: flex;
  flex-direction: column;
  height: 100%;
  background: var(--blanc);
  border-right: 1px solid var(--bordure);
}

.marque {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 20px 20px 16px;
}

.monogramme {
  display: grid;
  place-items: center;
  width: 34px;
  height: 34px;
  border-radius: 10px;
  background: linear-gradient(135deg, var(--primaire), var(--accent));
  color: #fff;
  font-weight: 700;
}

.nom {
  margin: 0;
  font-weight: 700;
  line-height: 1.1;
}

.sous-nom {
  margin: 0;
  font-size: 10px;
  font-weight: 600;
  letter-spacing: 0.16em;
  color: var(--texte-discret);
}

.espaces {
  flex: 1;
  overflow-y: auto;
  margin: 0;
  padding: 4px 12px 12px;
  list-style: none;
}

.espace {
  display: flex;
  align-items: center;
  gap: 12px;
  width: 100%;
  min-height: 40px;
  padding: 8px 10px;
  margin-bottom: 2px;
  border: 0;
  border-radius: 10px;
  background: transparent;
  color: var(--texte-doux);
  font-size: 14px;
  font-weight: 500;
  text-align: left;
  text-decoration: none;
  cursor: pointer;
}

.espace:hover {
  background: var(--surface);
  color: var(--texte);
}

.espace {
  position: relative;
  transition:
    background var(--rapide),
    color var(--rapide),
    transform var(--moyen) var(--sortie);
}

.espace:hover .icone {
  transform: scale(1.12) rotate(-4deg);
}

.icone {
  transition: transform var(--moyen) var(--rebond);
}

.espace.actif {
  background: linear-gradient(90deg, var(--bleu-50), rgb(239 246 255 / 0.4));
  color: var(--primaire);
}

.espace.actif::before {
  content: "";
  position: absolute;
  left: -12px;
  top: 8px;
  bottom: 8px;
  width: 3px;
  border-radius: 0 3px 3px 0;
  background: var(--degrade);
  animation: apparaitre var(--moyen) var(--sortie);
}

.espace:focus-visible,
.sous:focus-visible,
.sortie:focus-visible {
  outline: none;
  box-shadow: var(--focus);
}

.icone {
  flex-shrink: 0;
}

.libelle {
  flex: 1;
}

.badge {
  min-width: 20px;
  padding: 1px 6px;
  border-radius: 999px;
  background: var(--primaire);
  color: #fff;
  font-size: 11px;
  font-weight: 700;
  text-align: center;
}

.chevron {
  color: var(--texte-discret);
  transition: transform 0.15s;
}

.chevron.ouvert {
  transform: rotate(180deg);
}

.sous-espaces {
  margin: 2px 0 8px 21px;
  padding: 0 0 0 12px;
  list-style: none;
  border-left: 1px solid var(--bordure-bleue);
  overflow: hidden;
}

.deplier-enter-active,
.deplier-leave-active {
  transition:
    max-height 0.4s var(--sortie),
    opacity 0.3s ease,
    transform 0.4s var(--sortie);
  max-height: 520px;
}
.deplier-enter-from,
.deplier-leave-to {
  max-height: 0;
  opacity: 0;
  transform: translateY(-6px);
}

.sous-espaces li {
  animation: apparaitre 0.4s var(--sortie) both;
}
.sous-espaces li:nth-child(2) { animation-delay: 30ms; }
.sous-espaces li:nth-child(3) { animation-delay: 60ms; }
.sous-espaces li:nth-child(4) { animation-delay: 90ms; }
.sous-espaces li:nth-child(5) { animation-delay: 120ms; }
.sous-espaces li:nth-child(6) { animation-delay: 150ms; }
.sous-espaces li:nth-child(7) { animation-delay: 180ms; }

.sous {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
  padding: 7px 10px;
  border-radius: 8px;
  color: var(--texte-doux);
  font-size: 13px;
  text-decoration: none;
}

.sous:hover {
  background: var(--surface);
  color: var(--texte);
}

.sous.actif {
  color: var(--primaire);
  font-weight: 600;
  background: rgb(29 78 216 / 0.06);
}

.lecture {
  font-size: 10px;
  font-weight: 600;
  text-transform: uppercase;
  letter-spacing: 0.04em;
  color: var(--texte-discret);
}

.profil {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 14px 16px;
  border-top: 1px solid var(--bordure);
}

.avatar {
  display: grid;
  place-items: center;
  width: 36px;
  height: 36px;
  border-radius: 50%;
  background: var(--surface);
  border: 1px solid var(--bordure);
  font-size: 13px;
  font-weight: 700;
  color: var(--primaire);
  flex-shrink: 0;
}

.identite {
  flex: 1;
  min-width: 0;
}

.qui,
.role {
  margin: 0;
  overflow: hidden;
  white-space: nowrap;
  text-overflow: ellipsis;
}

.qui {
  font-size: 13px;
  font-weight: 600;
}

.role {
  font-size: 12px;
  color: var(--texte-discret);
}

.sortie {
  display: grid;
  place-items: center;
  width: 34px;
  height: 34px;
  border: 0;
  border-radius: 8px;
  background: transparent;
  color: var(--texte-discret);
  cursor: pointer;
}

.sortie:hover {
  background: var(--danger-fond);
  color: var(--danger);
}
</style>
