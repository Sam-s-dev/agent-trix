// Graphiques mobiles (SVG local, aucune bibliothèque de graphiques ni service extérieur).
import { Alert02Icon, ChartIncreaseIcon, InformationCircleIcon } from "@hugeicons/core-free-icons";
import { useEffect, useMemo, useRef, useState } from "react";
import { Animated, Easing, type LayoutChangeEvent, Pressable, StyleSheet, Text, View } from "react-native";
import Svg, { Circle, Defs, G, Line, LinearGradient, Path, Rect, Stop, Text as SvgText } from "react-native-svg";

import { Bouton, Carte, CompteurAnime, Icone, LogoTrix } from "@/components/ui";
import type { Constat } from "@/lib/analyses";
import { type Bloc, lireMarkdown } from "@/lib/format";
import { C, SERIES } from "@/lib/theme";

function useLargeur(defaut = 300) {
  const [l, setL] = useState(defaut);
  return [l, (e: LayoutChangeEvent) => setL(e.nativeEvent.layout.width)] as const;
}

function graduations(max: number, n = 3): number[] {
  if (max <= 0) return [0];
  const brut = max / n;
  const p = 10 ** Math.floor(Math.log10(brut));
  const pas = [1, 2, 2.5, 5, 10].map((m) => m * p).find((x) => x >= brut) ?? brut;
  return Array.from({ length: Math.ceil(max / pas) + 1 }, (_, i) => i * pas);
}

function courbe(pts: [number, number][]): string {
  if (pts.length < 2) return pts.length ? `M${pts[0]![0]},${pts[0]![1]}` : "";
  let d = `M${pts[0]![0]},${pts[0]![1]}`;
  for (let i = 0; i < pts.length - 1; i++) {
    const p0 = pts[i - 1] ?? pts[i]!;
    const p1 = pts[i]!;
    const p2 = pts[i + 1]!;
    const p3 = pts[i + 2] ?? p2;
    const t = 0.18;
    d += ` C${p1[0] + (p2[0] - p0[0]) * t},${p1[1] + (p2[1] - p0[1]) * t} ${p2[0] - (p3[0] - p1[0]) * t},${p2[1] - (p3[1] - p1[1]) * t} ${p2[0]},${p2[1]}`;
  }
  return d;
}

function useEntree(delai = 0) {
  const v = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    Animated.timing(v, { toValue: 1, duration: 900, delay: delai, easing: Easing.out(Easing.cubic), useNativeDriver: false }).start();
  }, [v, delai]);
  return v;
}

/** Courbe en aire ; toucher un point affiche sa valeur. */
export function Aire({ points, format, hauteur = 190 }: { points: { etiquette: string; detail: string; valeur: number }[]; format: (n: number) => string; hauteur?: number }) {
  const [largeur, surLayout] = useLargeur();
  const [choix, setChoix] = useState<number | null>(null);
  const entree = useEntree(150);
  const M = { h: 12, d: 8, b: 22, g: 56 };
  const max = Math.max(1, ...points.map((p) => p.valeur));
  const grad = graduations(max);
  const plafond = grad.at(-1) || 1;
  const lx = largeur - M.g - M.d;
  const ly = hauteur - M.h - M.b;
  const x = (i: number) => M.g + (points.length < 2 ? lx / 2 : (i / (points.length - 1)) * lx);
  const y = (v: number) => M.h + ly - (v / plafond) * ly;
  const pts = points.map((p, i) => [x(i), y(p.valeur)] as [number, number]);
  const ligne = courbe(pts);
  const aire = pts.length ? `${ligne} L${pts.at(-1)![0]},${M.h + ly} L${pts[0]![0]},${M.h + ly} Z` : "";
  return (
    <View onLayout={surLayout}>
      <Pressable
        onPressIn={(e) => {
          const i = Math.round(((e.nativeEvent.locationX - M.g) / lx) * (points.length - 1));
          setChoix(Math.min(points.length - 1, Math.max(0, i)));
        }}
      >
        <Animated.View style={{ opacity: entree }}>
          <Svg width={largeur} height={hauteur}>
            <Defs>
              <LinearGradient id="aire" x1="0" y1="0" x2="0" y2="1">
                <Stop offset="0" stopColor={C.bleu700} stopOpacity={0.28} />
                <Stop offset="1" stopColor={C.bleu700} stopOpacity={0} />
              </LinearGradient>
            </Defs>
            {grad.map((g) => (
              <G key={g}>
                <Line x1={M.g} x2={largeur - M.d} y1={y(g)} y2={y(g)} stroke="#EEF2F7" />
                <SvgText x={M.g - 8} y={y(g) + 4} fontSize={10} fill={C.texteDiscret} textAnchor="end">{format(g)}</SvgText>
              </G>
            ))}
            <Path d={aire} fill="url(#aire)" />
            <Path d={ligne} stroke={C.bleu700} strokeWidth={2.5} fill="none" strokeLinecap="round" />
            {points.map((p, i) =>
              i % Math.ceil(points.length / 6) === 0 || i === points.length - 1 ? (
                <SvgText key={i} x={x(i)} y={hauteur - 6} fontSize={10} fill={C.texteDiscret} textAnchor="middle">{p.etiquette}</SvgText>
              ) : null,
            )}
            {choix !== null && points[choix] && (
              <>
                <Line x1={x(choix)} x2={x(choix)} y1={M.h} y2={M.h + ly} stroke={C.bleu300} strokeDasharray="3 3" />
                <Circle cx={x(choix)} cy={y(points[choix]!.valeur)} r={5} fill={C.bleu700} stroke="#fff" strokeWidth={2.5} />
              </>
            )}
          </Svg>
        </Animated.View>
      </Pressable>
      {choix !== null && points[choix] && (
        <View style={st.bulle}>
          <Text style={st.bulleDetail}>{points[choix]!.detail}</Text>
          <Text style={st.bulleValeur}>{format(points[choix]!.valeur)}</Text>
        </View>
      )}
    </View>
  );
}

