// Briques d'interface (charte 1) et leurs animations (pilote natif : fluide même chargé).
import { HugeiconsIcon } from "@hugeicons/react-native";
import { LinearGradient } from "expo-linear-gradient";
import { type ReactNode, useEffect, useRef, useState } from "react";
import {
  ActivityIndicator,
  Animated,
  Easing,
  Image,
  Pressable,
  StyleSheet,
  Text,
  TextInput,
  type ColorValue,
  type StyleProp,
  type TextInputProps,
  View,
  type ViewStyle,
} from "react-native";

import { C, DEGRADE, OMBRE } from "@/lib/theme";

type IconeHuge = Parameters<typeof HugeiconsIcon>[0]["icon"];

export function Icone({ icone, taille = 20, couleur = C.texteDoux }: { icone: IconeHuge; taille?: number; couleur?: ColorValue }) {
  return <HugeiconsIcon icon={icone} size={taille} color={couleur as string} />;
}

/** Apparition en douceur (glisse vers le haut), avec un délai pour les cascades. */
export function Apparition({ children, delai = 0, style }: { children: ReactNode; delai?: number; style?: ViewStyle }) {
  const v = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    Animated.timing(v, { toValue: 1, duration: 520, delay: delai, easing: Easing.out(Easing.cubic), useNativeDriver: true }).start();
  }, [v, delai]);
  return (
    <Animated.View style={[style, { opacity: v, transform: [{ translateY: v.interpolate({ inputRange: [0, 1], outputRange: [14, 0] }) }] }]}>
      {children}
    </Animated.View>
  );
}

/** Zone touchable qui s'enfonce légèrement au toucher. */
export function Pressoir({ children, onPress, style, desactive }: { children: ReactNode; onPress?: () => void; style?: StyleProp<ViewStyle>; desactive?: boolean }) {
  const echelle = useRef(new Animated.Value(1)).current;
  const vers = (n: number) => Animated.spring(echelle, { toValue: n, useNativeDriver: true, speed: 40, bounciness: 6 }).start();
  return (
    <Pressable onPress={onPress} disabled={desactive || !onPress} onPressIn={() => vers(0.97)} onPressOut={() => vers(1)}>
      <Animated.View style={[style, { transform: [{ scale: echelle }] }, desactive && { opacity: 0.5 }]}>{children}</Animated.View>
    </Pressable>
  );
}

export function Carte({ children, style, onPress }: { children: ReactNode; style?: ViewStyle; onPress?: () => void }) {
  const contenu = <View style={[s.carte, style]}>{children}</View>;
  return onPress ? <Pressoir onPress={onPress}>{contenu}</Pressoir> : contenu;
}

export function Bouton({
  titre,
  onPress,
  genre = "primaire",
  icone,
  chargement,
  desactive,
  petit,
}: {
  titre: string;
  onPress: () => void;
  genre?: "primaire" | "secondaire" | "danger" | "fantome";
  icone?: IconeHuge;
  chargement?: boolean;
  desactive?: boolean;
  petit?: boolean;
}) {
  const couleurTexte = genre === "primaire" ? "#fff" : genre === "danger" ? C.danger : genre === "fantome" ? C.texteDoux : C.texte;
  const interieur = (
    <View style={[s.boutonInterieur, petit && { minHeight: 36, paddingHorizontal: 12 }]}>
      {chargement ? (
        <ActivityIndicator color={couleurTexte} />
      ) : (
        <>
          {icone && <Icone icone={icone} taille={petit ? 16 : 18} couleur={couleurTexte} />}
          <Text style={[s.boutonTexte, { color: couleurTexte }, petit && { fontSize: 13 }]}>{titre}</Text>
        </>
      )}
    </View>
  );
  return (
    <Pressoir onPress={onPress} desactive={desactive || chargement}>
      {genre === "primaire" ? (
        <LinearGradient colors={DEGRADE} start={{ x: 0, y: 0 }} end={{ x: 1, y: 1 }} style={[s.bouton, s.ombreBleue]}>
          {interieur}
        </LinearGradient>
      ) : (
        <View style={[s.bouton, genre === "secondaire" && s.boutonSecondaire, genre === "danger" && s.boutonDanger]}>{interieur}</View>
      )}
    </Pressoir>
  );
}

