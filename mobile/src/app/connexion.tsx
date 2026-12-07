import {
  Alert02Icon,
  ArrowRight01Icon,
  LockPasswordIcon,
  Mail01Icon,
  SecurityCheckIcon,
  Shield01Icon,
  SmartPhone01Icon,
} from "@hugeicons/core-free-icons";
import { router } from "expo-router";
import { useState } from "react";
import { KeyboardAvoidingView, Linking, Platform, ScrollView, StyleSheet, Text, View } from "react-native";
import { SafeAreaView } from "react-native-safe-area-context";
import { SvgXml } from "react-native-svg";

import { OrbiteOutils } from "@/components/OrbiteOutils";
import { Apparition, Bouton, Champ, Icone, LogoTrix } from "@/components/ui";
import { api, ErreurApi, type Profil } from "@/lib/api";
import { supabase } from "@/lib/supabase";
import { C } from "@/lib/theme";

type Etape = "identifiants" | "code" | "activation";
const IDENTIFIANTS_INCORRECTS = "Adresse e-mail ou mot de passe incorrect.";

export default function Connexion() {
  const [etape, setEtape] = useState<Etape>("identifiants");
  const [email, setEmail] = useState("");
  const [motDePasse, setMotDePasse] = useState("");
  const [code, setCode] = useState("");
  const [erreur, setErreur] = useState("");
  const [enCours, setEnCours] = useState(false);
  const [facteurId, setFacteurId] = useState("");
  const [qr, setQr] = useState("");
  const [uri, setUri] = useState("");
  const [secret, setSecret] = useState("");

  async function terminer() {
    try {
      await api<Profil>("/moi");
      router.replace("/accueil");
    } catch (e) {
      await supabase.auth.signOut();
      setEtape("identifiants");
      setErreur(e instanceof ErreurApi && e.statut === 403 ? "Votre compte n'a pas accès à TRIX." : "Le serveur TRIX ne répond pas.");
    }
  }

  async function seConnecter() {
    setErreur("");
    setEnCours(true);
    try {
      const { error } = await supabase.auth.signInWithPassword({ email: email.trim(), password: motDePasse });
      if (error) return setErreur(error.status === 429 ? "Trop de tentatives. Patientez quelques minutes." : IDENTIFIANTS_INCORRECTS);
      setMotDePasse("");
      const { data: niveau } = await supabase.auth.mfa.getAuthenticatorAssuranceLevel();
      const { data: facteurs } = await supabase.auth.mfa.listFactors();
      const verifie = facteurs?.totp.find((f) => f.status === "verified");
      if (verifie && niveau?.currentLevel !== "aal2") {
        setFacteurId(verifie.id);
        return setEtape("code");
      }
      try {
        await api<Profil>("/moi");
        router.replace("/accueil");
      } catch (e) {
        if (e instanceof ErreurApi && e.statut === 403 && !verifie) await preparerActivation();
        else await terminer();
      }
    } finally {
      setEnCours(false);
    }
  }

  async function preparerActivation() {
    const { data } = await supabase.auth.mfa.listFactors();
    for (const f of data?.all ?? []) if (f.status === "unverified") await supabase.auth.mfa.unenroll({ factorId: f.id });
    const { data: ins, error } = await supabase.auth.mfa.enroll({ factorType: "totp", friendlyName: `TRIX mobile ${Date.now()}` });
    if (error || !ins) return setErreur("Impossible de préparer la double vérification.");
    setFacteurId(ins.id);
    const brut = ins.totp.qr_code.replace(/^data:image\/svg\+xml;(utf-8|charset=utf-8),/, "");
    let xml = brut;
    try {
      xml = decodeURIComponent(brut);
    } catch {
      /* déjà décodé */
    }
    setQr(xml);
    setUri(ins.totp.uri);
    setSecret(ins.totp.secret);
    setCode("");
    setEtape("activation");
  }

  async function verifier() {
    if (!/^\d{6}$/.test(code)) return setErreur("Le code contient 6 chiffres.");
    setErreur("");
    setEnCours(true);
    const { error } = await supabase.auth.mfa.challengeAndVerify({ factorId: facteurId, code });
    setEnCours(false);
    if (error) {
      setCode("");
      return setErreur("Code incorrect ou expiré. Utilisez le code affiché en ce moment.");
    }
    setSecret("");
    setQr("");
    await terminer();
  }

  async function retour() {
    await supabase.auth.signOut();
    setEtape("identifiants");
    setErreur("");
  }

  const messageErreur = !!erreur && (
    <View style={st.erreur}>
      <Icone icone={Alert02Icon} taille={18} couleur={C.danger} />
      <Text style={{ color: C.danger, flex: 1 }}>{erreur}</Text>
    </View>
  );

  return (
    <SafeAreaView style={{ flex: 1, backgroundColor: "#fff" }}>
      <KeyboardAvoidingView style={{ flex: 1 }} behavior={Platform.OS === "ios" ? "padding" : undefined}>
        <ScrollView contentContainerStyle={st.page} keyboardShouldPersistTaps="handled">
          {etape === "identifiants" && (
            <Apparition>
              <OrbiteOutils />
            </Apparition>
          )}
          <Apparition delai={120} style={st.marque}>
            <LogoTrix taille={44} />
            <View>
              <Text style={st.nom}>TRIX</Text>
              <Text style={st.sousNom}>TRILLIONX</Text>
            </View>
          </Apparition>

          {etape === "identifiants" && (
            <Apparition delai={200} style={{ gap: 14 }}>
              <Text style={st.titre}>Connexion</Text>
              <Text style={st.intro}>Accédez à votre espace de travail TRILLIONX.</Text>
              <Champ libelle="Adresse e-mail" value={email} onChangeText={setEmail} autoCapitalize="none" autoComplete="email" keyboardType="email-address" placeholder="prenom.nom@trillionx.com" textContentType="username" />
              <Champ libelle="Mot de passe" value={motDePasse} onChangeText={setMotDePasse} secureTextEntry autoComplete="current-password" textContentType="password" />
              {messageErreur}
              <Bouton titre="Se connecter" icone={ArrowRight01Icon} onPress={seConnecter} chargement={enCours} desactive={!email || !motDePasse} />
              <Text style={st.aide}>Mot de passe oublié ? Contactez votre administrateur.</Text>
            </Apparition>
          )}

          {etape === "code" && (
            <Apparition style={{ gap: 14 }}>
              <View style={st.picto}><Icone icone={SecurityCheckIcon} taille={26} couleur={C.bleu700} /></View>
              <Text style={st.titre}>Double vérification</Text>
              <Text style={st.intro}>Saisissez le code à 6 chiffres de votre application d'authentification.</Text>
              <Champ value={code} onChangeText={(v) => setCode(v.replace(/\D/g, "").slice(0, 6))} keyboardType="number-pad" autoComplete="one-time-code" textContentType="oneTimeCode" placeholder="000000" maxLength={6} style={st.code} autoFocus />
              {messageErreur}
              <Bouton titre="Vérifier" onPress={verifier} chargement={enCours} desactive={code.length !== 6} />
              <Bouton titre="Utiliser un autre compte" genre="fantome" onPress={retour} />
            </Apparition>
          )}

          {etape === "activation" && (
            <Apparition style={{ gap: 14 }}>
              <View style={st.picto}><Icone icone={Shield01Icon} taille={26} couleur={C.bleu700} /></View>
              <Text style={st.titre}>Activez la double vérification</Text>
              <Text style={st.intro}>Votre rôle protège des données sensibles. Ajoutez TRIX à votre application d'authentification (Google ou Microsoft Authenticator), puis saisissez le code affiché.</Text>
              <Bouton titre="Ouvrir l'application d'authentification" genre="secondaire" icone={SmartPhone01Icon} onPress={() => Linking.openURL(uri).catch(() => setErreur("Aucune application d'authentification trouvée sur ce téléphone."))} />
              {!!qr && (
                <View style={st.qr}>
                  <SvgXml xml={qr} width={170} height={170} />
                  <Text style={st.aide}>ou scannez ce code depuis un autre appareil</Text>
                </View>
              )}
              <Text style={st.cle}>Clé : {secret}</Text>
              <Champ value={code} onChangeText={(v) => setCode(v.replace(/\D/g, "").slice(0, 6))} keyboardType="number-pad" placeholder="000000" maxLength={6} style={st.code} />
              {messageErreur}
              <Bouton titre="Activer et continuer" onPress={verifier} chargement={enCours} desactive={code.length !== 6} />
              <Bouton titre="Annuler" genre="fantome" onPress={retour} />
            </Apparition>
          )}

          <View style={st.pied}>
            <Icone icone={Shield01Icon} taille={14} couleur={C.texteDiscret} />
            <Text style={st.piedTexte}>Accès réservé à l'équipe TRILLIONX · Connexion chiffrée</Text>
          </View>
        </ScrollView>
      </KeyboardAvoidingView>
    </SafeAreaView>
  );
}

