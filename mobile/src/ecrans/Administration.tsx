// Écrans mobiles : activité de TRIX, catalogue, connexions, journal, mémoire, membres, modèles,
// réglages et pause. Les droits sont toujours appliqués par la base et le serveur.
import {
  Add01Icon,
  AiBrain01Icon,
  Delete02Icon,
  File02Icon,
  Link01Icon,
  MailSend01Icon,
  PackageIcon,
  PauseIcon,
  PlayIcon,
  RefreshIcon,
  Robot01Icon,
  SecurityCheckIcon,
  Shield01Icon,
  Tick02Icon,
  UserGroupIcon,
} from "@hugeicons/core-free-icons";
import { useCallback, useEffect, useState } from "react";
import { FlatList, Linking, RefreshControl, ScrollView, StyleSheet, Switch, Text, View } from "react-native";
import { SvgXml } from "react-native-svg";

import { Apparition, Bouton, Carte, Champ, EtatVide, Icone, Pastille, Pressoir, Squelette, Titre } from "@/components/ui";
import { type ActionTrix, NIVEAUX, nomOutil, STATUTS } from "@/lib/actions";
import { api, ErreurApi, json } from "@/lib/api";
import { ilYa, initiales, laDate } from "@/lib/format";
import { logoOutil } from "@/lib/logos";
import { useSession } from "@/lib/session";
import { C } from "@/lib/theme";

type Droits = { peutEcrire: boolean; peutGerer: boolean };
const message = (e: unknown) => (e instanceof ErreurApi ? e.message : "Une erreur est survenue.");
const Chargement = () => <View style={{ padding: 16, gap: 10 }}>{[1, 2, 3].map((i) => <Squelette key={i} hauteur={80} />)}</View>;

// ------------------------------------------------------------------------------- activité
export function ActiviteTrix() {
  const { profil } = useSession();
  const [liste, setListe] = useState<ActionTrix[] | null>(null);
  const charger = useCallback(async () => setListe(await api<ActionTrix[]>("/trix/actions?limite=100").catch(() => [])), []);
  useEffect(() => {
    charger();
    const t = setInterval(charger, 15000);
    return () => clearInterval(t);
  }, [charger]);
  if (!liste) return <Chargement />;
  return (
    <FlatList
      data={liste}
      keyExtractor={(a) => a.id}
      contentContainerStyle={{ padding: 16, gap: 10, flexGrow: 1 }}
      refreshControl={<RefreshControl refreshing={false} onRefresh={charger} tintColor={C.bleu700} />}
      ListEmptyComponent={<EtatVide icone={Robot01Icon} titre="TRIX n'a encore rien fait" texte="Ses lectures, brouillons et envois apparaîtront ici, en direct." />}
      renderItem={({ item: a, index }) => (
        <Apparition delai={Math.min(index, 10) * 35}>
          <Carte>
            <View style={{ flexDirection: "row", gap: 10 }}>
              <View style={{ flex: 1 }}>
                <Text style={st.petitBleu}>{nomOutil(a.tool)}</Text>
                <Text style={st.gras}>{a.summary}</Text>
              </View>
              <Pastille texte={STATUTS[a.status]?.libelle ?? a.status} genre={(STATUTS[a.status]?.classe || "info") as "info"} />
            </View>
            <Text style={st.meta}>Niveau {NIVEAUX[a.level]} · {ilYa(a.created_at)}{a.error ? ` · ${a.error}` : ""}</Text>
            {a.status === "programmee" && a.requested_by === profil?.id && (
              <View style={{ marginTop: 10 }}>
                <Bouton titre="Annuler l'envoi" genre="danger" petit onPress={async () => { await api(`/trix/actions/${a.id}/annuler`, json({})).catch(() => null); charger(); }} />
              </View>
            )}
          </Carte>
        </Apparition>
      )}
    />
  );
}

