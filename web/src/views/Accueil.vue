<script setup lang="ts">
// Page provisoire après connexion (la barre latérale et le tableau de bord arrivent en W2).
import { CheckmarkCircle02Icon, Logout01Icon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { onMounted, ref } from "vue";
import { useRouter } from "vue-router";

import { api, type Profil } from "@/lib/api";
import { supabase } from "@/lib/supabase";

const router = useRouter();
const profil = ref<Profil | null>(null);

onMounted(async () => {
  try {
    profil.value = await api<Profil>("/moi");
  } catch {
    await supabase.auth.signOut();
    await router.replace({ name: "connexion" });
  }
});

async function deconnexion() {
  await supabase.auth.signOut();
  await router.replace({ name: "connexion" });
}
</script>

<template>
  <main class="accueil">
    <div v-if="profil" class="carte">
      <HugeiconsIcon :icon="CheckmarkCircle02Icon" :size="40" class="ok" />
      <h1>Bonjour {{ profil.full_name.split(" ")[0] || profil.email }}</h1>
      <p>
        Vous êtes connecté en tant que <strong>{{ profil.role.name }}</strong>.
      </p>
      <p class="discret">Le tableau de bord et la barre latérale arrivent à l'étape suivante.</p>
      <button type="button" @click="deconnexion">
        <HugeiconsIcon :icon="Logout01Icon" :size="18" /> Se déconnecter
      </button>
    </div>
  </main>
</template>

<style scoped>
.accueil {
  display: grid;
  place-items: center;
  min-height: 100vh;
  background: var(--surface);
}
.carte {
  width: min(440px, 92vw);
  padding: 40px;
  text-align: center;
  background: var(--blanc);
  border: 1px solid var(--bordure);
  border-radius: var(--rayon-grand);
  box-shadow: var(--ombre);
}
.ok {
  color: var(--succes);
}
h1 {
  margin: 12px 0 8px;
  font-size: 24px;
}
p {
  margin: 0 0 8px;
  color: var(--texte-doux);
}
.discret {
  font-size: 13px;
  color: var(--texte-discret);
}
button {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  margin-top: 20px;
  padding: 10px 18px;
  border: 1px solid var(--bordure);
  border-radius: var(--rayon);
  background: var(--blanc);
  color: var(--texte);
  font-weight: 600;
  cursor: pointer;
}
button:hover {
  background: var(--surface);
}
</style>
