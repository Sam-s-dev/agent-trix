// Mise en forme (français, Guinée) et rendu sûr du texte de TRIX.

const nombre = new Intl.NumberFormat("fr-FR", { maximumFractionDigits: 0 });
const compact = new Intl.NumberFormat("fr-FR", { notation: "compact", maximumFractionDigits: 1 });
const date = new Intl.DateTimeFormat("fr-FR", { day: "numeric", month: "short", year: "numeric" });
const dateHeure = new Intl.DateTimeFormat("fr-FR", {
  day: "numeric",
  month: "short",
  hour: "2-digit",
  minute: "2-digit",
});
const relatif = new Intl.RelativeTimeFormat("fr-FR", { numeric: "auto" });

export const gnf = (n: number) => `${nombre.format(n)} GNF`;
export const gnfCompact = (n: number) => `${compact.format(n)} GNF`;
export const laDate = (iso: string) => date.format(new Date(iso));
export const dateEtHeure = (iso: string) => dateHeure.format(new Date(iso));

export function ilYa(iso: string): string {
  const secondes = (new Date(iso).getTime() - Date.now()) / 1000;
  const unites: [Intl.RelativeTimeFormatUnit, number][] = [
    ["year", 31_536_000],
    ["month", 2_592_000],
    ["day", 86_400],
    ["hour", 3_600],
    ["minute", 60],
  ];
  for (const [unite, s] of unites) {
    if (Math.abs(secondes) >= s) return relatif.format(Math.round(secondes / s), unite);
  }
  return "à l'instant";
}

export function initiales(nom: string): string {
  return (
    nom
      .split(/\s+/)
      .filter(Boolean)
      .slice(0, 2)
      .map((m) => m[0]!.toUpperCase())
      .join("") || "?"
  );
}

function echapper(t: string): string {
  return t
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

function enLigne(t: string): string {
  return t
    // Le modèle écrit parfois <br> dans un tableau : déjà échappé, on le remplace par un vrai
    // saut de ligne produit par nous (aucune autre balise n'est jamais rétablie).
    .replace(/&lt;br\s*\/?&gt;/gi, "<br>")
    .replace(/\*\*(.+?)\*\*/g, "<strong>$1</strong>")
    .replace(/(^|[^*])\*(?!\s)(.+?)\*/g, "$1<em>$2</em>")
    .replace(/`([^`]+)`/g, "<code>$1</code>");
}

/**
 * Markdown réduit pour les réponses de TRIX. Le texte est d'abord ÉCHAPPÉ en entier : aucune
 * balise venant du modèle (ou d'un mail cité) ne peut s'exécuter. Seuls gras, italique, code,
 * listes, titres et tableaux simples sont ensuite produits par nous.
 */
export function rendreMarkdown(source: string): string {
  const lignes = echapper(source).split(/\r?\n/);
  const sortie: string[] = [];
  let liste: "ul" | "ol" | null = null;
  const fermerListe = () => {
    if (liste) sortie.push(`</${liste}>`);
    liste = null;
  };

  for (let i = 0; i < lignes.length; i++) {
    const ligne = lignes[i]!;
    // Tableau : | a | b | suivi d'une ligne de séparation.
    if (/^\s*\|.*\|\s*$/.test(ligne) && /^\s*\|[\s:|-]+\|\s*$/.test(lignes[i + 1] ?? "")) {
      fermerListe();
      const cellules = (l: string) =>
        l
          .trim()
          .replace(/^\||\|$/g, "")
          .split("|")
          .map((c) => enLigne(c.trim()));
      const entete = cellules(ligne);
      const corps: string[][] = [];
      i += 2;
      while (i < lignes.length && /^\s*\|.*\|\s*$/.test(lignes[i]!)) corps.push(cellules(lignes[i++]!));
      i -= 1;
      sortie.push(
        `<div class="tableau-md"><table><thead><tr>${entete.map((c) => `<th>${c}</th>`).join("")}</tr></thead><tbody>` +
          corps.map((r) => `<tr>${r.map((c) => `<td>${c}</td>`).join("")}</tr>`).join("") +
          "</tbody></table></div>",
      );
      continue;
    }
    const puce = ligne.match(/^\s*[-*•]\s+(.*)$/);
    const numero = ligne.match(/^\s*\d+[.)]\s+(.*)$/);
    if (puce || numero) {
      const type = puce ? "ul" : "ol";
      if (liste !== type) {
        fermerListe();
        sortie.push(`<${type}>`);
        liste = type;
      }
      sortie.push(`<li>${enLigne((puce ?? numero)![1]!)}</li>`);
      continue;
    }
    fermerListe();
    const titre = ligne.match(/^#{1,4}\s+(.*)$/);
    if (titre) sortie.push(`<p class="titre-md">${enLigne(titre[1]!)}</p>`);
    else if (ligne.trim()) sortie.push(`<p>${enLigne(ligne)}</p>`);
  }
  fermerListe();
  return sortie.join("");
}