/** Barres empilées (ex. activité de TRIX par statut), légende toujours visible. */
export function BarresEmpilees({ etiquettes, series, hauteur = 160 }: { etiquettes: string[]; series: { nom: string; couleur: string; valeurs: number[] }[]; hauteur?: number }) {
  const [largeur, surLayout] = useLargeur();
  const entree = useEntree(200);
  const totaux = etiquettes.map((_, i) => series.reduce((s, x) => s + (x.valeurs[i] ?? 0), 0));
  const max = Math.max(1, ...totaux);
  const pas = largeur / Math.max(1, etiquettes.length);
  const lb = Math.max(3, Math.min(14, pas * 0.6));
  const ly = hauteur - 20;
  return (
    <View onLayout={surLayout}>
      <View style={st.legende}>
        {series.map((x) => (
          <View key={x.nom} style={st.legendeItem}>
            <View style={[st.legendeCarre, { backgroundColor: x.couleur }]} />
            <Text style={st.legendeTexte}>{x.nom}</Text>
          </View>
        ))}
      </View>
      <Animated.View style={{ opacity: entree, transform: [{ scaleY: entree }], transformOrigin: "bottom" }}>
        <Svg width={largeur} height={hauteur}>
          {etiquettes.map((e, i) => {
            let cumul = 0;
            return (
              <G key={e + i}>
                {series.map((x, k) => {
                  const v = x.valeurs[i] ?? 0;
                  const h = (v / max) * ly;
                  const r = <Rect key={k} x={pas * i + (pas - lb) / 2} y={ly - ((cumul + v) / max) * ly} width={lb} height={Math.max(0, h - (cumul > 0 ? 1.5 : 0))} rx={3} fill={x.couleur} />;
                  cumul += v;
                  return v ? r : null;
                })}
                {i % Math.ceil(etiquettes.length / 5) === 0 && (
                  <SvgText x={pas * i + pas / 2} y={hauteur - 4} fontSize={9} fill={C.texteDiscret} textAnchor="middle">{e}</SvgText>
                )}
              </G>
            );
          })}
        </Svg>
      </Animated.View>
    </View>
  );
}

