import { Add01Icon, AiBrain01Icon, Alert02Icon, ArrowLeft01Icon, Clock01Icon, SentIcon } from "@hugeicons/core-free-icons";
import { router, useLocalSearchParams } from "expo-router";
import * as SecureStore from "expo-secure-store";
import { useEffect, useRef, useState } from "react";
import { Animated, Easing, FlatList, KeyboardAvoidingView, Platform, Pressable, StyleSheet, Text, TextInput, View } from "react-native";
import { LinearGradient } from "expo-linear-gradient";
import { SafeAreaView } from "react-native-safe-area-context";

import { Markdown } from "@/components/graphiques";
import { Apparition, Icone, LogoTrix, Pastille, Pressoir } from "@/components/ui";
import { nomOutil, STATUTS } from "@/lib/actions";
import { api, ErreurApi, json } from "@/lib/api";
import { ilYa } from "@/lib/format";
import { useSession } from "@/lib/session";
import { C, DEGRADE } from "@/lib/theme";

interface Conversation {
  id: string;
  title: string;
  updated_at: string;
}
interface ActionCourte {
  id: string;
  outil: string;
  statut: string;
}
interface Message {
  id: string | number;
  role: "membre" | "trix" | "outil";
  content: string;
  tool_name?: string | null;
  suspicious?: boolean;
  actions?: ActionCourte[];
}
const CLE = "trix.conversation";
const SUGGESTIONS = ["Résume mes derniers mails", "Quelles opportunités relancer ?", "Quels produits vendons-nous ?"];

const lire = (cle: string) => (Platform.OS === "web" ? Promise.resolve(globalThis.localStorage?.getItem(cle) ?? null) : SecureStore.getItemAsync(cle));
const ecrire = (cle: string, v: string | null) =>
  Platform.OS === "web" ? (v ? globalThis.localStorage?.setItem(cle, v) : globalThis.localStorage?.removeItem(cle)) : v ? SecureStore.setItemAsync(cle, v) : SecureStore.deleteItemAsync(cle);

function Ecrit() {
  const v = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    const b = Animated.loop(Animated.timing(v, { toValue: 1, duration: 1200, easing: Easing.linear, useNativeDriver: true }));
    b.start();
    return () => b.stop();
  }, [v]);
  return (
    <View style={st.ecrit}>
      {[0, 1, 2].map((i) => (
        <Animated.View
          key={i}
          style={[st.point, { transform: [{ translateY: v.interpolate({ inputRange: [0, 0.2 + i * 0.15, 0.4 + i * 0.15, 1], outputRange: [0, -5, 0, 0] }) }] }]}
        />
      ))}
      <Text style={st.ecritTexte}>TRIX réfléchit…</Text>
    </View>
  );
}

