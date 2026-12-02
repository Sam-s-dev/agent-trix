import { supabase } from "./supabase";

export class ErreurApi extends Error {
  constructor(
    public statut: number,
    message: string,
  ) {
    super(message);
  }
}

/** Appel au serveur TRIX avec le jeton du membre connecté (TRIX hérite de ses droits). */
export async function api<T>(chemin: string, options: RequestInit = {}): Promise<T> {
  const { data } = await supabase.auth.getSession();
  const jeton = data.session?.access_token;
  const reponse = await fetch(`${import.meta.env.VITE_API_URL}${chemin}`, {
    ...options,
    headers: {
      "Content-Type": "application/json",
      ...(jeton ? { Authorization: `Bearer ${jeton}` } : {}),
      ...options.headers,
    },
  });
  if (!reponse.ok) {
    let message = "Une erreur est survenue. Réessayez.";
    try {
      const corps = await reponse.json();
      if (typeof corps.detail === "string") message = corps.detail;
    } catch {
      /* réponse sans corps lisible */
    }
    throw new ErreurApi(reponse.status, message);
  }
  return reponse.json() as Promise<T>;
}

export interface Profil {
  id: string;
  email: string;
  full_name: string;
  role: { id: string; name: string; mfa_required: boolean };
}