const st = StyleSheet.create({
  page: { padding: 16, gap: 18, flexGrow: 1 },
  marque: { flexDirection: "row", alignItems: "center", gap: 12, marginTop: 4 },
  nom: { fontSize: 17, fontWeight: "800", color: C.texte },
  sousNom: { fontSize: 10, fontWeight: "700", letterSpacing: 2, color: C.texteDiscret },
  titre: { fontSize: 26, fontWeight: "800", color: C.texte },
  intro: { fontSize: 15, color: C.texteDoux, marginTop: -6 },
  aide: { fontSize: 13, color: C.texteDiscret, textAlign: "center" },
  erreur: { flexDirection: "row", gap: 8, alignItems: "center", backgroundColor: C.dangerFond, padding: 12, borderRadius: 12 },
  picto: { width: 52, height: 52, borderRadius: 14, backgroundColor: C.bleu50, alignItems: "center", justifyContent: "center" },
  code: { textAlign: "center", fontSize: 26, fontWeight: "700", letterSpacing: 10, height: 60 },
  qr: { alignItems: "center", gap: 8, padding: 14, borderRadius: 14, backgroundColor: C.surface, borderWidth: 1, borderColor: C.bordure },
  cle: { fontSize: 12, color: C.texteDoux, textAlign: "center" },
  pied: { flexDirection: "row", gap: 6, alignItems: "center", justifyContent: "center", marginTop: "auto", paddingTop: 10 },
  piedTexte: { fontSize: 12, color: C.texteDiscret },
});