export function Champ({ libelle, ...props }: TextInputProps & { libelle?: string }) {
  const [focus, setFocus] = useState(false);
  return (
    <View style={{ gap: 6 }}>
      {libelle && <Text style={s.libelle}>{libelle}</Text>}
      <TextInput
        placeholderTextColor="#94A3B8"
        {...props}
        onFocus={(e) => {
          setFocus(true);
          props.onFocus?.(e);
        }}
        onBlur={(e) => {
          setFocus(false);
          props.onBlur?.(e);
        }}
        style={[s.champ, focus && s.champFocus, props.multiline && { minHeight: 90, textAlignVertical: "top", paddingTop: 12 }, props.style]}
      />
    </View>
  );
}

export function Pastille({ texte, genre = "info" }: { texte: string; genre?: "info" | "succes" | "alerte" | "danger" | "neutre" }) {
  const couleurs = {
    info: [C.bleu50, C.bleu700],
    succes: [C.succesFond, C.succes],
    alerte: [C.alerteFond, C.alerte],
    danger: [C.dangerFond, C.danger],
    neutre: [C.surface, C.texteDiscret],
  }[genre];
  return (
    <View style={[s.pastille, { backgroundColor: couleurs[0] }]}>
      <View style={[s.point, { backgroundColor: couleurs[1] }]} />
      <Text style={[s.pastilleTexte, { color: couleurs[1] }]}>{texte}</Text>
    </View>
  );
}

/** Bloc de chargement qui scintille doucement. */
export function Squelette({ hauteur = 60, style }: { hauteur?: number; style?: ViewStyle }) {
  const v = useRef(new Animated.Value(0.5)).current;
  useEffect(() => {
    const boucle = Animated.loop(
      Animated.sequence([
        Animated.timing(v, { toValue: 1, duration: 700, useNativeDriver: true }),
        Animated.timing(v, { toValue: 0.5, duration: 700, useNativeDriver: true }),
      ]),
    );
    boucle.start();
    return () => boucle.stop();
  }, [v]);
  return <Animated.View style={[{ height: hauteur, borderRadius: 14, backgroundColor: C.bleu100, opacity: v }, style]} />;
}

/** Écran vide honnête : aucune donnée inventée, une invitation claire. */
export function EtatVide({ icone, titre, texte, children }: { icone: IconeHuge; titre: string; texte?: string; children?: ReactNode }) {
  const v = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    const boucle = Animated.loop(
      Animated.sequence([
        Animated.timing(v, { toValue: 1, duration: 2000, easing: Easing.inOut(Easing.sin), useNativeDriver: true }),
        Animated.timing(v, { toValue: 0, duration: 2000, easing: Easing.inOut(Easing.sin), useNativeDriver: true }),
      ]),
    );
    boucle.start();
    return () => boucle.stop();
  }, [v]);
  return (
    <Apparition style={s.vide}>
      <Animated.View style={[s.videHalo, { transform: [{ translateY: v.interpolate({ inputRange: [0, 1], outputRange: [0, -5] }) }] }]}>
        <Icone icone={icone} taille={28} couleur={C.bleu700} />
      </Animated.View>
      <Text style={s.videTitre}>{titre}</Text>
      {texte && <Text style={s.videTexte}>{texte}</Text>}
      {children && <View style={{ marginTop: 16 }}>{children}</View>}
    </Apparition>
  );
}

const LOGO = require("../../assets/trix-logo.png");

/** L'emblème de TRIX ; « vivant » : il tourne doucement. */
export function LogoTrix({ taille = 40, vivant = false, rond = false }: { taille?: number; vivant?: boolean; rond?: boolean }) {
  const v = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    if (!vivant) return;
    const boucle = Animated.loop(Animated.timing(v, { toValue: 1, duration: 14000, easing: Easing.linear, useNativeDriver: true }));
    boucle.start();
    return () => boucle.stop();
  }, [v, vivant]);
  return (
    <View style={[s.logo, { width: taille, height: taille, borderRadius: rond ? taille / 2 : taille * 0.28 }]}>
      <Animated.Image
        source={LOGO}
        style={{ width: taille * 0.82, height: taille * 0.82, transform: [{ rotate: v.interpolate({ inputRange: [0, 1], outputRange: ["0deg", "360deg"] }) }] }}
        resizeMode="contain"
      />
    </View>
  );
}

