import { Notification03Icon, Tick02Icon } from "@hugeicons/core-free-icons";
import { router } from "expo-router";
import { useCallback, useEffect, useState } from "react";
import { FlatList, RefreshControl, StyleSheet, Text, View } from "react-native";
import { SafeAreaView } from "react-native-safe-area-context";

import { Apparition, Bouton, EtatVide, Pastille, Pressoir, Squelette } from "@/components/ui";
import { api, json } from "@/lib/api";
import { ilYa } from "@/lib/format";
import { useSession } from "@/lib/session";
import { C } from "@/lib/theme";

interface Notif {
  id: string;
  level: "info" | "a_valider" | "urgent" | "erreur";
  title: string;
  body: string;
  action_id: string | null;
  created_at: string;
  read_at: string | null;
}
const NIVEAUX = {
  info: ["Info", "info"],
  a_valider: ["À valider", "alerte"],
  urgent: ["Urgent", "danger"],
  erreur: ["Erreur", "danger"],
} as const;

export default function Notifications() {
  const { actualiser } = useSession();
  const [liste, setListe] = useState<Notif[] | null>(null);
  const charger = useCallback(async () => setListe(await api<Notif[]>("/notifications?limite=100").catch(() => [])), []);
  useEffect(() => {
    charger();
  }, [charger]);
  const nonLues = (liste ?? []).filter((n) => !n.read_at).length;

  async function lire(n: Notif) {
    if (!n.read_at) {
      setListe((l) => l!.map((x) => (x.id === n.id ? { ...x, read_at: new Date().toISOString() } : x)));
      await api(`/notifications/${n.id}/lue`, json({})).catch(() => null);
      actualiser();
    }
    if (n.level === "a_valider" && n.action_id) router.push("/approbations");
  }

  async function toutLire() {
    await api("/notifications/tout-lire", json({})).catch(() => null);
    const t = new Date().toISOString();
    setListe((l) => l!.map((x) => ({ ...x, read_at: x.read_at ?? t })));
    actualiser();
  }

  return (
    <SafeAreaView style={{ flex: 1 }} edges={["top"]}>
      <View style={st.tete}>
        <View style={{ flex: 1 }}>
          <Text style={st.titre}>Alertes</Text>
          <Text style={{ color: C.texteDiscret }}>{nonLues} non lue(s)</Text>
        </View>
        <Bouton titre="Tout lire" genre="secondaire" icone={Tick02Icon} onPress={toutLire} desactive={!nonLues} petit />
      </View>
      {!liste ? (
        <View style={{ padding: 16, gap: 10 }}>{[1, 2, 3, 4].map((i) => <Squelette key={i} hauteur={74} />)}</View>
      ) : (
        <FlatList
          data={liste}
          keyExtractor={(n) => n.id}
          contentContainerStyle={{ padding: 16, gap: 10, flexGrow: 1 }}
          refreshControl={<RefreshControl refreshing={false} onRefresh={charger} tintColor={C.bleu700} />}
          ListEmptyComponent={<EtatVide icone={Notification03Icon} titre="Aucune alerte" texte="TRIX vous préviendra ici : décisions à prendre, résumé du matin, mails importants." />}
          renderItem={({ item: n, index }) => (
            <Apparition delai={Math.min(index, 10) * 40}>
              <Pressoir onPress={() => lire(n)} style={[st.carte, !n.read_at && st.nonLue]}>
                <View style={[st.point, !n.read_at && { backgroundColor: C.bleu700 }]} />
                <View style={{ flex: 1 }}>
                  <View style={{ flexDirection: "row", justifyContent: "space-between", gap: 8 }}>
                    <Text style={st.notifTitre}>{n.title}</Text>
                    <Pastille texte={NIVEAUX[n.level][0]} genre={NIVEAUX[n.level][1]} />
                  </View>
                  {!!n.body && <Text style={st.corps}>{n.body}</Text>}
                  <Text style={st.quand}>{ilYa(n.created_at)}</Text>
                </View>
              </Pressoir>
            </Apparition>
          )}
        />
      )}
    </SafeAreaView>
  );
}

const st = StyleSheet.create({
  tete: { flexDirection: "row", alignItems: "center", paddingHorizontal: 16, paddingTop: 10, gap: 10 },
  titre: { fontSize: 24, fontWeight: "800", color: C.texte },
  carte: { flexDirection: "row", gap: 12, padding: 14, borderRadius: 16, borderWidth: 1, borderColor: C.bordure, backgroundColor: "#fff" },
  nonLue: { backgroundColor: C.bleu50, borderColor: C.bordureBleue },
  point: { width: 9, height: 9, borderRadius: 5, marginTop: 6 },
  notifTitre: { flex: 1, fontWeight: "700", color: C.texte },
  corps: { marginTop: 6, color: C.texteDoux },
  quand: { marginTop: 6, fontSize: 12, color: C.texteDiscret },
});
