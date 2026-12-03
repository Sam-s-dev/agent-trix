<script setup lang="ts">
import {
  Alert02Icon,
  CheckmarkCircle02Icon,
  InformationCircleIcon,
  Robot01Icon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";

import { toasts } from "@/lib/toasts";

const ICONES = {
  succes: CheckmarkCircle02Icon,
  erreur: Alert02Icon,
  info: InformationCircleIcon,
  trix: Robot01Icon,
};
</script>

<template>
  <div class="pile" aria-live="polite">
    <TransitionGroup name="toast">
      <div v-for="t in toasts" :key="t.id" class="toast" :class="t.genre" role="status">
        <HugeiconsIcon :icon="ICONES[t.genre]" :size="18" />
        <span>{{ t.texte }}</span>
      </div>
    </TransitionGroup>
  </div>
</template>

<style scoped>
.pile {
  position: fixed;
  right: 24px;
  bottom: 100px; /* au-dessus du bouton de TRIX */
  z-index: 60;
  display: flex;
  flex-direction: column;
  align-items: flex-end;
  gap: 10px;
  pointer-events: none;
}
.toast {
  display: flex;
  align-items: center;
  gap: 10px;
  max-width: 380px;
  padding: 12px 16px;
  border-radius: 12px;
  background: var(--blanc);
  border: 1px solid var(--bordure);
  box-shadow: 0 16px 40px rgb(15 23 42 / 0.14);
  font-size: 14px;
  font-weight: 500;
}
.toast.succes svg {
  color: var(--succes);
}
.toast.erreur {
  border-color: #fecaca;
}
.toast.erreur svg {
  color: var(--danger);
}
.toast.info svg,
.toast.trix svg {
  color: var(--primaire);
}
.toast.trix {
  border-color: var(--bordure-bleue);
  background: linear-gradient(135deg, #fff, var(--bleu-50));
}
.toast-enter-active {
  transition:
    transform 0.45s var(--rebond),
    opacity 0.3s ease;
}
.toast-leave-active {
  transition:
    transform 0.25s ease,
    opacity 0.25s ease;
}
.toast-enter-from {
  transform: translateY(16px) scale(0.95);
  opacity: 0;
}
.toast-leave-to {
  transform: translateX(24px);
  opacity: 0;
}
</style>
