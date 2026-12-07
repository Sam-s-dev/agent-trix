// État partagé : profil, menu (espaces autorisés) et compteurs. Tout vient du serveur TRIX.
import { createContext, type ReactNode, useCallback, useContext, useEffect, useRef, useState } from "react";

import { api, type Espace, type Profil, type TableauDeBord } from "./api";
import { supabase } from "./supabase";

interface Etat {
  profil: Profil | null;
  navigation: Espace[];
  tableau: TableauDeBord | null;
  pret: boolean;
  charger: () => Promise<void>;
  actualiser: () => Promise<void>;
  deconnexion: () => Promise<void>;
}

const Contexte = createContext<Etat | null>(null);

export function FournisseurSession({ children }: { children: ReactNode }) {
  const [profil, setProfil] = useState<Profil | null>(null);
  const [navigation, setNavigation] = useState<Espace[]>([]);
  const [tableau, setTableau] = useState<TableauDeBord | null>(null);
  const [pret, setPret] = useState(false);
  const minuterie = useRef<ReturnType<typeof setInterval> | undefined>(undefined);

  const actualiser = useCallback(async () => {
    try {
      setTableau(await api<TableauDeBord>("/moi/tableau-de-bord"));
    } catch {
      /* on garde les derniers chiffres */
    }
  }, []);

  const charger = useCallback(async () => {
    const [p, n, t] = await Promise.all([
      api<Profil>("/moi"),
      api<Espace[]>("/moi/navigation"),
      api<TableauDeBord>("/moi/tableau-de-bord"),
    ]);
    setProfil(p);
    setNavigation(n);
    setTableau(t);
    setPret(true);
    clearInterval(minuterie.current);
    minuterie.current = setInterval(actualiser, 60_000);
  }, [actualiser]);

  const deconnexion = useCallback(async () => {
    clearInterval(minuterie.current);
    setProfil(null);
    setNavigation([]);
    setTableau(null);
    setPret(false);
    await supabase.auth.signOut();
  }, []);

  useEffect(() => () => clearInterval(minuterie.current), []);

  return (
    <Contexte.Provider value={{ profil, navigation, tableau, pret, charger, actualiser, deconnexion }}>
      {children}
    </Contexte.Provider>
  );
}

export function useSession(): Etat {
  const c = useContext(Contexte);
  if (!c) throw new Error("useSession hors du fournisseur");
  return c;
}

/** La session est-elle complète (double vérification faite si elle est exigée) ? */
export async function sessionComplete(): Promise<boolean> {
  const { data } = await supabase.auth.getSession();
  if (!data.session) return false;
  const { data: niveau } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
  return !(niveau?.nextLevel === "aal2" && niveau.currentLevel !== "aal2");
}
