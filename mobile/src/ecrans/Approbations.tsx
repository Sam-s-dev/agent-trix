// Approbations : en attente (approuver / refuser), mes décisions, historique, expirées.
import { Cancel01Icon, CheckmarkBadge01Icon, Mail01Icon, Tick02Icon } from "@hugeicons/core-free-icons";
import { useCallback, useEffect, useState } from "react";
import { FlatList, Modal, RefreshControl, StyleSheet, Text, View } from "react-native";

import { Apparition, Bouton, Carte, Champ, EtatVide, Icone, Pastille, Squelette } from "@/components/ui";
import { type ActionTrix, apercu, NIVEAUX, nomOutil, STATUTS } from "@/lib/actions";
import { api, ErreurApi, json } from "@/lib/api";
import { ilYa } from "@/lib/format";
import { useSession } from "@/lib/session";
import { C } from "@/lib/theme";

export function Approbations({ mode = "attente" }: { mode?: "attente" | "decisions" | "historique" | "expirees" }) {
  const { profil, actualiser } = useSession();
  const [actions, setActions] = useState<ActionTrix[] | null>(null);
  const [refus, setRefus] = useState<ActionTrix | null>(null);
  const [commentaire, setCommentaire] = useState("");
  const [enCours, setEnCours] = useState<string | null>(null);
  const [message, setMessage] = useState("");

  const charger = useCallback(async () => {
    const chemin = mode === "attente" ? "/approbations?limite=200" : mode === "expirees" ? "/trix/actions?statut=expiree&limite=200" : "/trix/actions?limite=200";
    let liste = await api<ActionTrix[]>(chemin).catch(() => []);
    if (mode === "decisions") liste = liste.filter((a) => a.decided_by === profil?.id);
    setActions(liste);
  }, [mode, profil?.id]);

  useEffect(() => {
    charger();
  }, [charger]);

  function signaler(texte: string) {
    setMessage(texte);
    setTimeout(() => setMessage(""), 4000);
  }

  async function approuver(a: ActionTrix) {
    setEnCours(a.id);
    try {
      await api(`/approbations/${a.id}/approuver`, json({}));
      setActions((l) => l?.filter((x) => x.id !== a.id) ?? null);
      signaler("Approuvé : TRIX exécute l'action.");
      actualiser();
    } catch (e) {
      signaler(e instanceof ErreurApi ? e.message : "Erreur.");
    }
    setEnCours(null);
  }

  async function refuser() {
    const a = refus!;
    setEnCours(a.id);
    try {
      await api(`/approbations/${a.id}/refuser`, json({ commentaire: commentaire || null }));
      setActions((l) => l?.filter((x) => x.id !== a.id) ?? null);
      signaler("Refusé : rien ne sera envoyé.");
      actualiser();
    } catch (e) {
      signaler(e instanceof ErreurApi ? e.message : "Erreur.");
    }
    setEnCours(null);
    setRefus(null);
    setCommentaire("");
  }

  if (!actions) return <View style={{ padding: 16, gap: 12 }}>{[1, 2, 3].map((i) => <Squelette key={i} hauteur={140} />)}</View>;

  return (
    <>
      {!!message && <Text style={st.message}>{message}</Text>}
      <FlatList
        data={actions}
        keyExtractor={(a) => a.id}
        contentContainerStyle={{ padding: 16, gap: 12, flexGrow: 1 }}
        refreshControl={<RefreshControl refreshing={false} onRefresh={charger} tintColor={C.bleu700} />}
        ListEmptyComponent={
          <EtatVide
            icone={CheckmarkBadge01Icon}
            titre={mode === "attente" ? "Aucune décision en attente" : "Rien pour l'instant"}
            texte={mode === "attente" ? "Quand TRIX préparera un envoi important, il apparaîtra ici pour votre accord." : undefined}
          />
        }
        renderItem={({ item: a, index }) => {
          const ap = apercu(a.payload);
          const statut = STATUTS[a.status];
          return (
            <Apparition delai={Math.min(index, 8) * 60}>
              <Carte>
                <View style={st.tete}>
                  <View style={st.icone}><Icone icone={Mail01Icon} couleur={C.bleu700} /></View>
                  <View style={{ flex: 1 }}>
                    <Text style={st.outil}>{nomOutil(a.tool)}</Text>
                    <Text style={st.resume}>{a.summary}</Text>
                  </View>
                  <Pastille texte={statut?.libelle ?? a.status} genre={(statut?.classe || "info") as "info"} />
                </View>
                {a.recipients.length > 0 && <Text style={st.dest}>À : {a.recipients.join(", ")}</Text>}
                {(ap.objet || ap.corps) && (
                  <View style={st.apercu}>
                    {ap.objet && <Text style={{ fontWeight: "700", color: C.texte }}>{ap.objet}</Text>}
                    {ap.corps && <Text style={{ color: C.texteDoux, marginTop: 4 }} numberOfLines={8}>{ap.corps}</Text>}
                  </View>
                )}
                {a.level_reasons.map((r) => (
                  <Text key={r} style={st.raison}>• {r}</Text>
                ))}
                <Text style={st.meta}>Niveau {NIVEAUX[a.level]} · {ilYa(a.created_at)}{a.decision_comment ? ` · « ${a.decision_comment} »` : ""}</Text>
                {mode === "attente" &&
                  (a.requested_by === profil?.id ? (
                    <Text style={st.meta}>Votre demande : une autre personne doit décider.</Text>
                  ) : (
                    <View style={st.boutons}>
                      <View style={{ flex: 1 }}><Bouton titre="Refuser" genre="danger" icone={Cancel01Icon} onPress={() => setRefus(a)} desactive={enCours === a.id} petit /></View>
                      <View style={{ flex: 1 }}><Bouton titre="Approuver" icone={Tick02Icon} onPress={() => approuver(a)} chargement={enCours === a.id} petit /></View>
                    </View>
                  ))}
              </Carte>
            </Apparition>
          );
        }}
      />
      <Modal visible={!!refus} transparent animationType="slide" onRequestClose={() => setRefus(null)}>
        <View style={st.voile}>
          <View style={st.feuille}>
            <Text style={st.feuilleTitre}>Refuser cette demande</Text>
            <Text style={{ color: C.texteDoux }}>Rien ne sera envoyé. Un commentaire aide TRIX et votre collègue.</Text>
            <Champ value={commentaire} onChangeText={setCommentaire} multiline placeholder="Commentaire (facultatif)" maxLength={1000} />
            <Bouton titre="Refuser" genre="danger" onPress={refuser} chargement={!!enCours} />
            <Bouton titre="Annuler" genre="fantome" onPress={() => setRefus(null)} />
          </View>
        </View>
      </Modal>
    </>
  );
}

