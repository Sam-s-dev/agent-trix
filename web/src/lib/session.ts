// État partagé de l'espace de travail : profil, menu et chiffres du tableau de bord.
// Tout vient du serveur TRIX, calculé avec les droits du membre connecté.
import { reactive } from "vue";

import { api, type Espace, type Profil, type TableauDeBord } from "./api";
import { supabase } from "./supabase";

export const session = reactive({
  profil: null as Profil | null,
  navigation: [] as Espace[],
  tableau: null as TableauDeBord | null,
  pret: false,
});

let minuterie: number | undefined;

export async function chargerEspace() {
  const [profil, navigation, tableau] = await Promise.all([
    api<Profil>("/moi"),
    api<Espace[]>("/moi/navigation"),
    api<TableauDeBord>("/moi/tableau-de-bord"),
  ]);
  Object.assign(session, { profil, navigation, tableau, pret: true });
  window.clearInterval(minuterie);
  // Les compteurs (approbations, notifications) se mettent à jour chaque minute.
  minuterie = window.setInterval(actualiserChiffres, 60_000);
}

export async function actualiserChiffres() {
  try {
    session.tableau = await api<TableauDeBord>("/moi/tableau-de-bord");
  } catch {
    /* l'affichage garde les derniers chiffres connus */
  }
}

export async function deconnexion() {
  window.clearInterval(minuterie);
  Object.assign(session, { profil: null, navigation: [], tableau: null, pret: false });
  await supabase.auth.signOut();
}
