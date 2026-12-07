// Tous les espaces autorisés (tirés de la base), le profil et la déconnexion.
import { ArrowDown01Icon, ArrowRight01Icon, Logout01Icon } from "@hugeicons/core-free-icons";
import { router } from "expo-router";
import { useState } from "react";
import { LayoutAnimation, Platform, ScrollView, StyleSheet, Text, UIManager, View } from "react-native";
import { SafeAreaView } from "react-native-safe-area-context";

import { Apparition, Bouton, Carte, Icone, Pressoir } from "@/components/ui";
import { initiales } from "@/lib/format";
import { iconeEspace } from "@/lib/icones";
import { useSession } from "@/lib/session";
import { C } from "@/lib/theme";

if (Platform.OS === "android") UIManager.setLayoutAnimationEnabledExperimental?.(true);

export default function Espaces() {
  const { profil, navigation, tableau, deconnexion } = useSession();
  const [ouverts, setOuverts] = useState<Set<string>>(new Set());

  function basculer(id: string) {
    LayoutAnimation.configureNext(LayoutAnimation.Presets.easeInEaseOut);
    const s = new Set(ouverts);
    if (s.has(id)) s.delete(id);
    else s.add(id);
    setOuverts(s);
  }

  async function quitter() {
    await deconnexion();
    router.replace("/connexion");
  }

  return (
    <SafeAreaView style={{ flex: 1 }} edges={["top"]}>
      <ScrollView contentContainerStyle={{ padding: 16, gap: 12, paddingBottom: 30 }}>
        <Apparition>
          <Carte style={st.profil}>
            <View style={st.avatar}><Text style={st.avatarTexte}>{initiales(profil?.full_name || profil?.email || "?")}</Text></View>
            <View style={{ flex: 1 }}>
              <Text style={st.nom}>{profil?.full_name || profil?.email}</Text>
              <Text style={{ color: C.texteDiscret }}>{profil?.role.name}</Text>
            </View>
          </Carte>
        </Apparition>
        <Text style={st.section}>Espaces de travail</Text>
        {navigation.map((e, i) => {
          const ouvert = ouverts.has(e.id);
          const badge = tableau?.badges[e.id];
          return (
            <Apparition key={e.id} delai={60 + i * 35}>
              <View style={st.bloc}>
                <Pressoir onPress={() => (e.id === "tableau_de_bord" ? router.push("/accueil") : basculer(e.id))} style={st.espace}>
                  <View style={st.icone}><Icone icone={iconeEspace(e.icone)} couleur={C.bleu700} /></View>
                  <Text style={st.espaceNom}>{e.nom}</Text>
                  {!!badge && <Text style={st.badge}>{badge}</Text>}
                  <Icone icone={e.id === "tableau_de_bord" ? ArrowRight01Icon : ArrowDown01Icon} taille={16} couleur={C.texteDiscret} />
                </Pressoir>
                {ouvert &&
                  e.sous_espaces.map((s) => (
                    <Pressoir key={s.id} onPress={() => router.push(`/espace/${s.id}`)} style={st.sous}>
                      <Text style={st.sousNom}>{s.nom}</Text>
                      {s.acces === "lecture" && <Text style={st.lecture}>LECTURE</Text>}
                    </Pressoir>
                  ))}
              </View>
            </Apparition>
          );
        })}
        <View style={{ marginTop: 12 }}>
          <Bouton titre="Se déconnecter" genre="danger" icone={Logout01Icon} onPress={quitter} />
        </View>
      </ScrollView>
    </SafeAreaView>
  );
}

const st = StyleSheet.create({
  profil: { flexDirection: "row", alignItems: "center", gap: 12 },
  avatar: { width: 48, height: 48, borderRadius: 24, backgroundColor: C.bleu50, borderWidth: 1, borderColor: C.bordureBleue, alignItems: "center", justifyContent: "center" },
  avatarTexte: { color: C.bleu700, fontWeight: "800" },
  nom: { fontSize: 17, fontWeight: "800", color: C.texte },
  section: { fontSize: 12, fontWeight: "700", color: C.texteDiscret, letterSpacing: 1, marginTop: 6 },
  bloc: { backgroundColor: "#fff", borderRadius: 16, borderWidth: 1, borderColor: C.bordure, overflow: "hidden" },
  espace: { flexDirection: "row", alignItems: "center", gap: 12, padding: 14 },
  icone: { width: 36, height: 36, borderRadius: 10, backgroundColor: C.bleu50, alignItems: "center", justifyContent: "center" },
  espaceNom: { flex: 1, fontSize: 15, fontWeight: "600", color: C.texte },
  badge: { minWidth: 22, textAlign: "center", backgroundColor: C.bleu700, color: "#fff", borderRadius: 11, fontSize: 12, fontWeight: "700", paddingHorizontal: 6, paddingVertical: 2, overflow: "hidden" },
  sous: { flexDirection: "row", alignItems: "center", paddingVertical: 12, paddingLeft: 62, paddingRight: 14, borderTopWidth: 1, borderTopColor: C.bordure },
  sousNom: { flex: 1, color: C.texteDoux },
  lecture: { fontSize: 10, fontWeight: "700", color: C.texteDiscret },
});
