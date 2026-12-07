import {
  CheckmarkBadge01Icon,
  DashboardSquare01Icon,
  Menu01Icon,
  Notification03Icon,
} from "@hugeicons/core-free-icons";
import { router, Tabs } from "expo-router";
import { useEffect, useState } from "react";
import { Text, View } from "react-native";

import { Bouton, Icone, LogoTrix, Squelette } from "@/components/ui";
import { ErreurApi } from "@/lib/api";
import { useSession } from "@/lib/session";
import { C } from "@/lib/theme";

export default function Onglets() {
  const { pret, charger, tableau, deconnexion } = useSession();
  const [erreur, setErreur] = useState("");

  async function demarrer() {
    setErreur("");
    try {
      await charger();
    } catch (e) {
      if (e instanceof ErreurApi && (e.statut === 401 || e.statut === 403)) {
        await deconnexion();
        router.replace("/connexion");
      } else setErreur(e instanceof ErreurApi ? e.message : "Le serveur TRIX ne répond pas.");
    }
  }

  useEffect(() => {
    if (!pret) demarrer();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  if (!pret) {
    return (
      <View style={{ flex: 1, padding: 20, paddingTop: 80, gap: 14, backgroundColor: C.surface }}>
        {erreur ? (
          <>
            <Text style={{ color: C.danger, fontSize: 15 }}>{erreur}</Text>
            <Bouton titre="Réessayer" onPress={demarrer} />
          </>
        ) : (
          <>
            <Squelette hauteur={120} />
            <Squelette hauteur={90} />
            <Squelette hauteur={220} />
          </>
        )}
      </View>
    );
  }

  const badge = (n?: number) => (n ? (n > 99 ? "99+" : n) : undefined);
  return (
    <Tabs
      screenOptions={{
        headerShown: false,
        tabBarActiveTintColor: C.bleu700,
        tabBarInactiveTintColor: C.texteDiscret,
        tabBarStyle: { height: 64, paddingTop: 6, paddingBottom: 8, borderTopColor: C.bordure, backgroundColor: "#fff" },
        tabBarLabelStyle: { fontSize: 11, fontWeight: "600" },
        tabBarBadgeStyle: { backgroundColor: C.bleu700, fontSize: 10 },
        sceneStyle: { backgroundColor: C.surface },
        animation: "shift",
      }}
    >
      <Tabs.Screen name="accueil" options={{ title: "Accueil", tabBarIcon: ({ color }) => <Icone icone={DashboardSquare01Icon} couleur={color} taille={22} /> }} />
      <Tabs.Screen
        name="trix"
        options={{
          title: "TRIX",
          tabBarIcon: ({ focused }) => (
            <View style={{ marginTop: -14, transform: [{ scale: focused ? 1.06 : 1 }] }}>
              <LogoTrix taille={44} rond vivant={focused} />
            </View>
          ),
        }}
      />
      <Tabs.Screen name="approbations" options={{ title: "Décisions", tabBarBadge: badge(tableau?.approbations_a_decider), tabBarIcon: ({ color }) => <Icone icone={CheckmarkBadge01Icon} couleur={color} taille={22} /> }} />
      <Tabs.Screen name="notifications" options={{ title: "Alertes", tabBarBadge: badge(tableau?.notifications_non_lues), tabBarIcon: ({ color }) => <Icone icone={Notification03Icon} couleur={color} taille={22} /> }} />
      <Tabs.Screen name="plus" options={{ title: "Espaces", tabBarIcon: ({ color }) => <Icone icone={Menu01Icon} couleur={color} taille={22} /> }} />
    </Tabs>
  );
}
