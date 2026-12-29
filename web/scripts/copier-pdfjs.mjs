// Copie les polices standard de pdf.js dans public/pdfjs (servies par le site, même origine) :
// un PDF qui n'embarque pas ses polices s'affiche quand même avec les bonnes formes de lettres.
import { cpSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const racine = join(dirname(fileURLToPath(import.meta.url)), "..");
const source = join(racine, "node_modules", "pdfjs-dist", "standard_fonts");
const cible = join(racine, "public", "pdfjs", "standard_fonts");
mkdirSync(cible, { recursive: true });
cpSync(source, cible, { recursive: true });
