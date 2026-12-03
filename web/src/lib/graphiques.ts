// Outils communs des graphiques (SVG maison : aucune bibliothèque ni site extérieur).
import { onBeforeUnmount, onMounted, type Ref, ref } from "vue";

/** Palette catégorielle validée (daltonisme : contrôles passés) — ordre fixe, jamais recyclé. */
export const SERIES = ["#1d4ed8", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647"];

/** Couleurs d'état (réservées aux états, toujours accompagnées d'un libellé). */
export const ETATS = { succes: "#16a34a", alerte: "#d97706", danger: "#dc2626" };

/** Largeur réelle d'un conteneur, mise à jour quand il change de taille. */
export function useLargeur(el: Ref<HTMLElement | null>, defaut = 600) {
  const largeur = ref(defaut);
  let obs: ResizeObserver | undefined;
  onMounted(() => {
    if (!el.value) return;
    largeur.value = el.value.clientWidth || defaut;
    obs = new ResizeObserver(([e]) => (largeur.value = Math.max(120, e!.contentRect.width)));
    obs.observe(el.value);
  });
  onBeforeUnmount(() => obs?.disconnect());
  return largeur;
}

/** Graduation « ronde » de l'axe des valeurs (0, 25 M, 50 M…). */
export function graduations(max: number, nombre = 4): number[] {
  if (max <= 0) return [0];
  const brut = max / nombre;
  const puissance = 10 ** Math.floor(Math.log10(brut));
  const pas = [1, 2, 2.5, 5, 10].map((m) => m * puissance).find((p) => p >= brut) ?? brut;
  return Array.from({ length: Math.ceil(max / pas) + 1 }, (_, i) => i * pas);
}

const moisCourt = new Intl.DateTimeFormat("fr-FR", { month: "short" });
const moisLong = new Intl.DateTimeFormat("fr-FR", { month: "long", year: "numeric" });
export const libelleMois = (iso: string, long = false) =>
  (long ? moisLong : moisCourt).format(new Date(`${iso}-01T12:00:00`)).replace(".", "");
export const libelleJour = (iso: string) =>
  new Intl.DateTimeFormat("fr-FR", { day: "numeric", month: "short" }).format(new Date(`${iso}T12:00:00`));

/** Courbe lissée (Catmull-Rom → Bézier) passant par les points. */
export function courbe(points: [number, number][]): string {
  if (points.length < 2) return points.length ? `M${points[0]![0]},${points[0]![1]}` : "";
  let d = `M${points[0]![0]},${points[0]![1]}`;
  for (let i = 0; i < points.length - 1; i++) {
    const p0 = points[i - 1] ?? points[i]!;
    const p1 = points[i]!;
    const p2 = points[i + 1]!;
    const p3 = points[i + 2] ?? p2;
    const t = 0.18;
    d += ` C${p1[0] + (p2[0] - p0[0]) * t},${p1[1] + (p2[1] - p0[1]) * t} ${p2[0] - (p3[0] - p1[0]) * t},${p2[1] - (p3[1] - p1[1]) * t} ${p2[0]},${p2[1]}`;
  }
  return d;
}
