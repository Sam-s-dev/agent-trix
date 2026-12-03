import "@fontsource-variable/inter"; // police servie localement (aucun site extérieur)
import "./styles/theme.css";
import "./styles/motion.css";
import "./styles/ui.css";

import { createApp } from "vue";

import App from "./App.vue";
import { reflet } from "./lib/toasts";
import { router } from "./router";

createApp(App).use(router).directive("reflet", reflet).mount("#app");
