// CRM mobile : contacts (et prospects), entreprises, opportunités par étape.
import { Add01Icon, Building03Icon, ChartIncreaseIcon, Search01Icon, UserGroupIcon } from "@hugeicons/core-free-icons";
import { useCallback, useEffect, useMemo, useState } from "react";
import { FlatList, Modal, Pressable, RefreshControl, ScrollView, StyleSheet, Text, View } from "react-native";

import { Apparition, Bouton, Carte, Champ, EtatVide, Icone, Pastille, Pressoir, Squelette } from "@/components/ui";
import { api, ErreurApi, json } from "@/lib/api";
import { gnf, gnfCompact, initiales } from "@/lib/format";
import { C } from "@/lib/theme";

interface Entreprise { id: string; name: string; sector: string; city: string; email: string | null; phone: string | null }
interface Contact { id: string; company_id: string | null; full_name: string; job_title: string; email: string | null; phone: string | null; lifecycle_stage: "prospect" | "client" | "ancien_client"; consent: "inconnu" | "oui" | "non" }
interface Opportunite { id: string; title: string; company_id: string | null; product_id: string; stage_id: string; amount_gnf: number }
interface Etape { id: string; name: string; default_probability: number; is_won: boolean; is_lost: boolean }
interface Produit { id: string; name: string }

const CYCLES = { prospect: "Prospect", client: "Client", ancien_client: "Ancien client" };
const CONSENT = { inconnu: ["À demander", "neutre"], oui: ["Accepté", "succes"], non: ["Refusé", "danger"] } as const;
const nettoyer = (o: Record<string, unknown>) => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== "" && v != null));

function Feuille({ visible, titre, onFermer, children }: { visible: boolean; titre: string; onFermer: () => void; children: React.ReactNode }) {
  return (
    <Modal visible={visible} transparent animationType="slide" onRequestClose={onFermer}>
      <Pressable style={st.voile} onPress={onFermer}>
        <Pressable style={st.feuille} onPress={() => undefined}>
          <Text style={st.feuilleTitre}>{titre}</Text>
          <ScrollView contentContainerStyle={{ gap: 12 }} keyboardShouldPersistTaps="handled">{children}</ScrollView>
        </Pressable>
      </Pressable>
    </Modal>
  );
}

function Choix<T extends string>({ options, valeur, onChange }: { options: { valeur: T; libelle: string }[]; valeur: T; onChange: (v: T) => void }) {
  return (
    <View style={st.choix}>
      {options.map((o) => (
        <Pressoir key={o.valeur} onPress={() => onChange(o.valeur)} style={[st.choixItem, valeur === o.valeur && st.choixActif]}>
          <Text style={[{ fontSize: 13, color: C.texteDoux }, valeur === o.valeur && { color: C.bleu700, fontWeight: "700" }]}>{o.libelle}</Text>
        </Pressoir>
      ))}
    </View>
  );
}

