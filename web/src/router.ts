import { createRouter, createWebHistory } from "vue-router";

import { supabase } from "@/lib/supabase";

export const router = createRouter({
  history: createWebHistory(),
  routes: [
    {
      path: "/connexion",
      name: "connexion",
      component: () => import("@/views/Connexion.vue"),
      meta: { public: true },
    },
    { path: "/", name: "accueil", component: () => import("@/views/Accueil.vue") },
    { path: "/:chemin(.*)*", redirect: "/" },
  ],
});

// Confort d'affichage uniquement : la vraie protection est faite par le serveur et la base.
router.beforeEach(async (vers) => {
  const { data } = await supabase.auth.getSession();
  const { data: niveau } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
  const complet =
    !!data.session && !(niveau?.nextLevel === "aal2" && niveau.currentLevel !== "aal2");
  if (!vers.meta.public && !complet) return { name: "connexion" };
  if (vers.name === "connexion" && complet) return { name: "accueil" };
});
