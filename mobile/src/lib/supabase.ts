import "react-native-url-polyfill/auto";

import { createClient } from "@supabase/supabase-js";
import * as SecureStore from "expo-secure-store";
import { Platform } from "react-native";

/**
 * La session (jetons de connexion) est rangée dans le TROUSSEAU CHIFFRÉ du téléphone
 * (Keychain iOS, Keystore Android), jamais dans un stockage en clair. Certaines versions d'iOS
 * refusent les valeurs de plus de ~2 Ko : la valeur est donc découpée en morceaux.
 * Sur le web (aperçu de développement uniquement), le stockage du navigateur est utilisé.
 */
const MORCEAU = 1800;

const coffre = {
  async getItem(cle: string): Promise<string | null> {
    if (Platform.OS === "web") return globalThis.localStorage?.getItem(cle) ?? null;
    const nombre = Number((await SecureStore.getItemAsync(`${cle}.n`)) ?? "0");
    if (!nombre) return null;
    const morceaux = await Promise.all(
      Array.from({ length: nombre }, (_, i) => SecureStore.getItemAsync(`${cle}.${i}`)),
    );
    return morceaux.some((m) => m === null) ? null : morceaux.join("");
  },
  async setItem(cle: string, valeur: string): Promise<void> {
    if (Platform.OS === "web") return void globalThis.localStorage?.setItem(cle, valeur);
    await this.removeItem(cle);
    const morceaux = valeur.match(new RegExp(`.{1,${MORCEAU}}`, "gs")) ?? [];
    await Promise.all(morceaux.map((m, i) => SecureStore.setItemAsync(`${cle}.${i}`, m)));
    await SecureStore.setItemAsync(`${cle}.n`, String(morceaux.length));
  },
  async removeItem(cle: string): Promise<void> {
    if (Platform.OS === "web") return void globalThis.localStorage?.removeItem(cle);
    const nombre = Number((await SecureStore.getItemAsync(`${cle}.n`)) ?? "0");
    await Promise.all(Array.from({ length: nombre }, (_, i) => SecureStore.deleteItemAsync(`${cle}.${i}`)));
    await SecureStore.deleteItemAsync(`${cle}.n`);
  },
};

// Clé « publishable » uniquement (publique par nature) : la protection des données repose sur
// les règles RLS de la base et sur le serveur TRIX.
export const supabase = createClient(
  process.env.EXPO_PUBLIC_SUPABASE_URL!,
  process.env.EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
  {
    auth: {
      storage: coffre,
      storageKey: "trix.session",
      persistSession: true,
      autoRefreshToken: true,
      detectSessionInUrl: false,
    },
  },
);
