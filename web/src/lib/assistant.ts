// Permet à n'importe quel écran d'ouvrir TRIX avec une demande (ex. « Analyse de TRIX »).
import { reactive } from "vue";

export const assistant = reactive({ demande: null as string | null });

export function demanderATrix(texte: string) {
  assistant.demande = texte;
}