// ------------------------------------------------------------------------------- catalogue
export function Catalogue({ peutGerer }: Droits) {
  const [produits, setProduits] = useState<{ id: string; name: string; position: number }[] | null>(null);
  const [nom, setNom] = useState("");
  const [erreur, setErreur] = useState("");
  const charger = useCallback(async () => setProduits(await api<{ id: string; name: string; position: number }[]>("/crm/produits").catch(() => [])), []);
  useEffect(() => {
    charger();
  }, [charger]);
  async function ajouter() {
    setErreur("");
    try {
      await api("/crm/produits", json({ name: nom, position: (produits?.at(-1)?.position ?? 0) + 1 }));
      setNom("");
      charger();
    } catch (e) {
      setErreur(message(e));
    }
  }
  if (!produits) return <Chargement />;
  return (
    <ScrollView contentContainerStyle={{ padding: 16, gap: 10 }}>
      {peutGerer && (
        <View style={{ flexDirection: "row", gap: 8, alignItems: "flex-end" }}>
          <View style={{ flex: 1 }}><Champ value={nom} onChangeText={setNom} placeholder="Nouveau produit" /></View>
          <Bouton titre="" icone={Add01Icon} onPress={ajouter} desactive={!nom.trim()} />
        </View>
      )}
      {!!erreur && <Text style={{ color: C.danger }}>{erreur}</Text>}
      {produits.length === 0 ? (
        <EtatVide icone={PackageIcon} titre="Aucun produit" />
      ) : (
        produits.map((p, i) => (
          <Apparition key={p.id} delai={i * 40}>
            <Carte style={st.ligne}>
              <View style={st.puce}><Icone icone={PackageIcon} couleur="#fff" /></View>
              <Text style={[st.gras, { flex: 1 }]}>{p.name}</Text>
            </Carte>
          </Apparition>
        ))
      )}
    </ScrollView>
  );
}

// ------------------------------------------------------------------------------- connexions
export function Connexions({ peutGerer }: Droits) {
  const [outils, setOutils] = useState<{ id: string; nom: string }[]>([]);
  const [connexions, setConnexions] = useState<{ toolkit: string; kind: string; status: string; account_email: string | null }[] | null>(null);
  const ETATS: Record<string, [string, "neutre" | "alerte" | "succes" | "danger"]> = {
    non_connecte: ["Non connecté", "neutre"],
    connexion_en_cours: ["En cours", "alerte"],
    actif: ["Actif", "succes"],
    a_reconnecter: ["À reconnecter", "danger"],
    erreur: ["Erreur", "danger"],
    en_pause: ["En pause", "alerte"],
  };
  const charger = useCallback(async () => {
    const [o, c] = await Promise.all([
      fetch(`${process.env.EXPO_PUBLIC_API_URL}/public/outils`).then((r) => r.json()).catch(() => []),
      api<typeof connexions>("/integrations").catch(() => []),
    ]);
    setOutils(o);
    setConnexions(c);
  }, []);
  useEffect(() => {
    charger();
  }, [charger]);
  if (!connexions) return <Chargement />;
  return (
    <ScrollView contentContainerStyle={{ padding: 16, gap: 10 }} refreshControl={<RefreshControl refreshing={false} onRefresh={charger} tintColor={C.bleu700} />}>
      {outils.map((o, i) => {
        const c = connexions.find((x) => x.toolkit === o.id && x.kind === "entreprise");
        const etat = ETATS[c?.status ?? "non_connecte"] ?? ETATS.non_connecte!;
        return (
          <Apparition key={o.id} delai={i * 50}>
            <Carte>
              <View style={st.ligne}>
                <View style={st.logo}>{logoOutil(o.id) && <SvgXml xml={logoOutil(o.id)!} width={26} height={26} />}</View>
                <View style={{ flex: 1, gap: 4 }}>
                  <Text style={st.gras}>{o.nom}</Text>
                  <Pastille texte={etat[0]} genre={etat[1]} />
                </View>
              </View>
              {c?.account_email && <Text style={st.meta}>{c.account_email}</Text>}
              {peutGerer && (
                <View style={{ flexDirection: "row", gap: 8, marginTop: 10 }}>
                  <View style={{ flex: 1 }}>
                    <Bouton titre={c?.status === "actif" ? "Reconnecter" : "Connecter"} genre="secondaire" icone={Link01Icon} petit onPress={async () => {
                      const r = await api<{ lien: string }>(`/admin/integrations/${o.id}/connecter`, json({})).catch(() => null);
                      if (r) Linking.openURL(r.lien);
                      charger();
                    }} />
                  </View>
                  <View style={{ flex: 1 }}>
                    <Bouton titre="Actualiser" genre="fantome" icone={RefreshIcon} petit onPress={async () => { await api(`/admin/integrations/${o.id}/actualiser`, json({})).catch(() => null); charger(); }} />
                  </View>
                </View>
              )}
            </Carte>
          </Apparition>
        );
      })}
    </ScrollView>
  );
}

