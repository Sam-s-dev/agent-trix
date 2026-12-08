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
      // Un envoi de fichier (FormData) fixe lui-même son en-tête.
      ...(options.body instanceof FormData ? {} : { "Content-Type": "application/json" }),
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

/** Fichier (ex. PDF d'une facture) produit par le serveur, avec le jeton du membre. */
export async function apiFichier(chemin: string): Promise<Blob> {
  const { data } = await supabase.auth.getSession();
  const jeton = data.session?.access_token;
  const reponse = await fetch(`${import.meta.env.VITE_API_URL}${chemin}`, {
    headers: jeton ? { Authorization: `Bearer ${jeton}` } : {},
  });
  if (!reponse.ok) throw new ErreurApi(reponse.status, "Fichier indisponible.");
  return reponse.blob();
}

export type Acces ="lecture" | "limite" | "total" | "aucun";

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

export interface EtapePipeline {
  etape: string;
  nom: string;
  nombre: number;
  montant_gnf: number;
  montant_pondere_gnf: number;
}

export interface TableauDeBord {
  approbations_a_decider: number;
  notifications_non_lues: number;
  connexions_a_reparer: number;
  trix_en_pause: boolean;
  mes_actions_7_jours: Record<string, number>;
  pipeline: EtapePipeline[] | null;
  badges: Record<string, number>;
}

export interface Profil {
  id: string;
  email: string;
  full_name: string;
  role: { id: string; name: string; mfa_required: boolean };
}