/** Chiffre qui défile jusqu'à sa valeur. */
export function CompteurAnime({ valeur, format, style }: { valeur: number; format?: (n: number) => string; style?: object }) {
  const [affiche, setAffiche] = useState(0);
  const anim = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    const id = anim.addListener(({ value }) => setAffiche(Math.round(value)));
    Animated.timing(anim, { toValue: valeur, duration: 1000, easing: Easing.out(Easing.quad), useNativeDriver: false }).start();
    return () => anim.removeListener(id);
  }, [anim, valeur]);
  return <Text style={style}>{format ? format(affiche) : affiche.toLocaleString("fr-FR")}</Text>;
}

export function Titre({ texte, sous }: { texte: string; sous?: string }) {
  return (
    <View style={{ marginBottom: 12 }}>
      <Text style={s.titre}>{texte}</Text>
      {sous && <Text style={s.sousTitre}>{sous}</Text>}
    </View>
  );
}

export const IMAGE_HOLOGRAMME = require("../../assets/trix-hologramme.jpg");
export { Image };

export const s = StyleSheet.create({
  carte: { backgroundColor: C.blanc, borderRadius: 18, borderWidth: 1, borderColor: C.bordure, padding: 16, ...OMBRE },
  bouton: { borderRadius: 12, overflow: "hidden" },
  ombreBleue: { shadowColor: C.bleu700, shadowOpacity: 0.25, shadowRadius: 12, shadowOffset: { width: 0, height: 6 }, elevation: 4 },
  boutonInterieur: { minHeight: 46, flexDirection: "row", alignItems: "center", justifyContent: "center", gap: 8, paddingHorizontal: 18 },
  boutonTexte: { fontWeight: "700", fontSize: 15 },
  boutonSecondaire: { backgroundColor: C.blanc, borderWidth: 1, borderColor: C.bordure },
  boutonDanger: { backgroundColor: C.blanc, borderWidth: 1, borderColor: "#FECACA" },
  libelle: { fontSize: 13, fontWeight: "600", color: C.texte },
  champ: { minHeight: 48, borderWidth: 1, borderColor: C.bordure, borderRadius: 12, paddingHorizontal: 14, fontSize: 15, color: C.texte, backgroundColor: C.blanc },
  champFocus: { borderColor: C.bleu700, shadowColor: C.bleu700, shadowOpacity: 0.15, shadowRadius: 6, shadowOffset: { width: 0, height: 0 } },
  pastille: { flexDirection: "row", alignItems: "center", gap: 6, paddingHorizontal: 10, paddingVertical: 3, borderRadius: 999, alignSelf: "flex-start" },
  point: { width: 6, height: 6, borderRadius: 3 },
  pastilleTexte: { fontSize: 12, fontWeight: "700" },
  vide: { alignItems: "center", paddingVertical: 40, paddingHorizontal: 20 },
  videHalo: { width: 64, height: 64, borderRadius: 20, backgroundColor: C.bleu50, borderWidth: 1, borderColor: C.bordureBleue, alignItems: "center", justifyContent: "center", marginBottom: 14 },
  videTitre: { fontSize: 16, fontWeight: "700", color: C.texte, textAlign: "center" },
  videTexte: { marginTop: 6, fontSize: 14, color: C.texteDiscret, textAlign: "center", maxWidth: 300 },
  logo: { backgroundColor: "#fff", alignItems: "center", justifyContent: "center", borderWidth: 1, borderColor: C.bordureBleue, overflow: "hidden" },
  titre: { fontSize: 17, fontWeight: "800", color: C.texte },
  sousTitre: { fontSize: 12, color: C.texteDiscret, marginTop: 2 },
});