// ------------------------------------------------------------------------------- journal
export function Journal() {
  const [lignes, setLignes] = useState<{ id: number; occurred_at: string; actor_type: string; action: string; table_name: string | null }[] | null>(null);
  const [interdit, setInterdit] = useState(false);
  const [verif, setVerif] = useState<{ valide: boolean; lignes: number; premiere_rupture: number | null } | null>(null);
  const [enCours, setEnCours] = useState(false);
  useEffect(() => {
    api<NonNullable<typeof lignes>>("/journal?limite=100")
      .then(setLignes)
      .catch(() => {
        setInterdit(true);
        setLignes([]);
      });
  }, []);
  if (!lignes) return <Chargement />;
  if (interdit) return <EtatVide icone={Shield01Icon} titre="Accès réservé" texte="Le journal d'audit est consultable par les rôles qui en ont le droit." />;
  return (
    <FlatList
      data={lignes}
      keyExtractor={(l) => String(l.id)}
      contentContainerStyle={{ padding: 16, gap: 8 }}
      ListHeaderComponent={
        <Carte style={{ gap: 10, marginBottom: 6, backgroundColor: C.surfaceBleue, borderColor: C.bordureBleue }}>
          <Titre texte="Journal infalsifiable" sous="Chaque action est enregistrée et chaînée : toute modification serait détectée." />
          <Bouton titre={enCours ? "Vérification…" : "Vérifier l'intégrité"} icone={SecurityCheckIcon} chargement={enCours} onPress={async () => {
            setEnCours(true);
            setVerif(await api<NonNullable<typeof verif>>("/journal/verifier").catch(() => null));
            setEnCours(false);
          }} />
          {verif && (
            <Text style={{ fontWeight: "700", color: verif.valide ? C.succes : C.danger }}>
              {verif.valide ? `Intègre : ${verif.lignes} entrées vérifiées.` : `Rupture détectée à l'entrée n° ${verif.premiere_rupture}.`}
            </Text>
          )}
        </Carte>
      }
      renderItem={({ item: l }) => (
        <View style={st.journal}>
          <Pastille texte={{ membre: "Membre", trix: "TRIX", systeme: "Système" }[l.actor_type] ?? l.actor_type} genre={l.actor_type === "trix" ? "info" : "neutre"} />
          <View style={{ flex: 1 }}>
            <Text style={st.gras}>{l.action}</Text>
            <Text style={st.meta}>{l.table_name ?? "—"} · {ilYa(l.occurred_at)}</Text>
          </View>
        </View>
      )}
    />
  );
}