/** Entonnoir : largeur proportionnelle au montant, taux de passage entre étapes. */
export function Entonnoir({ etapes, format }: { etapes: { etape: string; nom: string; nombre: number; montant: number; gagne: boolean; perdu: boolean }[]; format: (n: number) => string }) {
  const actives = etapes.filter((e) => !e.perdu);
  const max = Math.max(1, ...actives.map((e) => e.montant));
  return (
    <View style={{ gap: 6 }}>
      {actives.map((e, i) => {
        const avant = actives.slice(i).reduce((s, x) => s + x.nombre, 0);
        const apres = actives.slice(i + 1).reduce((s, x) => s + x.nombre, 0);
        return (
          <View key={e.etape}>
            <BandeEntonnoir nom={e.nom} part={Math.max(0.05, e.montant / max)} gagne={e.gagne} valeur={format(e.montant)} nombre={e.nombre} delai={150 + i * 90} />
            {i < actives.length - 1 && avant > 0 && <Text style={st.passage}>↓ {Math.round((apres / avant) * 100)} % passent l'étape</Text>}
          </View>
        );
      })}
    </View>
  );
}

function BandeEntonnoir({ nom, part, gagne, valeur, nombre, delai }: { nom: string; part: number; gagne: boolean; valeur: string; nombre: number; delai: number }) {
  const v = useEntree(delai);
  return (
    <View style={st.bandeLigne}>
      <Text style={st.bandeNom} numberOfLines={1}>{nom}</Text>
      <View style={st.bandePiste}>
        <Animated.View style={[st.bande, { backgroundColor: gagne ? C.succes : C.bleu700, width: v.interpolate({ inputRange: [0, 1], outputRange: ["0%", `${part * 100}%`] }) }]} />
      </View>
      <View style={{ alignItems: "flex-end", width: 78 }}>
        <Text style={st.bandeValeur}>{valeur}</Text>
        <Text style={st.bandeNombre}>{nombre} opp.</Text>
      </View>
    </View>
  );
}

/** Jauge demi-cercle (un pourcentage). */
export function Jauge({ valeur, libelle }: { valeur: number | null; libelle: string }) {
  const R = 70;
  const long = Math.PI * R;
  const part = Math.min(100, Math.max(0, valeur ?? 0)) / 100;
  return (
    <View style={{ alignItems: "center" }}>
      <Svg width={180} height={104}>
        <Path d="M20,94 A70,70 0 0 1 160,94" stroke="#EEF2F7" strokeWidth={14} fill="none" strokeLinecap="round" />
        <Path d="M20,94 A70,70 0 0 1 160,94" stroke={C.bleu700} strokeWidth={14} fill="none" strokeLinecap="round" strokeDasharray={`${part * long} ${long}`} />
        <SvgText x={90} y={86} fontSize={24} fontWeight="800" fill={C.texte} textAnchor="middle">{valeur === null ? "—" : `${valeur} %`}</SvgText>
      </Svg>
      <Text style={st.jaugeTexte}>{valeur === null ? "Pas encore d'affaire conclue" : libelle}</Text>
    </View>
  );
}

/** Anneau de répartition, toujours avec libellés et valeurs (jamais la couleur seule). */
export function Anneau({ parts, format, titreCentre }: { parts: { nom: string; valeur: number }[]; format: (n: number) => string; titreCentre: string }) {
  const R = 58;
  const CIRC = 2 * Math.PI * R;
  const tri = [...parts].sort((a, b) => b.valeur - a.valeur);
  const liste = tri.length <= 7 ? tri : [...tri.slice(0, 6), { nom: "Autres", valeur: tri.slice(6).reduce((s, p) => s + p.valeur, 0) }];
  const total = liste.reduce((s, p) => s + p.valeur, 0);
  let cumul = 0;
  return (
    <View style={{ alignItems: "center", gap: 12 }}>
      <Svg width={160} height={160}>
        <Circle cx={80} cy={80} r={R} stroke="#EEF2F7" strokeWidth={18} fill="none" />
        {liste.map((p, i) => {
          const part = total ? p.valeur / total : 0;
          const arc = (
            <Circle key={p.nom} cx={80} cy={80} r={R} stroke={SERIES[i]} strokeWidth={18} fill="none" strokeDasharray={`${Math.max(0, part * CIRC - 2)} ${CIRC}`} strokeDashoffset={-cumul * CIRC} rotation={-90} origin="80, 80" />
          );
          cumul += part;
          return arc;
        })}
        <SvgText x={80} y={80} fontSize={14} fontWeight="800" fill={C.texte} textAnchor="middle">{format(total)}</SvgText>
        <SvgText x={80} y={97} fontSize={9} fill={C.texteDiscret} textAnchor="middle">{titreCentre}</SvgText>
      </Svg>
      <View style={{ alignSelf: "stretch", gap: 6 }}>
        {liste.map((p, i) => (
          <View key={p.nom} style={st.anneauLigne}>
            <View style={[st.legendeCarre, { backgroundColor: SERIES[i] }]} />
            <Text style={{ flex: 1, color: C.texte }} numberOfLines={1}>{p.nom}</Text>
            <Text style={{ fontWeight: "700", color: C.texte }}>{format(p.valeur)}</Text>
            <Text style={{ width: 40, textAlign: "right", color: C.texteDiscret }}>{total ? Math.round((p.valeur / total) * 100) : 0} %</Text>
          </View>
        ))}
      </View>
    </View>
  );
}

/** Indicateur : valeur animée, évolution, mini-courbe. */
export function TuileKpi({ titre, valeur, format, precedent, detail, serie, icone }: { titre: string; valeur: number | null; format: (n: number) => string; precedent?: number | null; detail?: string; serie?: number[]; icone: Parameters<typeof Icone>[0]["icone"] }) {
  const evolution = useMemo(() => {
    if (precedent == null || valeur == null) return null;
    if (precedent === 0) return valeur > 0 ? 100 : null; // 0 contre 0 : pas d'évolution à montrer
    return Math.round(((valeur - precedent) / precedent) * 100);
  }, [valeur, precedent]);
  const trace = useMemo(() => {
    const s = serie ?? [];
    if (s.length < 2 || Math.max(...s) === 0) return "";
    const m = Math.max(...s);
    return courbe(s.map((v, i) => [(i / (s.length - 1)) * 100, 24 - (v / m) * 20]));
  }, [serie]);
  return (
    <Carte style={st.kpi}>
      <View style={st.kpiTete}>
        <View style={st.kpiIcone}><Icone icone={icone} taille={16} couleur={C.bleu700} /></View>
        <Text style={st.kpiTitre} numberOfLines={2}>{titre}</Text>
      </View>
      {valeur === null ? <Text style={st.kpiValeur}>—</Text> : <CompteurAnime valeur={valeur} format={format} style={st.kpiValeur} />}
      <View style={st.kpiBas}>
        {evolution !== null && (
          <Text style={[st.kpiEvo, evolution >= 0 ? { backgroundColor: C.succesFond, color: C.succes } : { backgroundColor: C.dangerFond, color: C.danger }]}>
            {evolution >= 0 ? "▲" : "▼"} {Math.abs(evolution)} %
          </Text>
        )}
        {detail && <Text style={st.kpiDetail} numberOfLines={1}>{detail}</Text>}
      </View>
      {!!trace && (
        <Svg width="100%" height={26} viewBox="0 0 100 26" preserveAspectRatio="none" style={{ marginTop: 6 }}>
          <Path d={trace} stroke={C.bleu400} strokeWidth={2} fill="none" vectorEffect="non-scaling-stroke" />
        </Svg>
      )}
    </Carte>
  );
}

const ICONES_CONSTAT = { positif: ChartIncreaseIcon, alerte: Alert02Icon, info: InformationCircleIcon };

/** « Ce que TRIX remarque » : constats calculés à partir des chiffres. */
export function Constats({ constats, onAnalyse }: { constats: Constat[]; onAnalyse: () => void }) {
  return (
    <Carte style={{ backgroundColor: C.surfaceBleue, borderColor: C.bordureBleue }}>
      <View style={st.constatsTete}>
        <LogoTrix taille={32} vivant />
        <View style={{ flex: 1 }}>
          <Text style={st.constatsTitre}>Ce que TRIX remarque</Text>
          <Text style={st.kpiDetail}>Constats calculés à partir de vos chiffres</Text>
        </View>
      </View>
      {constats.length === 0 ? (
        <Text style={st.kpiDetail}>Pas encore assez de données : les constats apparaîtront avec vos premières opportunités.</Text>
      ) : (
        constats.map((c) => (
          <View key={c.titre} style={st.constat}>
            <View style={[st.constatIcone, c.genre === "positif" ? { backgroundColor: C.succesFond } : c.genre === "alerte" ? { backgroundColor: C.alerteFond } : null]}>
              <Icone icone={ICONES_CONSTAT[c.genre]} taille={15} couleur={c.genre === "positif" ? C.succes : c.genre === "alerte" ? C.alerte : C.bleu700} />
            </View>
            <View style={{ flex: 1 }}>
              <Text style={st.constatTitre}>{c.titre}</Text>
              <Text style={st.constatTexte}>{c.texte}</Text>
            </View>
          </View>
        ))
      )}
      <View style={{ marginTop: 12 }}>
        <Bouton titre="Analyse de TRIX" onPress={onAnalyse} petit />
      </View>
    </Carte>
  );
}

/** Réponse de TRIX mise en forme (texte simple : rien n'est exécuté). */
export function Markdown({ texte, couleur = C.texte }: { texte: string; couleur?: string }) {
  const blocs: Bloc[] = useMemo(() => lireMarkdown(texte), [texte]);
  const seg = (b: { segments: { texte: string; gras?: boolean; italique?: boolean }[] }) =>
    b.segments.map((x, i) => (
      <Text key={i} style={[x.gras && { fontWeight: "700" }, x.italique && { fontStyle: "italic" }]}>{x.texte}</Text>
    ));
  return (
    <View style={{ gap: 6 }}>
      {blocs.map((b, i) =>
        b.type === "tableau" ? (
          <View key={i} style={st.mdTableau}>
            {b.lignes.map((l, j) => (
              <View key={j} style={[st.mdLigne, j === 0 && { backgroundColor: C.bleu50 }]}>
                {l.map((c, k) => (
                  <Text key={k} style={[st.mdCellule, j === 0 && { fontWeight: "700" }]}>{c}</Text>
                ))}
              </View>
            ))}
          </View>
        ) : b.type === "puce" ? (
          <View key={i} style={{ flexDirection: "row", gap: 6 }}>
            <Text style={{ color: couleur }}>{b.numero ? `${b.numero}.` : "•"}</Text>
            <Text style={{ flex: 1, color: couleur, lineHeight: 20 }}>{seg(b)}</Text>
          </View>
        ) : (
          <Text key={i} style={{ color: couleur, lineHeight: 20, fontWeight: b.type === "titre" ? "700" : "400" }}>{seg(b)}</Text>
        ),
      )}
    </View>
  );
}

const st = StyleSheet.create({
  bulle: { position: "absolute", top: 0, right: 0, backgroundColor: C.texte, borderRadius: 10, paddingHorizontal: 10, paddingVertical: 6 },
  bulleDetail: { color: "#CBD5E1", fontSize: 11, textTransform: "capitalize" },
  bulleValeur: { color: "#fff", fontWeight: "700", fontSize: 13 },
  legende: { flexDirection: "row", flexWrap: "wrap", gap: 12, marginBottom: 8 },
  legendeItem: { flexDirection: "row", alignItems: "center", gap: 6 },
  legendeCarre: { width: 10, height: 10, borderRadius: 3 },
  legendeTexte: { fontSize: 12, color: C.texteDoux },
  passage: { textAlign: "center", fontSize: 11, color: C.texteDiscret, marginTop: 2 },
  bandeLigne: { flexDirection: "row", alignItems: "center", gap: 10 },
  bandeNom: { width: 78, fontSize: 12, color: C.texteDoux },
  bandePiste: { flex: 1, height: 24, alignItems: "center", justifyContent: "center" },
  bande: { height: 24, borderRadius: 7 },
  bandeValeur: { fontSize: 12, fontWeight: "700", color: C.texte },
  bandeNombre: { fontSize: 10, color: C.texteDiscret },
  jaugeTexte: { marginTop: -4, fontSize: 12, color: C.texteDiscret },
  anneauLigne: { flexDirection: "row", alignItems: "center", gap: 8 },
  kpi: { flex: 1, minWidth: 150, padding: 14 },
  kpiTete: { flexDirection: "row", alignItems: "center", gap: 8 },
  kpiIcone: { width: 28, height: 28, borderRadius: 8, backgroundColor: C.bleu50, alignItems: "center", justifyContent: "center" },
  kpiTitre: { flex: 1, fontSize: 12, fontWeight: "600", color: C.texteDoux },
  kpiValeur: { marginTop: 10, fontSize: 21, fontWeight: "800", color: C.texte },
  kpiBas: { flexDirection: "row", alignItems: "center", gap: 6, marginTop: 4 },
  kpiEvo: { fontSize: 11, fontWeight: "700", paddingHorizontal: 7, paddingVertical: 2, borderRadius: 999, overflow: "hidden" },
  kpiDetail: { fontSize: 12, color: C.texteDiscret, flexShrink: 1 },
  constatsTete: { flexDirection: "row", alignItems: "center", gap: 10, marginBottom: 10 },
  constatsTitre: { fontSize: 16, fontWeight: "800", color: C.texte },
  constat: { flexDirection: "row", gap: 10, backgroundColor: "rgba(255,255,255,0.9)", borderRadius: 12, padding: 10, marginTop: 8, borderWidth: 1, borderColor: C.bordure },
  constatIcone: { width: 28, height: 28, borderRadius: 8, backgroundColor: C.bleu50, alignItems: "center", justifyContent: "center" },
  constatTitre: { fontSize: 13, fontWeight: "700", color: C.texte },
  constatTexte: { fontSize: 13, color: C.texteDoux, marginTop: 2 },
  mdTableau: { borderWidth: 1, borderColor: C.bordureBleue, borderRadius: 8, overflow: "hidden" },
  mdLigne: { flexDirection: "row", borderTopWidth: 1, borderTopColor: C.bordureBleue },
  mdCellule: { flex: 1, padding: 6, fontSize: 12, color: C.texte },
});