// ------------------------------------------------------------------------------- contacts
export function Contacts({ peutEcrire, cycle }: { peutEcrire: boolean; cycle?: "prospect" }) {
  const [contacts, setContacts] = useState<Contact[] | null>(null);
  const [entreprises, setEntreprises] = useState<Entreprise[]>([]);
  const [q, setQ] = useState("");
  const [ouvert, setOuvert] = useState(false);
  const [erreur, setErreur] = useState("");
  const [enCours, setEnCours] = useState(false);
  const vide = { full_name: "", email: "", phone: "", job_title: "", company_id: "", consent: "inconnu", consent_source: "", lifecycle_stage: cycle ?? "prospect" };
  const [f, setF] = useState(vide);

  const charger = useCallback(async () => {
    const p = new URLSearchParams({ limite: "200" });
    if (cycle) p.set("cycle", cycle);
    if (q.trim()) p.set("q", q.trim());
    const [c, e] = await Promise.all([api<Contact[]>(`/crm/contacts?${p}`).catch(() => []), api<Entreprise[]>("/crm/entreprises?limite=200").catch(() => [])]);
    setContacts(c);
    setEntreprises(e);
  }, [cycle, q]);

  useEffect(() => {
    const t = setTimeout(charger, 300);
    return () => clearTimeout(t);
  }, [charger]);

  const nomEntreprise = useMemo(() => new Map(entreprises.map((e) => [e.id, e.name])), [entreprises]);

  async function creer() {
    setEnCours(true);
    setErreur("");
    try {
      await api("/crm/contacts", json(nettoyer({ ...f, consent_source: f.consent === "oui" ? f.consent_source : "" })));
      setOuvert(false);
      setF(vide);
      await charger();
    } catch (e) {
      setErreur(e instanceof ErreurApi ? e.message : "Erreur.");
    }
    setEnCours(false);
  }

  return (
    <View style={{ flex: 1 }}>
      <View style={st.barre}>
        <View style={{ flex: 1 }}><Champ value={q} onChangeText={setQ} placeholder="Rechercher un nom…" /></View>
        {peutEcrire && <Bouton titre="" icone={Add01Icon} onPress={() => setOuvert(true)} />}
      </View>
      {!contacts ? (
        <View style={{ padding: 16, gap: 10 }}>{[1, 2, 3, 4].map((i) => <Squelette key={i} hauteur={70} />)}</View>
      ) : (
        <FlatList
          data={contacts}
          keyExtractor={(c) => c.id}
          contentContainerStyle={{ padding: 16, paddingTop: 4, gap: 10, flexGrow: 1 }}
          refreshControl={<RefreshControl refreshing={false} onRefresh={charger} tintColor={C.bleu700} />}
          ListEmptyComponent={<EtatVide icone={UserGroupIcon} titre={q ? "Aucun résultat" : cycle ? "Aucun prospect pour l'instant" : "Aucun contact pour l'instant"} texte={q ? undefined : "Ajoutez votre premier contact avec le bouton +."} />}
          renderItem={({ item: c, index }) => (
            <Apparition delai={Math.min(index, 10) * 35}>
              <Carte style={st.ligne}>
                <View style={st.avatar}><Text style={st.avatarTexte}>{initiales(c.full_name)}</Text></View>
                <View style={{ flex: 1, gap: 2 }}>
                  <Text style={st.nom}>{c.full_name}</Text>
                  <Text style={st.sous} numberOfLines={1}>{[c.job_title, c.company_id && nomEntreprise.get(c.company_id)].filter(Boolean).join(" · ") || c.email || "—"}</Text>
                  <View style={{ flexDirection: "row", gap: 6, marginTop: 4 }}>
                    <Pastille texte={CYCLES[c.lifecycle_stage]} />
                    <Pastille texte={CONSENT[c.consent][0]} genre={CONSENT[c.consent][1]} />
                  </View>
                </View>
              </Carte>
            </Apparition>
          )}
        />
      )}
      <Feuille visible={ouvert} titre={cycle ? "Nouveau prospect" : "Nouveau contact"} onFermer={() => setOuvert(false)}>
        <Champ libelle="Nom complet *" value={f.full_name} onChangeText={(v) => setF({ ...f, full_name: v })} />
        <Champ libelle="E-mail" value={f.email} onChangeText={(v) => setF({ ...f, email: v })} keyboardType="email-address" autoCapitalize="none" />
        <Champ libelle="Téléphone" value={f.phone} onChangeText={(v) => setF({ ...f, phone: v })} keyboardType="phone-pad" placeholder="+224…" />
        <Champ libelle="Poste" value={f.job_title} onChangeText={(v) => setF({ ...f, job_title: v })} />
        {entreprises.length > 0 && (
          <>
            <Text style={st.libelle}>Entreprise</Text>
            <Choix options={[{ valeur: "", libelle: "Aucune" }, ...entreprises.map((e) => ({ valeur: e.id, libelle: e.name }))]} valeur={f.company_id} onChange={(v) => setF({ ...f, company_id: v })} />
          </>
        )}
        <Text style={st.libelle}>Consentement à être contacté</Text>
        <Choix options={[{ valeur: "inconnu", libelle: "À demander" }, { valeur: "oui", libelle: "Accepté" }, { valeur: "non", libelle: "Refusé" }]} valeur={f.consent} onChange={(v) => setF({ ...f, consent: v })} />
        {f.consent === "oui" && <Champ libelle="Source du consentement *" value={f.consent_source} onChangeText={(v) => setF({ ...f, consent_source: v })} placeholder="Formulaire, salon…" />}
        {!!erreur && <Text style={{ color: C.danger }}>{erreur}</Text>}
        <Bouton titre="Ajouter" onPress={creer} chargement={enCours} desactive={!f.full_name.trim()} />
      </Feuille>
    </View>
  );
}

