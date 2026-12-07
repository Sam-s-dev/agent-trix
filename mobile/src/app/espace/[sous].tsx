// Un sous-espace : l'écran correspondant s'il existe, sinon une page « bientôt » honnête.
import { ArrowLeft01Icon, Clock01Icon } from "@hugeicons/core-free-icons";
import { router, useLocalSearchParams } from "expo-router";
import { type ComponentType, useEffect } from "react";
import { StyleSheet, Text, View } from "react-native";
import { SafeAreaView } from "react-native-safe-area-context";

import { EtatVide, Icone, Pressoir, Squelette } from "@/components/ui";
import { ActiviteTrix, Catalogue, Connexions, Journal, Memoire, Membres, Modeles, ReglagesTrix } from "@/ecrans/Administration";
import { Approbations } from "@/ecrans/Approbations";
import { Contacts, Entreprises, Opportunites } from "@/ecrans/Crm";
import { TableauVentes } from "@/ecrans/TableauVentes";
import { useSession } from "@/lib/session";
import { C } from "@/lib/theme";

type Droits = { peutEcrire: boolean; peutGerer: boolean };
const ECRANS: Record<string, ComponentType<Droits>> = {
  crm_tableau_de_bord: TableauVentes,
  pro_prospects: (d) => <Contacts {...d} cycle="prospect" />,
  crm_contacts: Contacts,
  crm_entreprises: Entreprises,
  crm_opportunites: Opportunites,
  crm_catalogue: Catalogue,
  app_en_attente: () => <Approbations mode="attente" />,
  app_mes_decisions: () => <Approbations mode="decisions" />,
  app_historique: () => <Approbations mode="historique" />,
  app_expirees: () => <Approbations mode="expirees" />,
  noj_activite_trix: ActiviteTrix,
  tdb_activite_trix: ActiviteTrix,
  noj_journal_audit: Journal,
  noj_preferences: Memoire,
  doc_modeles: Modeles,
  adm_membres: Membres,
  adm_connexions: Connexions,
  adm_reglages_trix: ReglagesTrix,
};

export default function PageSousEspace() {
  const { sous } = useLocalSearchParams<{ sous: string }>();
  const { navigation, pret, charger } = useSession();
  // Ouverture directe (lien, rechargement) : la session est rechargée avant d'afficher.
  useEffect(() => {
    if (!pret) charger().catch(() => router.replace("/connexion"));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);
  if (!pret) return <View style={{ flex: 1, padding: 16, paddingTop: 60, gap: 12 }}>{[1, 2, 3].map((i) => <Squelette key={i} hauteur={110} />)}</View>;
  const espace = navigation.find((e) => e.sous_espaces.some((s) => s.id === sous));
  const sousEspace = espace?.sous_espaces.find((s) => s.id === sous);
  const Ecran = sousEspace ? ECRANS[sousEspace.id] : undefined;

  return (
    <SafeAreaView style={{ flex: 1, backgroundColor: C.surface }} edges={["top"]}>
      <View style={st.entete}>
        <Pressoir onPress={() => (router.canGoBack() ? router.back() : router.replace("/plus"))} style={st.retour}>
          <Icone icone={ArrowLeft01Icon} couleur={C.texte} />
        </Pressoir>
        <View style={{ flex: 1 }}>
          {espace && <Text style={st.fil}>{espace.nom}</Text>}
          <Text style={st.titre} numberOfLines={1}>{sousEspace?.nom ?? "Espace introuvable"}</Text>
        </View>
      </View>
      {!sousEspace ? (
        <EtatVide icone={Clock01Icon} titre="Espace introuvable" texte="Cet espace n'existe pas ou n'est pas accessible avec votre rôle." />
      ) : Ecran ? (
        <View style={{ flex: 1 }}>
          <Ecran peutEcrire={sousEspace.acces === "limite" || sousEspace.acces === "total"} peutGerer={sousEspace.acces === "total"} />
        </View>
      ) : (
        <EtatVide icone={Clock01Icon} titre={sousEspace.nom} texte="Cet écran arrive dans une prochaine étape." />
      )}
    </SafeAreaView>
  );
}

const st = StyleSheet.create({
  entete: { flexDirection: "row", alignItems: "center", gap: 10, paddingHorizontal: 12, paddingVertical: 10, backgroundColor: "#fff", borderBottomWidth: 1, borderBottomColor: C.bordure },
  retour: { width: 40, height: 40, borderRadius: 12, borderWidth: 1, borderColor: C.bordure, alignItems: "center", justifyContent: "center", backgroundColor: "#fff" },
  fil: { fontSize: 12, color: C.texteDiscret },
  titre: { fontSize: 18, fontWeight: "800", color: C.texte },
});
