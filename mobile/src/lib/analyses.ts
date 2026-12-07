// Analyses des ventes : types (données calculées par la base) et constats automatiques.
import { gnfCompact } from "./format";

export interface Analyses {
  kpis: {
    pipeline_ouvert: number;
    pondere: number;
    nb_ouvertes: number;
    gagne_mois: number;
    gagne_mois_precedent: number;
    nb_gagnees_mois: number;
    taux_conversion: number | null;
    panier_moyen: number | null;
    cycle_moyen_jours: number | null;
    nouvelles_30j: number;
    nouvelles_30j_precedent: number;
    relance_jours: number;
  };
  entonnoir: { etape: string; nom: string; probabilite: number; gagne: boolean; perdu: boolean; nombre: number; montant: number }[];
  gagne_par_mois: { mois: string; montant: number; nombre: number }[];
  creees_par_semaine: { semaine: string; nombre: number; montant: number }[];
  previsions: { mois: string; montant: number; pondere: number }[];
  sans_date: { nombre: number; montant: number };
  par_produit: { produit: string; nom: string; montant: number; nombre: number }[];
  top: { id: string; titre: string; etape: string; montant: number; probabilite: number; entreprise: string | null; jours_sans_suivi: number }[];
  a_relancer: { id: string; titre: string; montant: number; entreprise: string | null; jours: number }[];
  equipe: { nom: string; ouvert: number; gagne_trimestre: number; nombre: number }[] | null;
}

export interface Constat {
  genre: "positif" | "alerte" | "info";
  titre: string;
  texte: string;
}

/** Constats déterministes tirés des chiffres (aucune invention : chaque phrase cite une donnée). */
export function constats(a: Analyses): Constat[] {
  const k = a.kpis;
  const liste: Constat[] = [];
  if (k.gagne_mois || k.gagne_mois_precedent) {
    const evo = k.gagne_mois_precedent ? Math.round(((k.gagne_mois - k.gagne_mois_precedent) / k.gagne_mois_precedent) * 100) : null;
    liste.push({
      genre: evo === null || evo >= 0 ? "positif" : "alerte",
      titre: "Chiffre gagné ce mois",
      texte: `${gnfCompact(k.gagne_mois)}${evo === null ? "" : ` (${evo >= 0 ? "+" : ""}${evo} % par rapport au mois dernier)`}.`,
    });
  }
  if (a.a_relancer.length) {
    const enJeu = a.a_relancer.reduce((s, o) => s + o.montant, 0);
    liste.push({
      genre: "alerte",
      titre: "Opportunités à relancer",
      texte: `${a.a_relancer.length} opportunité(s) sans suivi depuis plus de ${k.relance_jours} jours : ${gnfCompact(enJeu)} en jeu.`,
    });
  }
  const ouvertes = a.entonnoir.filter((e) => !e.gagne && !e.perdu && e.montant > 0);
  const totalOuvert = ouvertes.reduce((s, e) => s + e.montant, 0);
  const goulet = [...ouvertes].sort((x, y) => y.montant - x.montant)[0];
  if (goulet && totalOuvert && goulet.montant / totalOuvert >= 0.45 && ouvertes.length > 1) {
    liste.push({
      genre: "info",
      titre: "Étape qui concentre le pipeline",
      texte: `« ${goulet.nom} » porte ${Math.round((goulet.montant / totalOuvert) * 100)} % du montant ouvert : c'est là que se joue la suite.`,
    });
  }
  const premier = a.top[0];
  if (premier && k.pipeline_ouvert && premier.montant / k.pipeline_ouvert >= 0.4 && a.top.length > 1) {
    liste.push({
      genre: "alerte",
      titre: "Dépendance à une affaire",
      texte: `« ${premier.titre} » pèse ${Math.round((premier.montant / k.pipeline_ouvert) * 100)} % du pipeline ouvert.`,
    });
  }
  if (k.taux_conversion !== null) {
    liste.push({
      genre: k.taux_conversion >= 30 ? "positif" : "info",
      titre: "Taux de conversion (90 jours)",
      texte: `${k.taux_conversion} % des affaires conclues ont été gagnées.`,
    });
  }
  if (a.sans_date.nombre) {
    liste.push({
      genre: "info",
      titre: "Prévisions incomplètes",
      texte: `${a.sans_date.nombre} opportunité(s) sans date de clôture prévue (${gnfCompact(a.sans_date.montant)}) : ajoutez-la pour fiabiliser la prévision.`,
    });
  }
  if (k.nouvelles_30j || k.nouvelles_30j_precedent) {
    liste.push({
      genre: k.nouvelles_30j >= k.nouvelles_30j_precedent ? "positif" : "alerte",
      titre: "Nouvelles opportunités (30 jours)",
      texte: `${k.nouvelles_30j} contre ${k.nouvelles_30j_precedent} les 30 jours précédents.`,
    });
  }
  return liste.slice(0, 5);
}