// ------------------------------------------------------------------------------- entreprises
export function Entreprises({ peutEcrire }: { peutEcrire: boolean }) {
  const [liste, setListe] = useState<Entreprise[] | null>(null);
  const [ouvert, setOuvert] = useState(false);
  const [f, setF] = useState({ name: "", sector: "", city: "", phone: "", email: "" });
  const [erreur, setErreur] = useState("");
  const charger = useCallback(async () => setListe(await api<Entreprise[]>("/crm/entreprises?limite=200").catch(() => [])), []);
  useEffect(() => {
    charger();
  }, [charger]);

  async function creer() {
    setErreur("");
    try {
      await api("/crm/entreprises", json(nettoyer(f)));
      setOuvert(false);
      setF({ name: "", sector: "", city: "", phone: "", email: "" });
      await charger();
    } catch (e) {
      setErreur(e instanceof ErreurApi ? e.message : "Erreur.");
    }
  }

  return (
    <View style={{ flex: 1 }}>
      {peutEcrire && <View style={st.barre}><View style={{ flex: 1 }} /><Bouton titre="Nouvelle entreprise" icone={Add01Icon} onPress={() => setOuvert(true)} petit /></View>}
      {!liste ? (
        <View style={{ padding: 16, gap: 10 }}>{[1, 2, 3].map((i) => <Squelette key={i} hauteur={80} />)}</View>
      ) : (
        <FlatList
          data={liste}
          keyExtractor={(e) => e.id}
          contentContainerStyle={{ padding: 16, paddingTop: 4, gap: 10, flexGrow: 1 }}
          ListEmptyComponent={<EtatVide icone={Building03Icon} titre="Aucune entreprise pour l'instant" texte="Les entreprises sont visibles par toute l'équipe commerciale, pour éviter les doublons." />}
          renderItem={({ item: e, index }) => (
            <Apparition delai={Math.min(index, 10) * 35}>
              <Carte style={st.ligne}>
                <View style={[st.avatar, { backgroundColor: C.bleu700, borderColor: C.bleu700 }]}><Text style={[st.avatarTexte, { color: "#fff" }]}>{initiales(e.name)}</Text></View>
                <View style={{ flex: 1 }}>
                  <Text style={st.nom}>{e.name}</Text>
                  <Text style={st.sous}>{[e.sector, e.city].filter(Boolean).join(" · ") || "Secteur et ville à compléter"}</Text>
                </View>
              </Carte>
            </Apparition>
          )}
        />
      )}
      <Feuille visible={ouvert} titre="Nouvelle entreprise" onFermer={() => setOuvert(false)}>
        <Champ libelle="Nom *" value={f.name} onChangeText={(v) => setF({ ...f, name: v })} />
        <Champ libelle="Secteur" value={f.sector} onChangeText={(v) => setF({ ...f, sector: v })} />
        <Champ libelle="Ville" value={f.city} onChangeText={(v) => setF({ ...f, city: v })} />
        <Champ libelle="Téléphone" value={f.phone} onChangeText={(v) => setF({ ...f, phone: v })} keyboardType="phone-pad" />
        <Champ libelle="E-mail" value={f.email} onChangeText={(v) => setF({ ...f, email: v })} keyboardType="email-address" autoCapitalize="none" />
        {!!erreur && <Text style={{ color: C.danger }}>{erreur}</Text>}
        <Bouton titre="Ajouter" onPress={creer} desactive={!f.name.trim()} />
      </Feuille>
    </View>
  );
}

