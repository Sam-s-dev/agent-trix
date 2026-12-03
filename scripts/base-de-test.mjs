// Prépare une base Supabase SÉPARÉE pour les tests d'intégration (dossier tests-db/, ignoré par
// Git) : mêmes migrations et même configuration que la base de travail, mais un autre projet et
// d'autres ports (553xx au lieu de 543xx). Les tests n'écrivent ainsi jamais dans la base que
// l'équipe utilise. Lancé par `npm run db:test:start`.
import { cpSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";

const source = new URL("../supabase/", import.meta.url);
const cible = new URL("../tests-db/supabase/", import.meta.url);

mkdirSync(cible, { recursive: true });
rmSync(new URL("migrations/", cible), { recursive: true, force: true });
cpSync(new URL("migrations/", source), new URL("migrations/", cible), { recursive: true });

const config = readFileSync(new URL("config.jsonc", source), "utf8")
  .replace(/"project_id":\s*"[^"]*"/, '"project_id": "trix_tests"')
  .replace(/\b543(\d\d)\b/g, "553$1");
writeFileSync(new URL("config.jsonc", cible), config);
console.log("Base de test prête dans tests-db/ (ports 553xx).");
