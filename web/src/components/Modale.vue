<script setup lang="ts">
import { Cancel01Icon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { onBeforeUnmount, watch } from "vue";

const props = defineProps<{ ouverte: boolean; titre: string; large?: boolean }>();
const emit = defineEmits<{ fermer: [] }>();

function clavier(e: KeyboardEvent) {
  if (e.key === "Escape") emit("fermer");
}
watch(
  () => props.ouverte,
  (o) => (o ? window.addEventListener("keydown", clavier) : window.removeEventListener("keydown", clavier)),
);
onBeforeUnmount(() => window.removeEventListener("keydown", clavier));
</script>

<template>
  <Teleport to="body">
    <Transition name="fondu">
      <div v-if="ouverte" class="voile" @click.self="emit('fermer')">
        <Transition name="zoom" appear>
          <section class="modale" :class="{ large }" role="dialog" aria-modal="true" :aria-label="titre">
            <header>
              <h2>{{ titre }}</h2>
              <button type="button" class="btn btn-fantome btn-icone" aria-label="Fermer" @click="emit('fermer')">
                <HugeiconsIcon :icon="Cancel01Icon" :size="18" />
              </button>
            </header>
            <div class="corps"><slot /></div>
            <footer v-if="$slots.actions"><slot name="actions" /></footer>
          </section>
        </Transition>
      </div>
    </Transition>
  </Teleport>
</template>

<style scoped>
.voile {
  position: fixed;
  inset: 0;
  z-index: 50;
  display: grid;
  place-items: center;
  padding: 20px;
  background: rgb(15 23 42 / 0.32);
  backdrop-filter: blur(4px);
}
.modale {
  width: min(520px, 100%);
  max-height: calc(100dvh - 40px);
  display: flex;
  flex-direction: column;
  border-radius: 20px;
  background: var(--blanc);
  box-shadow: 0 30px 80px rgb(15 23 42 / 0.25);
  overflow: hidden;
}
.modale.large {
  width: min(760px, 100%);
}
header {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding: 20px 22px 8px;
}
h2 {
  margin: 0;
  font-size: 18px;
}
.corps {
  padding: 10px 22px 20px;
  overflow-y: auto;
}
footer {
  display: flex;
  flex-wrap: wrap;
  justify-content: flex-end;
  gap: 10px;
  padding: 14px 22px;
  border-top: 1px solid var(--bordure);
  background: var(--surface);
}

/* Téléphone : la fenêtre monte du bas, sur toute la largeur, comme une application. */
@media (max-width: 640px) {
  .voile {
    place-items: end stretch;
    padding: 0;
  }
  .modale,
  .modale.large {
    width: 100%;
    max-height: 92dvh;
    border-radius: 20px 20px 0 0;
  }
  header {
    padding: 16px 16px 6px;
  }
  .corps {
    padding: 8px 16px 16px;
    overscroll-behavior: contain;
  }
  footer {
    padding: 12px 16px calc(12px + env(safe-area-inset-bottom));
  }
  footer :slotted(.btn) {
    flex: 1 1 auto;
  }
}
</style>
