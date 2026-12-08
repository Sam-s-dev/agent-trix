import "@fontsource-variable/inter"; // police servie localement (aucun site extérieur)
import "./styles/theme.css";
import "./styles/motion.css";
import "./styles/ui.css";

import { createApp } from "vue";

import App from "./App.vue";
import { reflet } from "./lib/toasts";
import { router } from "./router";

createApp(App).use(router).directive("reflet", reflet).mount("#app");

// Application installable (PWA) : uniquement une fois construite, jamais en développement.
if (import.meta.env.PROD && "serviceWorker" in navigator) {
  window.addEventListener("load", () => {
    navigator.serviceWorker.register("/sw.js").catch(() => {
      /* sans service worker, l'application reste utilisable dans le navigateur */
    });
  });
}