export default function Trix() {
  const { profil, navigation, actualiser } = useSession();
  const { demande } = useLocalSearchParams<{ demande?: string }>();
  const [vue, setVue] = useState<"discussion" | "historique">("discussion");
  const [conversations, setConversations] = useState<Conversation[]>([]);
  const [courante, setCourante] = useState<Conversation | null>(null);
  const [messages, setMessages] = useState<Message[]>([]);
  const [saisie, setSaisie] = useState("");
  const [enCours, setEnCours] = useState(false);
  const [souvenir, setSouvenir] = useState("");
  const liste = useRef<FlatList<Message>>(null);
  const demandeTraitee = useRef<string | null>(null);

  const espace = navigation.some((e) => e.id === "tableau_de_bord") ? "tableau_de_bord" : navigation[0]?.id;

  useEffect(() => {
    lire(CLE).then((id) => {
      if (id) reprendre(id);
    });
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    if (demande && demandeTraitee.current !== demande) {
      demandeTraitee.current = demande;
      envoyer(demande);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [demande]);

  async function reprendre(id: string) {
    try {
      const [msgs, toutes] = await Promise.all([api<Message[]>(`/trix/conversations/${id}/messages`), api<Conversation[]>("/trix/conversations")]);
      const c = toutes.find((x) => x.id === id);
      if (!c) return nouvelle();
      setCourante(c);
      setMessages(msgs);
      setVue("discussion");
      await ecrire(CLE, id);
    } catch {
      nouvelle();
    }
  }

  function nouvelle() {
    setCourante(null);
    setMessages([]);
    setVue("discussion");
    ecrire(CLE, null);
  }

  async function historique() {
    setVue("historique");
    setConversations(await api<Conversation[]>("/trix/conversations").catch(() => []));
  }

  async function envoyer(texte = saisie) {
    texte = texte.trim();
    if (!texte || enCours || !espace) return;
    setSaisie("");
    setEnCours(true);
    setVue("discussion");
    setMessages((m) => [...m, { id: `m${Date.now()}`, role: "membre", content: texte }]);
    try {
      let c = courante;
      if (!c) {
        c = await api<Conversation>("/trix/conversations", json({ espace }));
        setCourante(c);
        await ecrire(CLE, c.id);
      }
      const r = await api<{ reponse: string; actions: ActionCourte[]; alerte_manipulation: boolean; souvenirs: string[] }>(
        `/trix/conversations/${c.id}/messages`,
        json({ texte }),
      );
      setMessages((m) => [...m, { id: `t${Date.now()}`, role: "trix", content: r.reponse, actions: r.actions, suspicious: r.alerte_manipulation }]);
      if (r.souvenirs.length) {
        setSouvenir(`TRIX a retenu : « ${r.souvenirs.join(" · ")} »`);
        setTimeout(() => setSouvenir(""), 6000);
      }
      if (r.actions.length) actualiser();
    } catch (e) {
      setMessages((m) => [...m, { id: `e${Date.now()}`, role: "trix", content: e instanceof ErreurApi ? e.message : "TRIX ne répond pas.", suspicious: true }]);
    } finally {
      setEnCours(false);
    }
  }

  const visibles = messages.filter((m) => m.role !== "outil" || m.tool_name);

  return (
    <SafeAreaView style={{ flex: 1, backgroundColor: "#fff" }} edges={["top"]}>
      <View style={st.entete}>
        {vue === "historique" ? (
          <Pressoir onPress={() => setVue("discussion")} style={st.btnIcone}><Icone icone={ArrowLeft01Icon} /></Pressoir>
        ) : (
          <LogoTrix taille={38} vivant />
        )}
        <View style={{ flex: 1 }}>
          <Text style={st.nom}>{vue === "historique" ? "Vos conversations" : "TRIX"}</Text>
          <Text style={st.sousNom} numberOfLines={1}>{vue === "historique" ? "TRIX se souvient de chacune" : courante?.title ?? "Votre assistant TRILLIONX"}</Text>
        </View>
        <Pressoir onPress={() => router.push("/espace/noj_preferences")} style={st.btnIcone}><Icone icone={AiBrain01Icon} /></Pressoir>
        <Pressoir onPress={historique} style={st.btnIcone}><Icone icone={Clock01Icon} /></Pressoir>
        <Pressoir onPress={nouvelle} style={st.btnIcone}><Icone icone={Add01Icon} /></Pressoir>
      </View>

      {!!souvenir && (
        <Apparition style={st.souvenir}>
          <LogoTrix taille={22} />
          <Text style={{ flex: 1, color: C.bleu800, fontSize: 13 }}>{souvenir}</Text>
        </Apparition>
      )}

      <KeyboardAvoidingView style={{ flex: 1 }} behavior={Platform.OS === "ios" ? "padding" : undefined} keyboardVerticalOffset={70}>
        {vue === "historique" ? (
          <FlatList
            data={conversations}
            keyExtractor={(c) => c.id}
            contentContainerStyle={{ padding: 16, gap: 10 }}
            ListEmptyComponent={<Text style={{ color: C.texteDiscret, textAlign: "center", marginTop: 40 }}>Aucune conversation pour l'instant.</Text>}
            renderItem={({ item, index }) => (
              <Apparition delai={index * 40}>
                <Pressoir onPress={() => reprendre(item.id)} style={st.conv}>
                  <Text style={st.convTitre} numberOfLines={1}>{item.title}</Text>
                  <Text style={st.convDate}>{ilYa(item.updated_at)}</Text>
                </Pressoir>
              </Apparition>
            )}
          />
        ) : (
          <FlatList
            ref={liste}
            data={visibles}
            keyExtractor={(m) => String(m.id)}
            contentContainerStyle={{ padding: 16, gap: 10, flexGrow: 1 }}
            onContentSizeChange={() => liste.current?.scrollToEnd({ animated: true })}
            ListEmptyComponent={
              <Apparition style={st.accueil}>
                <View style={st.halo}><LogoTrix taille={76} vivant /></View>
                <Text style={st.bonjour}>Bonjour {profil?.full_name.split(" ")[0]}</Text>
                <Text style={st.aide}>Je lis, je prépare et je vous propose. Les envois importants attendent toujours votre accord.</Text>
                {SUGGESTIONS.map((s, i) => (
                  <Apparition key={s} delai={150 + i * 80} style={{ alignSelf: "stretch" }}>
                    <Pressoir onPress={() => envoyer(s)} style={st.suggestion}><Text style={st.suggestionTexte}>{s}</Text></Pressoir>
                  </Apparition>
                ))}
              </Apparition>
            }
            ListFooterComponent={enCours ? <Ecrit /> : undefined}
            renderItem={({ item }) =>
              item.role === "membre" ? (
                <Apparition style={{ alignSelf: "flex-end", maxWidth: "86%" }}>
                  <LinearGradient colors={DEGRADE} start={{ x: 0, y: 0 }} end={{ x: 1, y: 1 }} style={st.bulleMoi}>
                    <Text style={{ color: "#fff", fontSize: 15, lineHeight: 21 }}>{item.content}</Text>
                  </LinearGradient>
                </Apparition>
              ) : item.role === "outil" ? (
                <Text style={st.outil}>↳ {nomOutil(item.tool_name!)}</Text>
              ) : item.content ? (
                <Apparition style={st.ligneTrix}>
                  <LogoTrix taille={26} rond />
                  <View style={{ flex: 1, gap: 6 }}>
                    <View style={[st.bulleTrix, item.suspicious && { backgroundColor: C.alerteFond, borderColor: "#FDE68A" }]}>
                      {item.suspicious && (
                        <View style={{ flexDirection: "row", gap: 4, alignItems: "center", marginBottom: 4 }}>
                          <Icone icone={Alert02Icon} taille={14} couleur={C.alerte} />
                          <Text style={{ color: C.alerte, fontWeight: "700", fontSize: 12 }}>Attention</Text>
                        </View>
                      )}
                      <Markdown texte={item.content} />
                    </View>
                    {item.actions?.map((a) => (
                      <View key={a.id} style={st.action}>
                        <Text style={{ fontSize: 12, color: C.texteDoux, flexShrink: 1 }}>{nomOutil(a.outil)}</Text>
                        <Pastille texte={STATUTS[a.statut]?.libelle ?? a.statut} genre={(STATUTS[a.statut]?.classe || "info") as "info"} />
                      </View>
                    ))}
                  </View>
                </Apparition>
              ) : null
            }
          />
        )}

        {vue === "discussion" && (
          <View style={st.saisie}>
            <TextInput
              value={saisie}
              onChangeText={setSaisie}
              placeholder="Écrivez à TRIX…"
              placeholderTextColor="#94A3B8"
              multiline
              maxLength={4000}
              editable={!enCours}
              style={st.champ}
            />
            <Pressable onPress={() => envoyer()} disabled={enCours || !saisie.trim()}>
              <LinearGradient colors={DEGRADE} style={[st.envoi, (enCours || !saisie.trim()) && { opacity: 0.45 }]}>
                <Icone icone={SentIcon} couleur="#fff" taille={18} />
              </LinearGradient>
            </Pressable>
          </View>
        )}
      </KeyboardAvoidingView>
    </SafeAreaView>
  );
}

const st = StyleSheet.create({
  entete: { flexDirection: "row", alignItems: "center", gap: 6, paddingHorizontal: 14, paddingVertical: 10, borderBottomWidth: 1, borderBottomColor: C.bordureBleue, backgroundColor: C.bleu50 },
  nom: { fontSize: 16, fontWeight: "800", color: C.texte, marginLeft: 6 },
  sousNom: { fontSize: 12, color: C.texteDiscret, marginLeft: 6 },
  btnIcone: { width: 38, height: 38, borderRadius: 10, alignItems: "center", justifyContent: "center" },
  souvenir: { flexDirection: "row", gap: 8, alignItems: "center", margin: 10, padding: 10, borderRadius: 12, backgroundColor: C.bleu50, borderWidth: 1, borderColor: C.bordureBleue },
  accueil: { flex: 1, alignItems: "center", justifyContent: "center", gap: 8, paddingVertical: 20 },
  halo: { borderRadius: 30, padding: 6, backgroundColor: C.bleu50, marginBottom: 6 },
  bonjour: { fontSize: 20, fontWeight: "800", color: C.texte },
  aide: { fontSize: 14, color: C.texteDoux, textAlign: "center", marginBottom: 8, paddingHorizontal: 10 },
  suggestion: { borderWidth: 1, borderColor: C.bordureBleue, borderRadius: 14, padding: 12, backgroundColor: "#fff" },
  suggestionTexte: { color: C.bleu700, fontWeight: "600" },
  bulleMoi: { borderRadius: 18, borderBottomRightRadius: 6, paddingHorizontal: 14, paddingVertical: 10 },
  ligneTrix: { flexDirection: "row", gap: 8, alignItems: "flex-start", maxWidth: "94%" },
  bulleTrix: { backgroundColor: C.surfaceBleue, borderWidth: 1, borderColor: C.bordureBleue, borderRadius: 18, borderBottomLeftRadius: 6, padding: 12 },
  action: { flexDirection: "row", alignItems: "center", gap: 8, alignSelf: "flex-start", backgroundColor: "#fff", borderWidth: 1, borderColor: C.bordure, borderRadius: 999, paddingLeft: 10, paddingRight: 4, paddingVertical: 3 },
  outil: { fontSize: 11, color: C.texteDiscret, marginLeft: 36 },
  ecrit: { flexDirection: "row", alignItems: "center", gap: 4, alignSelf: "flex-start", backgroundColor: C.surfaceBleue, borderRadius: 16, paddingHorizontal: 14, paddingVertical: 12, marginLeft: 34, marginTop: 4 },
  point: { width: 7, height: 7, borderRadius: 4, backgroundColor: C.bleu500 },
  ecritTexte: { marginLeft: 6, fontSize: 12, color: C.texteDiscret, fontStyle: "italic" },
  conv: { flexDirection: "row", justifyContent: "space-between", gap: 10, padding: 14, borderRadius: 14, borderWidth: 1, borderColor: C.bordure, backgroundColor: "#fff" },
  convTitre: { flex: 1, fontWeight: "600", color: C.texte },
  convDate: { fontSize: 12, color: C.texteDiscret },
  saisie: { flexDirection: "row", alignItems: "flex-end", gap: 8, padding: 10, borderTopWidth: 1, borderTopColor: C.bordure, backgroundColor: "#fff" },
  champ: { flex: 1, minHeight: 44, maxHeight: 130, borderWidth: 1, borderColor: C.bordure, borderRadius: 16, paddingHorizontal: 14, paddingTop: 11, paddingBottom: 11, fontSize: 15, color: C.texte },
  envoi: { width: 44, height: 44, borderRadius: 14, alignItems: "center", justifyContent: "center" },
});
