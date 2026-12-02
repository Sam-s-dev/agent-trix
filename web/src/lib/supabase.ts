import { createClient } from "@supabase/supabase-js";

// Clé « publishable » uniquement : elle est publique par nature. Toute protection des données
// repose sur les règles RLS de la base et sur le serveur TRIX, jamais sur le navigateur.
export const supabase = createClient(
  import.meta.env.VITE_SUPABASE_URL,
  import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY,
  { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: false } },
);
