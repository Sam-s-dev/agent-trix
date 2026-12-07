// Les outils (liste lue en base) en orbite autour du robot de TRIX, chacun « tourne sur lui-même ».
import { useEffect, useMemo, useRef, useState } from "react";
import { Animated, Easing, Image, StyleSheet, Text, View } from "react-native";
import { LinearGradient } from "expo-linear-gradient";
import { SvgXml } from "react-native-svg";

import { IMAGE_HOLOGRAMME } from "@/components/ui";
import { logoOutil } from "@/lib/logos";
import { C } from "@/lib/theme";

const ECH = 48; // échantillons de la trajectoire (animation fluide sur le pilote natif)
const IMG = { l: 1200, h: 1500 }; // dimensions de la photo
const ROBOT = { x: 0.575, y: 0.42 }; // position du robot dans la photo
const PAS = Array.from({ length: 17 }, (_, k) => k / 16); // rotation sur soi, décalée par logo

export function OrbiteOutils({ hauteur = 300 }: { hauteur?: number }) {
  const [outils, setOutils] = useState<{ id: string; nom: string }[]>([]);
  const [largeur, setLargeur] = useState(360);
  const t = useRef(new Animated.Value(0)).current;
  const tour = useRef(new Animated.Value(0)).current;

  useEffect(() => {
    fetch(`${process.env.EXPO_PUBLIC_API_URL}/public/outils`)
      .then((r) => (r.ok ? r.json() : []))
      .then((l) => setOutils(l.filter((o: { id: string }) => logoOutil(o.id))))
      .catch(() => setOutils([]));
    const a = Animated.loop(Animated.timing(t, { toValue: 1, duration: 30000, easing: Easing.linear, useNativeDriver: true }));
    const b = Animated.loop(Animated.timing(tour, { toValue: 1, duration: 5000, easing: Easing.linear, useNativeDriver: true }));
    a.start();
    b.start();
    return () => {
      a.stop();
      b.stop();
    };
  }, [t, tour]);

  // Cadrage calculé (identique sur iPhone, Android et web) : l'image couvre le panneau et le robot
  // (≈ 57,5 % × 45 % de la photo) est placé au centre ; l'orbite tourne autour de lui.
  const echelleImg = Math.max(largeur / IMG.l, hauteur / IMG.h);
  const wImg = IMG.l * echelleImg;
  const hImg = IMG.h * echelleImg;
  const gauche = Math.min(0, Math.max(largeur - wImg, largeur * 0.5 - wImg * ROBOT.x));
  const haut = Math.min(0, Math.max(hauteur - hImg, hauteur * 0.46 - hImg * ROBOT.y));
  const centre = { x: gauche + wImg * ROBOT.x, y: haut + hImg * (ROBOT.y + 0.03) };  const R = Math.min(largeur * 0.36, 150);
  const r = R * 0.34;
  const trajets = useMemo(
    () =>
      outils.map((_, i) => {
        const entree = Array.from({ length: ECH + 1 }, (_, k) => k / ECH);
        const angle = (k: number) => 2 * Math.PI * (k / ECH + i / outils.length);
        return {
          x: t.interpolate({ inputRange: entree, outputRange: entree.map((_, k) => centre.x + R * Math.cos(angle(k)) - 22) }),
          y: t.interpolate({ inputRange: entree, outputRange: entree.map((_, k) => centre.y + r * Math.sin(angle(k)) - 22) }),
          echelle: t.interpolate({ inputRange: entree, outputRange: entree.map((_, k) => 0.78 + 0.32 * ((Math.sin(angle(k)) + 1) / 2)) }),
        };
      }),
    [outils, t, centre.x, centre.y, R, r],
  );

  return (
    <View style={[st.panneau, { height: hauteur }]} onLayout={(e) => setLargeur(e.nativeEvent.layout.width)}>
      <Image source={IMAGE_HOLOGRAMME} style={{ position: "absolute", left: gauche, top: haut, width: wImg, height: hImg }} />
      <LinearGradient colors={["rgba(15,23,42,0)", "rgba(15,23,42,0.75)"]} locations={[0.5, 1]} style={StyleSheet.absoluteFill} />
      {outils.length > 0 && (
        <View style={[st.anneau, { left: centre.x - R, top: centre.y - r, width: R * 2, height: r * 2, borderRadius: R }]} />
      )}
      {outils.map((o, i) => (
        <Animated.View key={o.id} style={[st.pastille, { transform: [{ translateX: trajets[i]!.x }, { translateY: trajets[i]!.y }, { scale: trajets[i]!.echelle }] }]}>
          <Animated.View style={{ transform: [{ scaleX: tour.interpolate({ inputRange: PAS, outputRange: PAS.map((k) => Math.cos(2 * Math.PI * (k + i / outils.length))) }) }] }}>
            <SvgXml xml={logoOutil(o.id)!} width={22} height={22} />
          </Animated.View>
        </Animated.View>
      ))}
      <View style={st.legende}>
        <Text style={st.surtitre}>CONNECTÉ À VOS OUTILS</Text>
        <Text style={st.titre}>TRIX travaille là où votre équipe travaille.</Text>
      </View>
    </View>
  );
}

const st = StyleSheet.create({
  panneau: { borderRadius: 24, overflow: "hidden", backgroundColor: "#0F172A" },
  anneau: { position: "absolute", borderWidth: 1, borderColor: "rgba(56,189,248,0.55)" },
  pastille: {
    position: "absolute",
    left: 0,
    top: 0,
    width: 44,
    height: 44,
    borderRadius: 22,
    backgroundColor: "rgba(255,255,255,0.96)",
    alignItems: "center",
    justifyContent: "center",
    shadowColor: C.ciel,
    shadowOpacity: 0.6,
    shadowRadius: 10,
    shadowOffset: { width: 0, height: 0 },
    elevation: 6,
  },
  legende: { position: "absolute", left: 18, right: 18, bottom: 16 },
  surtitre: { color: C.ciel, fontSize: 11, fontWeight: "700", letterSpacing: 1 },
  titre: { color: "#fff", fontSize: 17, fontWeight: "700", marginTop: 4 },
});
