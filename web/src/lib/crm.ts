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
