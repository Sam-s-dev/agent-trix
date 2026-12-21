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
    {
      // Lien reçu par e-mail : /invitation#jeton=… (page publique, sans compte).
      path: "/invitation",
      name: "invitation",
      component: () => import("@/views/Invitation.vue"),
      meta: { public: true, toujours: true },
    },
    {
      path: "/",
      component: () => import("@/layouts/EspaceTravail.vue"),
      children: [
        { path: "", name: "accueil", component: () => import("@/views/TableauDeBord.vue") },
        {
          path: "espace/:espace/:sous",
          name: "sous-espace",
          component: () => import("@/views/SousEspace.vue"),
        },
      ],
    },
    { path: "/:chemin(.*)*", redirect: "/" },
  ],
});

// Confort d'affichage uniquement : la vraie protection est faite par le serveur et la base.
router.beforeEach(async (vers) => {
  // La page d'invitation s'ouvre toujours, même si quelqu'un est déjà connecté sur l'appareil.
  if (vers.meta.toujours) return;
  const { data } = await supabase.auth.getSession();
  const { data: niveau } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
  const complet =
    !!data.session && !(niveau?.nextLevel === "aal2" && niveau.currentLevel !== "aal2");
  if (!vers.meta.public && !complet) return { name: "connexion" };
  if (vers.name === "connexion" && complet) return { name: "accueil" };
});
