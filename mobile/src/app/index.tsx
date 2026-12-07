// Porte d'entrée : session complète → espace de travail ; sinon → connexion.
import { Redirect } from "expo-router";
import { useEffect, useState } from "react";
import { View } from "react-native";

import { LogoTrix } from "@/components/ui";
import { sessionComplete } from "@/lib/session";

export default function Entree() {
  const [cible, setCible] = useState<string | null>(null);
  useEffect(() => {
    sessionComplete().then((ok) => setCible(ok ? "/accueil" : "/connexion"));
  }, []);
  if (cible) return <Redirect href={cible as "/connexion"} />;
  return (
    <View style={{ flex: 1, alignItems: "center", justifyContent: "center", backgroundColor: "#fff" }}>
      <LogoTrix taille={88} vivant />
    </View>
  );
}