export const st = StyleSheet.create({
  message: { margin: 12, marginBottom: 0, padding: 12, borderRadius: 12, backgroundColor: C.bleu50, color: C.bleu800, fontWeight: "600" },
  tete: { flexDirection: "row", gap: 10, alignItems: "flex-start" },
  icone: { width: 38, height: 38, borderRadius: 12, backgroundColor: C.bleu50, alignItems: "center", justifyContent: "center" },
  outil: { fontSize: 12, fontWeight: "700", color: C.bleu700 },
  resume: { fontSize: 15, fontWeight: "700", color: C.texte, marginTop: 2 },
  dest: { marginTop: 10, fontSize: 13, color: C.texteDoux },
  apercu: { marginTop: 10, padding: 12, borderRadius: 12, backgroundColor: C.surface, borderLeftWidth: 3, borderLeftColor: C.bleu400 },
  raison: { marginTop: 6, fontSize: 13, color: C.alerte },
  meta: { marginTop: 10, fontSize: 12, color: C.texteDiscret },
  boutons: { flexDirection: "row", gap: 10, marginTop: 12 },
  voile: { flex: 1, backgroundColor: "rgba(15,23,42,0.35)", justifyContent: "flex-end" },
  feuille: { backgroundColor: "#fff", borderTopLeftRadius: 24, borderTopRightRadius: 24, padding: 20, gap: 12 },
  feuilleTitre: { fontSize: 18, fontWeight: "800", color: C.texte },
});
