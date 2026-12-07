// Charte graphique n° 1 (blanc et bleu), identique au web.
export const C = {
  blanc: "#FFFFFF",
  surface: "#F7F9FC",
  surfaceBleue: "#F3F7FF",
  texte: "#0F172A",
  texteDoux: "#475569",
  texteDiscret: "#64748B",
  bleu50: "#EFF6FF",
  bleu100: "#DBEAFE",
  bleu200: "#BFDBFE",
  bleu300: "#93C5FD",
  bleu400: "#60A5FA",
  bleu500: "#3B82F6",
  bleu600: "#2563EB",
  bleu700: "#1D4ED8",
  bleu800: "#1E40AF",
  ciel: "#38BDF8",
  bordure: "#E2E8F0",
  bordureBleue: "#D6E4FF",
  succes: "#16A34A",
  succesFond: "#F0FDF4",
  alerte: "#D97706",
  alerteFond: "#FFFBEB",
  danger: "#DC2626",
  dangerFond: "#FEF2F2",
};

export const DEGRADE = [C.bleu700, C.bleu500, C.ciel] as const;

/** Palette catégorielle validée pour le daltonisme (même ordre que le web). */
export const SERIES = ["#1d4ed8", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647"];

export const OMBRE = {
  shadowColor: "#0F172A",
  shadowOpacity: 0.07,
  shadowRadius: 16,
  shadowOffset: { width: 0, height: 6 },
  elevation: 3,
};