// ------------------------------------------------------------------------------- mémoire
export function Memoire() {
  const [souvenirs, setSouvenirs] = useState<{ id: string; contenu: string; origine: "membre" | "trix"; created_at: string }[] | null>(null);
  const [nouveau, setNouveau] = useState("");
  const charger = useCallback(async () => setSouvenirs(await api<NonNullable<typeof souvenirs>>("/trix/memoire").catch(() => [])), []);
  useEffect(() => {
    charger();
  }, [charger]);
  if (!souvenirs) return <Chargement />;
  return (
    <ScrollView contentContainerStyle={{ padding: 16, gap: 10 }}>
      <Carte style={{ backgroundColor: C.surfaceBleue, borderColor: C.bordureBleue, flexDirection: "row", gap: 12, alignItems: "center" }}>
        <View style={st.puce}><Icone icone={AiBrain01Icon} couleur="#fff" /></View>
        <Text style={{ flex: 1, color: C.texteDoux }}>Ce que TRIX retient de vous d'une conversation à l'autre. Vous seul le voyez ; vous pouvez tout corriger ou faire oublier.</Text>
      </Carte>
      <View style={{ flexDirection: "row", gap: 8, alignItems: "flex-end" }}>
        <View style={{ flex: 1 }}><Champ value={nouveau} onChangeText={setNouveau} placeholder="Ex. : je préfère les rendez-vous le matin" maxLength={300} /></View>
        <Bouton titre="" icone={Add01Icon} desactive={nouveau.trim().length < 3} onPress={async () => { await api("/trix/memoire", json({ contenu: nouveau })).catch(() => null); setNouveau(""); charger(); }} />
      </View>
      {souvenirs.length === 0 ? (
        <EtatVide icone={AiBrain01Icon} titre="La mémoire est vide" texte="Dites à TRIX « retiens que… » dans une conversation, ou ajoutez un souvenir ici." />
      ) : (
        souvenirs.map((s, i) => (
          <Apparition key={s.id} delai={i * 40}>
            <Carte style={st.ligne}>
              <View style={{ flex: 1 }}>
                <Text style={{ color: C.texte, fontWeight: "500" }}>{s.contenu}</Text>
                <Text style={st.meta}>{s.origine === "trix" ? "Retenu par TRIX" : "Ajouté par vous"} · {ilYa(s.created_at)}</Text>
              </View>
              <Pressoir onPress={async () => { await api(`/trix/memoire/${s.id}/oublier`, json({})).catch(() => null); charger(); }} style={st.oubli}>
                <Icone icone={Delete02Icon} couleur={C.danger} taille={18} />
              </Pressoir>
            </Carte>
          </Apparition>
        ))
      )}
    </ScrollView>
  );
}

