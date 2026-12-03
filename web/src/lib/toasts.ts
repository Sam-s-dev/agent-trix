// Petits messages de confirmation (en bas à droite), qui disparaissent seuls.
import { reactive } from "vue";

export type GenreToast = "succes" | "erreur" | "info" | "trix";
export const toasts = reactive<{ id: number; genre: GenreToast; texte: string }[]>([]);
let compteur = 0;

export function toast(texte: string, genre: GenreToast = "succes", duree = 4200) {
  const id = ++compteur;
  toasts.push({ id, genre, texte });
  window.setTimeout(() => {
    const i = toasts.findIndex((t) => t.id === id);
    if (i >= 0) toasts.splice(i, 1);
  }, duree);
}

/** Directive v-reflet : la lueur des cartes « vivantes » suit la souris. */
export const reflet = {
  mounted(el: HTMLElement) {
    el.addEventListener("pointermove", (e: PointerEvent) => {
      const r = el.getBoundingClientRect();
      el.style.setProperty("--mx", `${e.clientX - r.left}px`);
      el.style.setProperty("--my", `${e.clientY - r.top}px`);
    });
  },
};
