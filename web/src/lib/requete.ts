// Exécute une opération et affiche le résultat (succès ou erreur claire) sans faire planter l'écran.
import { ErreurApi } from "./api";
import { toast } from "./toasts";

export async function essayer<T>(operation: () => Promise<T>, succes?: string): Promise<T | null> {
  try {
    const resultat = await operation();
    if (succes) toast(succes);
    return resultat;
  } catch (e) {
    toast(e instanceof ErreurApi ? e.message : "Une erreur est survenue. Réessayez.", "erreur", 6000);
    return null;
  }
}

export const json = (corps: unknown, methode = "POST"): RequestInit => ({
  method: methode,
  body: JSON.stringify(corps),
});