// ------------------------------------------------------------------------------- membres
export function Membres() {
  const { profil } = useSession();
  const [membres, setMembres] = useState<{ id: string; email: string; full_name: string; role_id: string; status: string; created_at: string }[] | null>(null);
  const [roles, setRoles] = useState<{ id: string; name: string }[]>([]);
  const [email, setEmail] = useState("");
  const [role, setRole] = useState("commercial");
  const [info, setInfo] = useState("");
  const charger = useCallback(async () => {
    const [m, r] = await Promise.all([api<NonNullable<typeof membres>>("/admin/membres").catch(() => []), api<typeof roles>("/moi/roles").catch(() => [])]);
    setMembres(m);
    setRoles(r);
  }, []);
  useEffect(() => {
    charger();
  }, [charger]);
  if (!membres) return <Chargement />;
  const nomRole = new Map(roles.map((r) => [r.id, r.name]));
  return (
    <ScrollView contentContainerStyle={{ padding: 16, gap: 10 }}>
      <Carte style={{ gap: 10 }}>
        <Titre texte="Inviter un membre" sous="Lien valable 24 heures" />
        <Champ value={email} onChangeText={setEmail} placeholder="adresse e-mail" keyboardType="email-address" autoCapitalize="none" />
        <View style={st.choix}>
          {roles.map((r) => (
            <Pressoir key={r.id} onPress={() => setRole(r.id)} style={[st.choixItem, role === r.id && st.choixActif]}>
              <Text style={[{ fontSize: 13, color: C.texteDoux }, role === r.id && { color: C.bleu700, fontWeight: "700" }]}>{r.name}</Text>
            </Pressoir>
          ))}
        </View>
        <Bouton titre="Envoyer l'invitation" icone={MailSend01Icon} desactive={!email.includes("@")} onPress={async () => {
          try {
            await api("/admin/invitations", json({ email, role_id: role }));
            setInfo(`Invitation envoyée à ${email}.`);
            setEmail("");
          } catch (e) {
            setInfo(message(e));
          }
        }} />
        {!!info && <Text style={{ color: C.bleu800 }}>{info}</Text>}
      </Carte>
      {membres.filter((m) => m.status !== "retire").length === 0 ? (
        <EtatVide icone={UserGroupIcon} titre="Accès réservé" texte="La gestion des membres demande le rôle administrateur." />
      ) : (
        membres
          .filter((m) => m.status !== "retire")
          .map((m, i) => (
            <Apparition key={m.id} delai={i * 40}>
              <Carte style={st.ligne}>
                <View style={st.avatar}><Text style={{ color: C.bleu700, fontWeight: "800" }}>{initiales(m.full_name || m.email)}</Text></View>
                <View style={{ flex: 1 }}>
                  <Text style={st.gras}>{m.full_name || m.email}</Text>
                  <Text style={st.meta}>{nomRole.get(m.role_id) ?? m.role_id} · depuis le {laDate(m.created_at)}</Text>
                </View>
                {m.id !== profil?.id && m.status !== "invite" && (
                  <Bouton titre={m.status === "actif" ? "Suspendre" : "Réactiver"} genre={m.status === "actif" ? "danger" : "secondaire"} petit onPress={async () => {
                    await api(`/admin/membres/${m.id}`, json({ status: m.status === "actif" ? "suspendu" : "actif" }, "PATCH")).catch(() => null);
                    charger();
                  }} />
                )}
              </Carte>
            </Apparition>
          ))
      )}
    </ScrollView>
  );
}

// ------------------------------------------------------------------------------- modèles
export function Modeles() {
  const { profil } = useSession();
  const [modeles, setModeles] = useState<{ id: string; name: string; kind: string; subject: string; body: string; status: string; created_by: string }[] | null>(null);
  const charger = useCallback(async () => setModeles(await api<NonNullable<typeof modeles>>("/modeles").catch(() => [])), []);
  useEffect(() => {
    charger();
  }, [charger]);
  if (!modeles) return <Chargement />;
  return (
    <FlatList
      data={modeles}
      keyExtractor={(m) => m.id}
      contentContainerStyle={{ padding: 16, gap: 10, flexGrow: 1 }}
      ListEmptyComponent={<EtatVide icone={File02Icon} titre="Aucun modèle pour l'instant" texte="Les modèles s'écrivent depuis l'application web ; une autre personne les approuve." />}
      renderItem={({ item: m, index }) => (
        <Apparition delai={index * 40}>
          <Carte style={{ gap: 6 }}>
            <Pastille texte={m.status === "approuve" ? "Approuvé" : "Brouillon"} genre={m.status === "approuve" ? "succes" : "alerte"} />
            <Text style={st.gras}>{m.name}</Text>
            {!!m.subject && <Text style={{ fontWeight: "600", color: C.texte }}>{m.subject}</Text>}
            <Text style={{ color: C.texteDoux }} numberOfLines={4}>{m.body}</Text>
            {m.status === "brouillon" && m.created_by !== profil?.id && (
              <Bouton titre="Approuver" icone={Tick02Icon} petit onPress={async () => { await api(`/modeles/${m.id}/approuver`, json({})).catch(() => null); charger(); }} />
            )}
          </Carte>
        </Apparition>
      )}
    />
  );
}

