// Extrait les logos officiels (version 2020) depuis le jeu d'icônes « logos » (Iconify, CC0)
// vers des fichiers SVG locaux : la page ne charge jamais d'icône depuis un site extérieur.
// Docs et Sheets n'existant pas dans ce jeu, ils sont dessinés à la main dans src/assets/logos.
import { readFileSync, writeFileSync } from "node:fs";

const jeu = JSON.parse(
  readFileSync(new URL("../node_modules/@iconify-json/logos/icons.json", import.meta.url)),
);
const LOGOS = {
  gmail: "google-gmail-2020",
  agenda: "google-calendar-2020",
  drive: "google-drive-2020",
};

for (const [fichier, nom] of Object.entries(LOGOS)) {
  const icone = jeu.icons[nom];
  const largeur = icone.width ?? jeu.width;
  const hauteur = icone.height ?? jeu.height;
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${largeur} ${hauteur}">${icone.body}</svg>\n`;
  writeFileSync(new URL(`../src/assets/logos/${fichier}.svg`, import.meta.url), svg);
  console.log(`${fichier}.svg ← ${nom}`);
}