// ------------------------------------------------------------------------------- opportunités
export function Opportunites({ peutEcrire }: { peutEcrire: boolean }) {
  const [etapes, setEtapes] = useState<Etape[]>([]);
  const [opps, setOpps] = useState<Opportunite[] | null>(null);
  const [produits, setProduits] = useState<Produit[]>([]);
  const [entreprises, setEntreprises] = useState<Entreprise[]>([]);
  const [filtre, setFiltre] = useState<string>("");
  const [deplacer, setDeplacer] = useState<Opportunite | null>(null);
  const [ouvert, setOuvert] = useState(false);
  const [f, setF] = useState({ title: "", company_id: "", product_id: "", amount_gnf: "" });
  const [erreur, setErreur] = useState("");

  const charger = useCallback(async () => {
    const [e, o, p, c] = await Promise.all([
      api<Etape[]>("/crm/etapes").catch(() => []),
      api<Opportunite[]>("/crm/opportunites?limite=200").catch(() => []),
      api<Produit[]>("/crm/produits").catch(() => []),
      api<Entreprise[]>("/crm/entreprises?limite=200").catch(() => []),
    ]);
    setEtapes(e);
    setOpps(o);
    setProduits(p);
    setEntreprises(c);
    setFiltre((x) => x || e[0]?.id || "");
  }, []);
  useEffect(() => {
    charger();
  }, [charger]);

  const nomEntreprise = useMemo(() => new Map(entreprises.map((e) => [e.id, e.name])), [entreprises]);
  const nomProduit = useMemo(() => new Map(produits.map((p) => [p.id, p.name])), [produits]);
  const parEtape = (id: string) => (opps ?? []).filter((o) => o.stage_id === id);

  async function changerEtape(o: Opportunite, etape: string) {
    setDeplacer(null);
    const avant = o.stage_id;
    setOpps((l) => l!.map((x) => (x.id === o.id ? { ...x, stage_id: etape } : x)));
    try {
      await api(`/crm/opportunites/${o.id}`, json({ stage_id: etape }, "PATCH"));
    } catch {
      setOpps((l) => l!.map((x) => (x.id === o.id ? { ...x, stage_id: avant } : x)));
    }
  }

  async function creer() {
    setErreur("");
    try {
      await api("/crm/opportunites", json(nettoyer({ ...f, amount_gnf: Number(f.amount_gnf) || 0, stage_id: filtre || undefined })));
      setOuvert(false);
      setF({ title: "", company_id: "", product_id: "", amount_gnf: "" });
      await charger();
    } catch (e) {
      setErreur(e instanceof ErreurApi ? e.message : "Erreur.");
    }
  }

  if (!opps) return <View style={{ padding: 16, gap: 10 }}>{[1, 2, 3].map((i) => <Squelette key={i} hauteur={80} />)}</View>;
  const courantes = parEtape(filtre);
  return (
    <View style={{ flex: 1 }}>
      <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={st.etapes}>
        {etapes.map((e) => {
          const l = parEtape(e.id);
          const actif = filtre === e.id;
          return (
            <Pressoir key={e.id} onPress={() => setFiltre(e.id)} style={[st.etape, actif && st.etapeActive]}>
              <Text style={[st.etapeNom, actif && { color: "#fff" }]}>{e.name}</Text>
              <Text style={[st.etapeCompte, actif && { color: "#DBEAFE" }]}>{l.length} · {gnfCompact(l.reduce((s, o) => s + o.amount_gnf, 0))}</Text>
            </Pressoir>
          );
        })}
      </ScrollView>
      <FlatList
        data={courantes}
        keyExtractor={(o) => o.id}
        contentContainerStyle={{ padding: 16, paddingTop: 4, gap: 10, flexGrow: 1 }}
        refreshControl={<RefreshControl refreshing={false} onRefresh={charger} tintColor={C.bleu700} />}
        ListHeaderComponent={peutEcrire && entreprises.length ? <Bouton titre="Nouvelle opportunité" icone={Add01Icon} genre="secondaire" onPress={() => setOuvert(true)} petit /> : undefined}
        ListEmptyComponent={<EtatVide icone={ChartIncreaseIcon} titre="Aucune opportunité à cette étape" texte={entreprises.length ? undefined : "Ajoutez d'abord une entreprise dans « Entreprises »."} />}
        renderItem={({ item: o, index }) => (
          <Apparition delai={index * 40}>
            <Carte onPress={peutEcrire ? () => setDeplacer(o) : undefined}>
              <Text style={st.nom}>{o.title}</Text>
              <Text style={st.sous}>{(o.company_id && nomEntreprise.get(o.company_id)) || "—"} · {nomProduit.get(o.product_id) ?? o.product_id}</Text>
              <Text style={st.montant}>{gnf(o.amount_gnf)}</Text>
              {peutEcrire && <Text style={st.astuce}>Touchez pour changer d'étape</Text>}
            </Carte>
          </Apparition>
        )}
      />
      <Feuille visible={!!deplacer} titre="Déplacer vers…" onFermer={() => setDeplacer(null)}>
        {etapes.map((e) => (
          <Bouton key={e.id} titre={`${e.name} (${e.default_probability} %)`} genre={e.id === deplacer?.stage_id ? "primaire" : "secondaire"} onPress={() => changerEtape(deplacer!, e.id)} />
        ))}
      </Feuille>
      <Feuille visible={ouvert} titre="Nouvelle opportunité" onFermer={() => setOuvert(false)}>
        <Champ libelle="Titre *" value={f.title} onChangeText={(v) => setF({ ...f, title: v })} />
        <Text style={st.libelle}>Entreprise *</Text>
        <Choix options={entreprises.map((e) => ({ valeur: e.id, libelle: e.name }))} valeur={f.company_id} onChange={(v) => setF({ ...f, company_id: v })} />
        <Text style={st.libelle}>Produit *</Text>
        <Choix options={produits.map((p) => ({ valeur: p.id, libelle: p.name }))} valeur={f.product_id} onChange={(v) => setF({ ...f, product_id: v })} />
        <Champ libelle="Montant (GNF)" value={f.amount_gnf} onChangeText={(v) => setF({ ...f, amount_gnf: v.replace(/\D/g, "") })} keyboardType="number-pad" />
        {!!erreur && <Text style={{ color: C.danger }}>{erreur}</Text>}
        <Bouton titre="Créer" onPress={creer} desactive={!f.title.trim() || !f.company_id || !f.product_id} />
      </Feuille>
    </View>
  );
}

const st = StyleSheet.create({
  barre: { flexDirection: "row", alignItems: "flex-end", gap: 10, padding: 16, paddingBottom: 8 },
  ligne: { flexDirection: "row", gap: 12, alignItems: "center", padding: 14 },
  avatar: { width: 44, height: 44, borderRadius: 22, backgroundColor: C.bleu50, borderWidth: 1, borderColor: C.bordureBleue, alignItems: "center", justifyContent: "center" },
  avatarTexte: { color: C.bleu700, fontWeight: "800" },
  nom: { fontSize: 15, fontWeight: "700", color: C.texte },
  sous: { fontSize: 13, color: C.texteDiscret, marginTop: 2 },
  montant: { fontSize: 16, fontWeight: "800", color: C.bleu700, marginTop: 8 },
  astuce: { fontSize: 11, color: C.texteDiscret, marginTop: 4 },
  libelle: { fontSize: 13, fontWeight: "600", color: C.texte },
  voile: { flex: 1, backgroundColor: "rgba(15,23,42,0.35)", justifyContent: "flex-end" },
  feuille: { backgroundColor: "#fff", borderTopLeftRadius: 24, borderTopRightRadius: 24, padding: 20, gap: 12, maxHeight: "85%" },
  feuilleTitre: { fontSize: 18, fontWeight: "800", color: C.texte },
  choix: { flexDirection: "row", flexWrap: "wrap", gap: 8 },
  choixItem: { paddingHorizontal: 12, paddingVertical: 8, borderRadius: 999, borderWidth: 1, borderColor: C.bordure, backgroundColor: "#fff" },
  choixActif: { borderColor: C.bleu700, backgroundColor: C.bleu50 },
  etapes: { paddingHorizontal: 16, paddingVertical: 12, gap: 8 },
  etape: { paddingHorizontal: 14, paddingVertical: 10, borderRadius: 14, backgroundColor: "#fff", borderWidth: 1, borderColor: C.bordure },
  etapeActive: { backgroundColor: C.bleu700, borderColor: C.bleu700 },
  etapeNom: { fontWeight: "700", color: C.texte },
  etapeCompte: { fontSize: 11, color: C.texteDiscret, marginTop: 2 },
});

export { Icone, Search01Icon };
