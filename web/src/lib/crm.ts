// Types et libellés du CRM (les données viennent toutes de l'API).
export interface Entreprise {
  id: string;
  name: string;
  sector: string;
  city: string;
  phone: string | null;
  email: string | null;
  website: string | null;
  notes: string;
  owner_id: string;
  created_at: string;
}

export interface Contact {
  id: string;
  company_id: string | null;
  full_name: string;
  job_title: string;
  email: string | null;
  phone: string | null;
  city: string;
  lifecycle_stage: "prospect" | "client" | "ancien_client";
  consent: "inconnu" | "oui" | "non";
  consent_source: string | null;
  notes: string;
  owner_id: string;
  created_at: string;
}

export interface Opportunite {
  id: string;
  title: string;
  company_id: string | null;
  contact_id: string | null;
  product_id: string;
  stage_id: string;
  amount_gnf: number;
  probability: number | null;
  expected_close_date: string | null;
  updated_at: string;
}

export interface Produit {
  id: string;
  name: string;
  position: number;
  archived_at: string | null;
}

export interface Echeance {
  libelle: string;
  montant_gnf: number;
}

export type TypeAcompte = "aucun" | "pourcentage" | "montant";

export interface Formule {
  id: string;
  product_id: string;
  name: string;
  public_cible: "tous" | "entreprise" | "particulier";
  prix_gnf: number;
  periodicite: "unique" | "mois" | "an";
  contenu: string[];
  recommandee: boolean;
  acompte_type: TypeAcompte;
  acompte_valeur: number;
  acompte_moment: string;
  solde_mois: number;
  position: number;
  archived_at: string | null;
  echeancier: Echeance[];
}

export interface Objection {
  objection: string;
  reponse: string;
}

export interface FicheProduit extends Produit {
  code: string | null;
  statut: "disponible" | "en_lancement";
  resume: string;
  clients: string;
  probleme: string;
  avantages: string[];
  distinction: string;
  hors_ligne: "total" | "partiel" | "non" | "a_verifier";
  objections: Objection[];
  mise_en_place: string;
  a_venir: string[];
  references_clients: string;
  references_autorisees: boolean;
  facture_libelle_client: string;
  formules: Formule[];
}

export const PERIODES: Record<Formule["periodicite"], string> = { unique: "en une fois", mois: "par mois", an: "par an" };
export const PUBLICS: Record<Formule["public_cible"], string> = { tous: "Tous", entreprise: "Entreprises", particulier: "Particuliers" };
export const HORS_LIGNE: Record<FicheProduit["hors_ligne"], string> = {
  total: "100 % hors ligne",
  partiel: "En partie hors ligne",
  non: "Connexion nécessaire",
  a_verifier: "Hors ligne : à vérifier",
};

export interface Etape {
  id: string;
  name: string;
  position: number;
  default_probability: number;
  is_won: boolean;
  is_lost: boolean;
}

export const CYCLES = { prospect: "Prospect", client: "Client", ancien_client: "Ancien client" };
export const CONSENTEMENTS = { inconnu: "À demander", oui: "Accepté", non: "Refusé" };
export const classeConsentement = { inconnu: "neutre", oui: "succes", non: "danger" } as const;

/** Champs vides retirés : l'API ne reçoit que ce qui a été saisi. */
export function nettoyer<T extends Record<string, unknown>>(objet: T): Partial<T> {
  return Object.fromEntries(
    Object.entries(objet).filter(([, v]) => v !== "" && v !== null && v !== undefined),
  ) as Partial<T>;
}
