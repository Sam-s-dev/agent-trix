import {
  Award01Icon,
  CheckmarkBadge01Icon,
  Link01Icon,
  Notification03Icon,
  PauseIcon,
  Target02Icon,
  WaterfallUp01Icon,
} from "@hugeicons/core-free-icons";
import { LinearGradient } from "expo-linear-gradient";
import { router } from "expo-router";
import { useCallback, useEffect, useState } from "react";
import { RefreshControl, ScrollView, StyleSheet, Text, View } from "react-native";
import { SafeAreaView } from "react-native-safe-area-context";

import { Aire, BarresEmpilees, Constats, Entonnoir, TuileKpi } from "@/components/graphiques";
import { Apparition, Carte, CompteurAnime, Icone, Titre } from "@/components/ui";
import { type Analyses, constats } from "@/lib/analyses";
import { api } from "@/lib/api";
import { gnfCompact, libelleJour, libelleMois } from "@/lib/format";
import { useSession } from "@/lib/session";
import { C } from "@/lib/theme";

type Jour = { jour: string; executees: number; en_attente: number; refusees: number };
const DEMANDE = "Fais-moi le point de la journée : mes priorités, les décisions en attente et l'état de mes ventes (outil crm_analyses).";

export default function Accueil() {
  const { profil, navigation, tableau, actualiser } = useSession();
  const [analyses, setAnalyses] = useState<Analyses | null>(null);
  const [activite, setActivite] = useState<Jour[]>([]);
  const [rafraichit, setRafraichit] = useState(false);
  const accesVentes = navigation.some((e) => e.id === "ventes_crm" && e.acces !== "aucun");

  const charger = useCallback(async () => {
    const [a, act] = await Promise.all([
      accesVentes ? api<Analyses>("/moi/analyses-ventes").catch(() => null) : Promise.resolve(null),
      api<Jour[]>("/moi/activite-trix").catch(() => []),
    ]);
    setAnalyses(a);
    setActivite(act);
  }, [accesVentes]);

  useEffect(() => {
    charger();
  }, [charger]);

  async function rafraichir() {
    setRafraichit(true);
    await Promise.all([charger(), actualiser()]);
    setRafraichit(false);
  }

  const date = new Intl.DateTimeFormat("fr-FR", { weekday: "long", day: "numeric", month: "long" }).format(new Date());
  const tuiles = [
    { titre: "Décisions", valeur: tableau?.approbations_a_decider ?? 0, icone: CheckmarkBadge01Icon, vers: "/approbations" },
    { titre: "Alertes", valeur: tableau?.notifications_non_lues ?? 0, icone: Notification03Icon, vers: "/notifications" },
    { titre: "Connexions", valeur: tableau?.connexions_a_reparer ?? 0, icone: Link01Icon, vers: null },
  ] as const;
  const total = activite.reduce((s, j) => s + j.executees + j.en_attente + j.refusees, 0);
  const ventesVides = !!analyses && !analyses.entonnoir.some((e) => e.nombre > 0);

  return (
    <SafeAreaView style={{ flex: 1 }} edges={["top"]}>
      <ScrollView contentContainerStyle={st.page} refreshControl={<RefreshControl refreshing={rafraichit} onRefresh={rafraichir} tintColor={C.bleu700} />}>
        <Apparition>
          <LinearGradient colors={["#FFFFFF", C.bleu50, "#E0F2FE"]} start={{ x: 0, y: 0 }} end={{ x: 1, y: 1 }} style={st.heros}>
            <Text style={st.date}>{date.charAt(0).toUpperCase() + date.slice(1)}</Text>
            <Text style={st.bonjour}>Bonjour {profil?.full_name.split(" ")[0]}</Text>
            <Text style={st.sous}>Voici l'essentiel, calculé en direct.</Text>
            {tableau?.trix_en_pause && (
              <View style={st.pause}>
                <Icone icone={PauseIcon} taille={16} couleur={C.alerte} />
                <Text style={{ color: C.alerte, fontWeight: "700" }}>TRIX est en pause</Text>
              </View>
            )}
          </LinearGradient>
        </Apparition>

        <View style={st.tuiles}>
          {tuiles.map((t, i) => (
            <Apparition key={t.titre} delai={80 + i * 70} style={{ flex: 1 }}>
              <Carte style={st.tuile} onPress={t.vers ? () => router.push(t.vers as "/approbations") : undefined}>
                <View style={st.tuileIcone}><Icone icone={t.icone} taille={18} couleur={C.bleu700} /></View>
                <CompteurAnime valeur={t.valeur} style={st.tuileValeur} />
                <Text style={st.tuileTitre}>{t.titre}</Text>
              </Carte>
            </Apparition>
          ))}
        </View>

        {analyses && (
          <>
            <Apparition delai={200}>
              <Constats constats={constats(analyses)} onAnalyse={() => router.push({ pathname: "/trix", params: { demande: DEMANDE } })} />
            </Apparition>
            <View style={st.kpis}>
              <TuileKpi titre="Pipeline ouvert" valeur={analyses.kpis.pipeline_ouvert} format={gnfCompact} icone={WaterfallUp01Icon} detail={`${analyses.kpis.nb_ouvertes} opp.`} />
              <TuileKpi titre="Prévision pondérée" valeur={analyses.kpis.pondere} format={gnfCompact} icone={Target02Icon} />
            </View>
            <TuileKpi titre="Gagné ce mois" valeur={analyses.kpis.gagne_mois} precedent={analyses.kpis.gagne_mois_precedent} format={gnfCompact} icone={Award01Icon} detail="vs mois dernier" serie={analyses.gagne_par_mois.map((m) => m.montant)} />
            {!ventesVides && (
              <>
                <Apparition delai={260}>
                  <Carte>
                    <Titre texte="Chiffre gagné · 12 mois" sous="Touchez la courbe pour le détail" />
                    <Aire points={analyses.gagne_par_mois.map((m) => ({ etiquette: libelleMois(m.mois), detail: libelleMois(m.mois, true), valeur: m.montant }))} format={gnfCompact} />
                  </Carte>
                </Apparition>
                <Apparition delai={320}>
                  <Carte>
                    <Titre texte="Pipeline par étape" />
                    <Entonnoir etapes={analyses.entonnoir} format={gnfCompact} />
                  </Carte>
                </Apparition>
              </>
            )}
          </>
        )}

        <Apparition delai={380}>
          <Carte>
            <Titre texte="Activité de TRIX · 30 jours" sous={`${total} action(s) visibles pour vous`} />
            {total === 0 ? (
              <Text style={st.vide}>TRIX n'a encore rien fait. Parlez-lui avec l'onglet TRIX.</Text>
            ) : (
              <BarresEmpilees
                etiquettes={activite.map((j) => libelleJour(j.jour))}
                series={[
                  { nom: "Exécutées", couleur: C.succes, valeurs: activite.map((j) => j.executees) },
                  { nom: "En attente", couleur: C.alerte, valeurs: activite.map((j) => j.en_attente) },
                  { nom: "Refusées ou échec", couleur: C.danger, valeurs: activite.map((j) => j.refusees) },
                ]}
              />
            )}
          </Carte>
        </Apparition>
      </ScrollView>
    </SafeAreaView>
  );
}

const st = StyleSheet.create({
  page: { padding: 16, gap: 14, paddingBottom: 30 },
  heros: { borderRadius: 22, padding: 20, borderWidth: 1, borderColor: C.bordureBleue },
  date: { color: C.texteDiscret, fontSize: 13 },
  bonjour: { fontSize: 26, fontWeight: "800", color: C.texte, marginTop: 2 },
  sous: { color: C.texteDoux, marginTop: 2 },
  pause: { flexDirection: "row", gap: 6, alignItems: "center", marginTop: 10, backgroundColor: C.alerteFond, padding: 8, borderRadius: 10, alignSelf: "flex-start" },
  tuiles: { flexDirection: "row", gap: 10 },
  tuile: { padding: 12, alignItems: "flex-start" },
  tuileIcone: { width: 32, height: 32, borderRadius: 10, backgroundColor: C.bleu50, alignItems: "center", justifyContent: "center" },
  tuileValeur: { fontSize: 24, fontWeight: "800", color: C.texte, marginTop: 8 },
  tuileTitre: { fontSize: 12, color: C.texteDiscret, fontWeight: "600" },
  kpis: { flexDirection: "row", gap: 10 },
  vide: { color: C.texteDiscret },
});
