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
  let reponse: Response;
  try {
    reponse = await fetch(`${process.env.EXPO_PUBLIC_API_URL}${chemin}`, {
      ...options,
      headers: {
        "Content-Type": "application/json",
        ...(jeton ? { Authorization: `Bearer ${jeton}` } : {}),
        ...options.headers,
      },
    });
  } catch {
    throw new ErreurApi(0, "Serveur TRIX injoignable. Vérifiez la connexion.");
  }
  if (!reponse.ok) {
    let message = "Une erreur est survenue. Réessayez.";
    try {
      const corps = await reponse.json();
      if (typeof corps.detail === "string") message = corps.detail;
    } catch {
      /* corps illisible */
    }
    throw new ErreurApi(reponse.status, message);
  }
  return reponse.json() as Promise<T>;
}

export const json = (corps: unknown, methode = "POST"): RequestInit => ({
  method: methode,
  body: JSON.stringify(corps),
});

export type Acces = "lecture" | "limite" | "total" | "aucun";
export interface SousEspace {
  id: string;
  nom: string;
  acces: Acces;
}
export interface Espace {
  id: string;
  nom: string;
  icone: string;
  acces: Acces;
  sous_espaces: SousEspace[];
}
export interface Profil {
  id: string;
  email: string;
  full_name: string;
  role: { id: string; name: string; mfa_required: boolean };
}
export interface TableauDeBord {
  approbations_a_decider: number;
  notifications_non_lues: number;
  connexions_a_reparer: number;
  trix_en_pause: boolean;
  mes_actions_7_jours: Record<string, number>;
  badges: Record<string, number>;
}
