// Actions de TRIX : types et libellés (les données viennent de l'API).
export interface ActionTrix {
  id: string;
  requested_by: string;
  tool: string;
  space_id: string;
  summary: string;
  reason: string;
  payload: Record<string, unknown>;
  level: "petit" | "moyen" | "grand" | "interdit";
  level_reasons: string[];
  status: string;
  recipients: string[];
  external_trigger: boolean;
  execute_after: string | null;
  expires_at: string | null;
  decided_by: string | null;
  decided_at: string | null;
  decision_comment: string | null;
  executed_at: string | null;
  error: string | null;
  created_at: string;
}

export const STATUTS: Record<string, { libelle: string; classe: string }> = {
  prete: { libelle: "Prête", classe: "" },
  programmee: { libelle: "Programmée", classe: "alerte" },
  en_attente: { libelle: "En attente", classe: "alerte" },
  approuvee: { libelle: "Approuvée", classe: "succes" },
  en_cours: { libelle: "En cours", classe: "" },
  a_reessayer: { libelle: "À réessayer", classe: "alerte" },
  executee: { libelle: "Exécutée", classe: "succes" },
  echec: { libelle: "Échec", classe: "danger" },
  refusee: { libelle: "Refusée", classe: "danger" },
  annulee: { libelle: "Annulée", classe: "neutre" },
  expiree: { libelle: "Expirée", classe: "neutre" },
  bloquee: { libelle: "Bloquée", classe: "danger" },
};

export const NIVEAUX: Record<string, string> = {
  petit: "Petit",
  moyen: "Moyen",
  grand: "Grand",
  interdit: "Interdit",
};

/** Nom lisible d'un outil (« GMAIL_SEND_EMAIL » → « Gmail · envoyer un e-mail »). */
const OUTILS: Record<string, string> = {
  GMAIL_SEND_EMAIL: "Gmail · envoyer un e-mail",
  GMAIL_REPLY_TO_THREAD: "Gmail · répondre",
  GMAIL_CREATE_EMAIL_DRAFT: "Gmail · préparer un brouillon",
  GMAIL_FETCH_EMAILS: "Gmail · lire les mails",
  GMAIL_FETCH_MESSAGE_BY_THREAD_ID: "Gmail · lire une conversation",
  GMAIL_FORWARD_MESSAGE: "Gmail · transférer",
  GOOGLECALENDAR_CREATE_EVENT: "Agenda · créer un rendez-vous",
  GOOGLECALENDAR_EVENTS_LIST: "Agenda · consulter",
  GOOGLECALENDAR_FIND_FREE_SLOTS: "Agenda · créneaux libres",
  GOOGLEDRIVE_FIND_FILE: "Drive · chercher",
  GOOGLEDRIVE_CREATE_PERMISSION: "Drive · partager un fichier",
  GOOGLEDOCS_GET_DOCUMENT_PLAINTEXT: "Docs · lire",
  GOOGLEDOCS_CREATE_DOCUMENT_MARKDOWN: "Docs · créer",
  GOOGLESHEETS_BATCH_GET: "Sheets · lire",
};
export function nomOutil(outil: string): string {
  if (OUTILS[outil]) return OUTILS[outil]!;
  const [boite, ...reste] = outil.split("_");
  return `${boite!.charAt(0)}${boite!.slice(1).toLowerCase()} · ${reste.join(" ").toLowerCase()}`;
}

/** Texte principal d'un envoi (objet et corps), pour que l'approbateur voie ce qui partira. */
export function apercu(payload: Record<string, unknown>): { objet?: string; corps?: string } {
  const texte = (v: unknown) => (typeof v === "string" ? v : undefined);
  return {
    objet: texte(payload.subject) ?? texte(payload.summary) ?? texte(payload.title),
    corps:
      texte(payload.body) ??
      texte(payload.message_body) ??
      texte(payload.description) ??
      texte(payload.markdown_text),
  };
}
