// Tableau de bord des ventes (mobile) : calculé par la base avec les droits du membre.
import { Award01Icon, ChartIncreaseIcon, Clock01Icon, Coins01Icon, Target02Icon, WaterfallUp01Icon } from "@hugeicons/core-free-icons";
import { router } from "expo-router";
import { useCallback, useEffect, useState } from "react";
import { RefreshControl, ScrollView, StyleSheet, Text, View } from "react-native";

import { Anneau, Aire, Constats, Entonnoir, Jauge, TuileKpi } from "@/components/graphiques";
import { Apparition, Carte, EtatVide, Squelette, Titre } from "@/components/ui";
import { type Analyses, constats } from "@/lib/analyses";
import { api } from "@/lib/api";
import { gnf, gnfCompact, libelleMois } from "@/lib/format";
import { C } from "@/lib/theme";

const DEMANDE = "Analyse mes ventes avec l'outil crm_analyses : points forts, risques, et les 3 actions prioritaires pour cette semaine.";

export function TableauVentes() {
  const [a, setA] = useState<Analyses | null | undefined>(undefined);
  const charger = useCallback(async () => setA(await api<Analyses>("/moi/analyses-ventes").catch(() => null)), []);
  useEffect(() => {
    charger();
  }, [charger]);

  if (a === undefined) return <View style={{ padding: 16, gap: 12 }}>{[1, 2, 3].map((i) => <Squelette key={i} hauteur={130} />)}</View>;
  if (a === null) return <EtatVide icone={ChartIncreaseIcon} titre="Analyses indisponibles" texte="Votre rôle ne donne pas accès aux ventes, ou le serveur ne répond pas." />;
  const vide = !a.entonnoir.some((e) => e.nombre > 0);
  const k = a.kpis;

  return (
    <ScrollView contentContainerStyle={st.page} refreshControl={<RefreshControl refreshing={false} onRefresh={charger} tintColor={C.bleu700} />}>
      <Apparition>
        <Constats constats={constats(a)} onAnalyse={() => router.push({ pathname: "/trix", params: { demande: DEMANDE } })} />
      </Apparition>
      <View style={st.rangee}>
        <TuileKpi titre="Pipeline ouvert" valeur={k.pipeline_ouvert} format={gnfCompact} icone={WaterfallUp01Icon} detail={`${k.nb_ouvertes} opp.`} />
        <TuileKpi titre="Prévision pondérée" valeur={k.pondere} format={gnfCompact} icone={Target02Icon} />
      </View>
      <View style={st.rangee}>
        <TuileKpi titre="Gagné ce mois" valeur={k.gagne_mois} precedent={k.gagne_mois_precedent} format={gnfCompact} icone={Award01Icon} serie={a.gagne_par_mois.map((m) => m.montant)} />
        <TuileKpi titre="Panier moyen" valeur={k.panier_moyen} format={gnfCompact} icone={Coins01Icon} detail="12 mois" />
      </View>
      <View style={st.rangee}>
        <TuileKpi titre="Cycle de vente" valeur={k.cycle_moyen_jours} format={(n) => `${n} j`} icone={Clock01Icon} />
        <TuileKpi titre="Nouvelles (30 j)" valeur={k.nouvelles_30j} precedent={k.nouvelles_30j_precedent} format={(n) => `${n}`} icone={ChartIncreaseIcon} serie={a.creees_par_semaine.map((s) => s.nombre)} />
      </View>

      {vide ? (
        <Carte>
          <EtatVide icone={ChartIncreaseIcon} titre="Les graphiques apparaîtront avec vos premières opportunités" texte="Chaque chiffre ici est calculé à partir des opportunités du CRM." />
        </Carte>
      ) : (
        <>
          <Apparition delai={150}>
            <Carte>
              <Titre texte="Chiffre gagné · 12 mois" sous={`${gnf(a.gagne_par_mois.reduce((s, m) => s + m.montant, 0))} au total`} />
              <Aire points={a.gagne_par_mois.map((m) => ({ etiquette: libelleMois(m.mois), detail: libelleMois(m.mois, true), valeur: m.montant }))} format={gnfCompact} />
            </Carte>
          </Apparition>
          <Carte>
            <Titre texte="Taux de conversion" sous="affaires conclues, 90 jours" />
            <Jauge valeur={k.taux_conversion} libelle="des affaires conclues sont gagnées" />
          </Carte>
          <Carte>
            <Titre texte="Entonnoir du pipeline" sous="montant par étape et taux de passage" />
            <Entonnoir etapes={a.entonnoir} format={gnfCompact} />
          </Carte>
          {a.par_produit.length > 0 && (
            <Carte>
              <Titre texte="Pipeline par produit" />
              <Anneau parts={a.par_produit.map((p) => ({ nom: p.nom, valeur: p.montant }))} format={gnfCompact} titreCentre="pipeline ouvert" />
            </Carte>
          )}
          <Carte>
            <Titre texte="À relancer" sous={`sans suivi depuis plus de ${k.relance_jours} jours`} />
            {a.a_relancer.length === 0 ? (
              <Text style={{ color: C.succes, fontWeight: "700" }}>Tout est à jour : aucune opportunité oubliée.</Text>
            ) : (
              a.a_relancer.map((o) => (
                <View key={o.id} style={st.ligne}>
                  <View style={{ flex: 1 }}>
                    <Text style={st.nom}>{o.titre}</Text>
                    <Text style={st.sous}>{o.entreprise ?? "—"}</Text>
                  </View>
                  <Text style={st.montant}>{gnfCompact(o.montant)}</Text>
                  <Text style={st.jours}>{o.jours} j</Text>
                </View>
              ))
            )}
          </Carte>
          <Carte>
            <Titre texte="Plus grosses opportunités" />
            {a.top.map((o) => (
              <View key={o.id} style={st.ligne}>
                <View style={{ flex: 1 }}>
                  <Text style={st.nom}>{o.titre}</Text>
                  <Text style={st.sous}>{o.entreprise ?? "—"} · {o.etape} · {o.probabilite} %</Text>
                </View>
                <Text style={st.montant}>{gnfCompact(o.montant)}</Text>
              </View>
            ))}
          </Carte>
        </>
      )}
    </ScrollView>
  );
}

const st = StyleSheet.create({
  page: { padding: 16, gap: 12, paddingBottom: 30 },
  rangee: { flexDirection: "row", gap: 10 },
  ligne: { flexDirection: "row", alignItems: "center", gap: 10, paddingVertical: 10, borderBottomWidth: 1, borderBottomColor: C.bordure },
  nom: { fontWeight: "700", color: C.texte },
  sous: { fontSize: 12, color: C.texteDiscret, marginTop: 2 },
  montant: { fontWeight: "800", color: C.texte },
  jours: { fontSize: 12, fontWeight: "700", color: C.alerte, backgroundColor: C.alerteFond, paddingHorizontal: 8, paddingVertical: 2, borderRadius: 999, overflow: "hidden" },
});
