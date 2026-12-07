// Mise en forme (français, Guinée) et lecture sûre du texte de TRIX.

const nombre = new Intl.NumberFormat("fr-FR", { maximumFractionDigits: 0 });
const compact = new Intl.NumberFormat("fr-FR", { notation: "compact", maximumFractionDigits: 1 });
const date = new Intl.DateTimeFormat("fr-FR", { day: "numeric", month: "short", year: "numeric" });
const relatif = new Intl.RelativeTimeFormat("fr-FR", { numeric: "auto" });

export const gnf = (n: number) => `${nombre.format(n)} GNF`;
export const gnfCompact = (n: number) => `${compact.format(n)} GNF`;
export const laDate = (iso: string) => date.format(new Date(iso));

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

const moisCourt = new Intl.DateTimeFormat("fr-FR", { month: "short" });
const moisLong = new Intl.DateTimeFormat("fr-FR", { month: "long", year: "numeric" });
export const libelleMois = (iso: string, long = false) =>
  (long ? moisLong : moisCourt).format(new Date(`${iso}-01T12:00:00`)).replace(".", "");
export const libelleJour = (iso: string) =>
  new Intl.DateTimeFormat("fr-FR", { day: "numeric", month: "short" }).format(new Date(`${iso}T12:00:00`));

/** Blocs de Markdown réduit (texte brut : rien n'est exécuté ni interprété comme du code). */
export type Bloc =
  | { type: "paragraphe"; segments: Segment[] }
  | { type: "titre"; segments: Segment[] }
  | { type: "puce"; segments: Segment[]; numero?: string }
  | { type: "tableau"; lignes: string[][] };
export interface Segment {
  texte: string;
  gras?: boolean;
  italique?: boolean;
}

function segments(ligne: string): Segment[] {
  const sortie: Segment[] = [];
  const motif = /\*\*(.+?)\*\*|\*(.+?)\*|`(.+?)`/g;
  let dernier = 0;
  for (const m of ligne.matchAll(motif)) {
    if (m.index! > dernier) sortie.push({ texte: ligne.slice(dernier, m.index) });
    sortie.push({ texte: m[1] ?? m[2] ?? m[3] ?? "", gras: !!m[1], italique: !!m[2] });
    dernier = m.index! + m[0].length;
  }
  if (dernier < ligne.length) sortie.push({ texte: ligne.slice(dernier) });
  return sortie;
}

export function lireMarkdown(source: string): Bloc[] {
  const lignes = source.split(/\r?\n/);
  const blocs: Bloc[] = [];
  for (let i = 0; i < lignes.length; i++) {
    const l = lignes[i]!;
    if (/^\s*\|.*\|\s*$/.test(l) && /^\s*\|[\s:|-]+\|\s*$/.test(lignes[i + 1] ?? "")) {
      const cellules = (x: string) => x.trim().replace(/^\||\|$/g, "").split("|").map((c) => c.trim().replace(/\*\*/g, ""));
      const tab = [cellules(l)];
      i += 2;
      while (i < lignes.length && /^\s*\|.*\|\s*$/.test(lignes[i]!)) tab.push(cellules(lignes[i++]!));
      i -= 1;
      blocs.push({ type: "tableau", lignes: tab });
      continue;
    }
    const puce = l.match(/^\s*[-*•]\s+(.*)$/);
    const num = l.match(/^\s*(\d+)[.)]\s+(.*)$/);
    const titre = l.match(/^#{1,4}\s+(.*)$/);
    if (puce) blocs.push({ type: "puce", segments: segments(puce[1]!) });
    else if (num) blocs.push({ type: "puce", segments: segments(num[2]!), numero: num[1] });
    else if (titre) blocs.push({ type: "titre", segments: segments(titre[1]!) });
    else if (l.trim()) blocs.push({ type: "paragraphe", segments: segments(l) });
  }
  return blocs;
}