// ------------------------------------------------------------------------------- réglages et pause
export function ReglagesTrix() {
  const { actualiser } = useSession();
  const [r, setR] = useState<{ paused: boolean; surveillance_mails: boolean; resume_quotidien_heure: number; relance_jours: number; ia_messages_membre_heure: number } | null | undefined>(undefined);
  const charger = useCallback(async () => setR(await api<NonNullable<typeof r>>("/admin/trix/reglages").catch(() => null)), []);
  useEffect(() => {
    charger();
  }, [charger]);
  if (r === undefined) return <Chargement />;
  if (r === null) return <EtatVide icone={PauseIcon} titre="Accès réservé" texte="Les réglages de TRIX sont gérés par l'administration." />;
  const modifier = async (valeurs: Record<string, unknown>) => {
    const n = await api<NonNullable<typeof r>>("/admin/trix/reglages", json(valeurs, "PATCH")).catch(() => null);
    if (n) setR(n);
  };
  return (
    <ScrollView contentContainerStyle={{ padding: 16, gap: 12 }}>
      <Carte style={{ gap: 12, borderColor: r.paused ? "#FDE68A" : C.bordure }}>
        <View style={st.ligne}>
          <View style={[st.puce, { backgroundColor: r.paused ? C.alerte : C.succes }]}><Icone icone={r.paused ? PauseIcon : PlayIcon} couleur="#fff" /></View>
          <View style={{ flex: 1 }}>
            <Text style={st.gras}>{r.paused ? "TRIX est en pause" : "TRIX est actif"}</Text>
            <Text style={st.meta}>Le bouton pause arrête immédiatement toute action de TRIX.</Text>
          </View>
        </View>
        <Bouton titre={r.paused ? "Reprendre" : "Mettre en pause"} genre={r.paused ? "primaire" : "danger"} icone={r.paused ? PlayIcon : PauseIcon} onPress={async () => {
          const n = await api<NonNullable<typeof r>>("/admin/trix/pause", json({ pause: !r.paused })).catch(() => null);
          if (n) setR(n);
          actualiser();
        }} />
      </Carte>
      <Carte style={{ gap: 14 }}>
        <View style={st.ligne}>
          <Text style={[st.gras, { flex: 1 }]}>Signaler les mails importants des contacts</Text>
          <Switch value={r.surveillance_mails} onValueChange={(v) => modifier({ surveillance_mails: v })} trackColor={{ true: C.bleu700 }} />
        </View>
        <Text style={st.meta}>Résumé du matin : {r.resume_quotidien_heure} h · relance après {r.relance_jours} jours · {r.ia_messages_membre_heure} messages à TRIX par heure et par membre.</Text>
        <Text style={st.meta}>Les autres réglages se modifient depuis l'application web.</Text>
      </Carte>
    </ScrollView>
  );
}

const st = StyleSheet.create({
  ligne: { flexDirection: "row", alignItems: "center", gap: 12 },
  gras: { fontWeight: "700", color: C.texte, fontSize: 15 },
  petitBleu: { fontSize: 12, fontWeight: "700", color: C.bleu700 },
  meta: { fontSize: 12, color: C.texteDiscret, marginTop: 4 },
  puce: { width: 42, height: 42, borderRadius: 13, backgroundColor: C.bleu700, alignItems: "center", justifyContent: "center" },
  logo: { width: 48, height: 48, borderRadius: 14, borderWidth: 1, borderColor: C.bordure, alignItems: "center", justifyContent: "center", backgroundColor: "#fff" },
  journal: { flexDirection: "row", gap: 10, alignItems: "center", backgroundColor: "#fff", padding: 12, borderRadius: 12, borderWidth: 1, borderColor: C.bordure },
  avatar: { width: 42, height: 42, borderRadius: 21, backgroundColor: C.bleu50, alignItems: "center", justifyContent: "center" },
  oubli: { width: 38, height: 38, borderRadius: 10, backgroundColor: C.dangerFond, alignItems: "center", justifyContent: "center" },
  choix: { flexDirection: "row", flexWrap: "wrap", gap: 8 },
  choixItem: { paddingHorizontal: 12, paddingVertical: 8, borderRadius: 999, borderWidth: 1, borderColor: C.bordure },
  choixActif: { borderColor: C.bleu700, backgroundColor: C.bleu50 },
});
