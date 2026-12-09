<script setup lang="ts">
import {
  Archive02Icon,
  ArrowTurnBackwardIcon,
  CheckmarkBadge01Icon,
  Download04Icon,
  Invoice03Icon,
  MoneyReceive02Icon,
  PencilEdit02Icon,
  PlusSignIcon,
  Search01Icon,
  SentIcon,
  SquareLock02Icon,
  Exchange01Icon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onBeforeUnmount, onMounted, reactive, ref, watch } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api, apiFichier } from "@/lib/api";
import { type FicheProduit, PERIODES, PUBLICS } from "@/lib/crm";
import { gnf } from "@/lib/format";
import { essayer, json } from "@/lib/requete";

// Factures proforma (devis) et définitives, sur le modèle TRILLIONX figé.
// La BASE calcule lignes et prix depuis le catalogue, attribue le numéro à l'approbation
// (quatre yeux, liée à l'empreinte relue) et refuse toute modification d'une facture émise.
// Le cachet et la signature du gérant n'apparaissent qu'après approbation.
interface Ligne {
  code: string;
  designation: string;
  quantite: number;
  pu_gnf: number | null;
  montant_gnf: number | null;
}
interface PaiementFacture {
  id: string;
  montant_gnf: number;
  mode: Mode;
  date_paiement: string;
  detail: string;
  annule_le: string | null;
  annule_motif: string | null;
}
interface Facture {
  id: string;
  nature: "proforma" | "definitive";
  statut: "brouillon" | "a_approuver" | "emise";
  numero: string | null;
  product_id: string;
  offer_id: string;
  quantite: number;
  proforma_id: string | null;
  client_responsable: string;
  client_nom: string;
  client_adresse: string;
  client_ville_pays: string;
  client_telephone: string;
  client_email: string | null;
  reference_projet: string;
  objet: string;
  date_facture: string;
  lignes: Ligne[];
  net_a_payer: number;
  content_hash: string | null;
  origine: string;
  document_id: string | null;
  created_by: string;
  archived_at: string | null;
  produit: string | null;
  libelle_client: string | null;
  formule: string | null;
  paye_gnf: number;
  reste_gnf: number | null;
  montant_lettres: string;
  conditions: string;
  paiements: PaiementFacture[];
  je_peux_approuver: boolean;
}
type Mode = "especes" | "mobile_money" | "virement" | "cheque";

const props = defineProps<{ peutEcrire: boolean; peutGerer: boolean; mode?: "factures" | "paiements" | "impayes" }>();
const ecran = computed(() => props.mode ?? "factures");

const STATUTS: Record<Facture["statut"], string> = { brouillon: "Brouillon", a_approuver: "À approuver", emise: "Émise" };
const MODES: Record<Mode, string> = { especes: "Espèces", mobile_money: "Mobile Money", virement: "Virement bancaire", cheque: "Chèque" };
const dateFr = (d: string) => new Date(d).toLocaleDateString("fr-FR", { day: "2-digit", month: "short", year: "numeric" });

const factures = ref<Facture[]>([]);
const chargement = ref(true);
const filtres = reactive({ q: "", nature: "", statut: "", archivees: false });

async function charger() {
  chargement.value = true;
  const params = new URLSearchParams();
  if (filtres.q) params.set("q", filtres.q);
  if (filtres.nature) params.set("nature", filtres.nature);
  if (filtres.statut) params.set("statut", filtres.statut);
  if (ecran.value === "impayes") {
    params.set("nature", "definitive");
    params.set("statut", "emise");
  }
  if (filtres.archivees) params.set("archivees", "true");
  factures.value = (await essayer(() => api<Facture[]>(`/factures?${params}`))) ?? [];
  chargement.value = false;
}
onMounted(charger);
let minuterie: ReturnType<typeof setTimeout> | undefined;
watch(filtres, () => {
  clearTimeout(minuterie);
  minuterie = setTimeout(charger, 300);
});

const affichees = computed(() => (ecran.value === "impayes" ? factures.value.filter((f) => (f.reste_gnf ?? 0) > 0) : factures.value));
const paiementsRecus = computed(() =>
  factures.value
    .filter((f) => f.nature === "definitive")
    .flatMap((f) => f.paiements.map((p) => ({ ...p, facture: f })))
    .sort((a, b) => b.date_paiement.localeCompare(a.date_paiement)),
);
const totaux = computed(() => ({
  du: affichees.value.reduce((s, f) => s + (f.reste_gnf ?? 0), 0),
  encaisse: paiementsRecus.value.filter((p) => !p.annule_le).reduce((s, p) => s + p.montant_gnf, 0),
}));

function remplacer(f: Facture | null) {
  if (!f) return;
  const i = factures.value.findIndex((x) => x.id === f.id);
  if (i >= 0) factures.value[i] = f;
  else factures.value.unshift(f);
  if (ouverte.value?.id === f.id) {
    ouverte.value = f;
    void apercu(f);
  }
}

// ------------------------------------------------------------------ catalogue
const catalogue = ref<FicheProduit[]>([]);
async function chargerCatalogue() {
  if (!catalogue.value.length) catalogue.value = (await essayer(() => api<FicheProduit[]>("/crm/catalogue"))) ?? [];
}
const formulesDe = (produit: string) => catalogue.value.find((p) => p.id === produit)?.formules.filter((f) => !f.archived_at) ?? [];

// ------------------------------------------------------------------ création / modification
const formOuvert = ref(false);
const enEdition = ref<Facture | null>(null);
const form = reactive({
  nature: "proforma" as Facture["nature"],
  produit: "",
  offer_id: "",
  quantite: 1,
  client_nom: "",
  client_responsable: "",
  client_adresse: "",
  client_ville_pays: "",
  client_telephone: "",
  client_email: "",
  reference_projet: "",
  objet: "",
  date_facture: "",
});
const formuleChoisie = computed(() => formulesDe(form.produit).find((f) => f.id === form.offer_id));
const libelleClient = computed(() => catalogue.value.find((p) => p.id === form.produit)?.facture_libelle_client ?? "Nom de l'établissement");

async function nouvelle(nature: Facture["nature"]) {
  await chargerCatalogue();
  enEdition.value = null;
  Object.assign(form, {
    nature,
    produit: catalogue.value[0]?.id ?? "",
    offer_id: "",
    quantite: 1,
    client_nom: "",
    client_responsable: "",
    client_adresse: "",
    client_ville_pays: "",
    client_telephone: "",
    client_email: "",
    reference_projet: "",
    objet: "",
    date_facture: new Date().toISOString().slice(0, 10),
  });
  form.offer_id = formulesDe(form.produit)[0]?.id ?? "";
  formOuvert.value = true;
}
async function modifier(f: Facture) {
  await chargerCatalogue();
  enEdition.value = f;
  Object.assign(form, {
    nature: f.nature,
    produit: f.product_id,
    offer_id: f.offer_id,
    quantite: f.quantite,
    client_nom: f.client_nom,
    client_responsable: f.client_responsable,
    client_adresse: f.client_adresse,
    client_ville_pays: f.client_ville_pays,
    client_telephone: f.client_telephone,
    client_email: f.client_email ?? "",
    reference_projet: f.reference_projet,
    objet: f.objet,
    date_facture: f.date_facture,
  });
  formOuvert.value = true;
}
watch(
  () => form.produit,
  (p, avant) => {
    if (avant && p !== avant) form.offer_id = formulesDe(p)[0]?.id ?? "";
  },
);
async function enregistrer() {
  const corps: Record<string, unknown> = {
    offer_id: form.offer_id,
    quantite: Number(form.quantite),
    client_nom: form.client_nom,
    client_responsable: form.client_responsable,
    client_adresse: form.client_adresse,
    client_ville_pays: form.client_ville_pays,
    client_telephone: form.client_telephone,
    reference_projet: form.reference_projet,
    objet: form.objet,
    date_facture: form.date_facture,
  };
  if (form.client_email) corps.client_email = form.client_email.toLowerCase();
  const f = enEdition.value
    ? await essayer(() => api<Facture>(`/factures/${enEdition.value!.id}`, json(corps, "PATCH")), "Facture modifiée.")
    : await essayer(() => api<Facture>("/factures", json({ ...corps, nature: form.nature })), "Brouillon créé.");
  if (f) {
    formOuvert.value = false;
    remplacer(f);
    if (!enEdition.value) await ouvrir(f);
  }
}

// ------------------------------------------------------------------ détail et aperçu PDF
const ouverte = ref<Facture | null>(null);
const urlApercu = ref("");
async function apercu(f: Facture) {
  const blob = await apiFichier(`/factures/${f.id}/pdf`).catch(() => null);
  if (urlApercu.value) URL.revokeObjectURL(urlApercu.value);
  urlApercu.value = blob ? URL.createObjectURL(blob) : "";
}
async function ouvrir(f: Facture) {
  ouverte.value = f;
  paiementOuvert.value = false;
  await apercu(f);
}
function fermer() {
  ouverte.value = null;
  if (urlApercu.value) URL.revokeObjectURL(urlApercu.value);
  urlApercu.value = "";
}
onBeforeUnmount(fermer);

function telecharger(f: Facture) {
  if (!urlApercu.value) return;
  const a = document.createElement("a");
  a.href = urlApercu.value;
  a.download = `${f.numero ?? "brouillon"}.pdf`;
  a.click();
}

async function cycle(f: Facture, etape: "soumettre" | "renvoyer" | "classer" | "archiver" | "desarchiver", message: string) {
  remplacer(await essayer(() => api<Facture>(`/factures/${f.id}/${etape}`, json({})), message));
}
async function approuver(f: Facture) {
  // L'approbation porte sur l'empreinte du contenu relu : s'il a bougé, la base refuse.
  const maj = await essayer(
    () => api<Facture>(`/factures/${f.id}/approuver`, json({ empreinte: f.content_hash })),
    "Facture approuvée : numéro attribué, cachet et signature apposés, PDF archivé.",
  );
  remplacer(maj);
}
async function versDefinitive(f: Facture) {
  const nouvelleF = await essayer(() => api<Facture>(`/factures/${f.id}/definitive`, json({})), "Facture définitive préparée (brouillon).");
  if (nouvelleF) {
    remplacer(nouvelleF);
    await ouvrir(nouvelleF);
  }
}

// ------------------------------------------------------------------ paiements
const paiementOuvert = ref(false);
const paiement = reactive({ montant_gnf: 0, mode: "especes" as Mode, date_paiement: "", detail: "" });
function ouvrirPaiement(f: Facture) {
  Object.assign(paiement, { montant_gnf: f.reste_gnf ?? 0, mode: "especes", date_paiement: new Date().toISOString().slice(0, 10), detail: "" });
  paiementOuvert.value = true;
}
async function enregistrerPaiement(f: Facture) {
  const maj = await essayer(() => api<Facture>(`/factures/${f.id}/paiements`, json({ ...paiement, montant_gnf: Number(paiement.montant_gnf) })), "Paiement enregistré.");
  if (maj) {
    paiementOuvert.value = false;
    remplacer(maj);
  }
}
async function annulerPaiement(p: PaiementFacture) {
  const motif = window.prompt("Motif de l'annulation de ce paiement (obligatoire) :");
  if (!motif || motif.trim().length < 3) return;
  remplacer(await essayer(() => api<Facture>(`/factures/paiements/${p.id}/annuler`, json({ motif: motif.trim() })), "Paiement annulé."));
}
</script>

<template>
  <div class="cadre">
    <section class="outils carte apparait">
      <label class="recherche">
        <HugeiconsIcon :icon="Search01Icon" :size="18" />
        <input v-model="filtres.q" type="search" maxlength="80" placeholder="Chercher : numéro, client, responsable, référence…" />
      </label>
      <template v-if="ecran === 'factures'">
        <select v-model="filtres.nature" class="entree petit" aria-label="Nature">
          <option value="">Proformas et définitives</option>
          <option value="proforma">Proformas (devis)</option>
          <option value="definitive">Définitives</option>
        </select>
        <select v-model="filtres.statut" class="entree petit" aria-label="Statut">
          <option value="">Tous les statuts</option>
          <option v-for="(t, k) in STATUTS" :key="k" :value="k">{{ t }}</option>
        </select>
        <label class="coche"><input v-model="filtres.archivees" type="checkbox" /> Archivées</label>
      </template>
      <template v-if="peutEcrire && ecran === 'factures'">
        <button type="button" class="btn btn-secondaire" @click="nouvelle('proforma')"><HugeiconsIcon :icon="PlusSignIcon" :size="18" /> Proforma</button>
        <button type="button" class="btn btn-primaire" @click="nouvelle('definitive')"><HugeiconsIcon :icon="PlusSignIcon" :size="18" /> Facture définitive</button>
      </template>
    </section>

    <div v-if="ecran !== 'factures' && !chargement" class="resume apparait">
      <div class="carte chiffre">
        <span>{{ ecran === "impayes" ? "Reste à encaisser" : "Total encaissé" }}</span>
        <strong>{{ gnf(ecran === "impayes" ? totaux.du : totaux.encaisse) }}</strong>
      </div>
      <div class="carte chiffre">
        <span>{{ ecran === "impayes" ? "Factures concernées" : "Paiements" }}</span>
        <strong>{{ ecran === "impayes" ? affichees.length : paiementsRecus.filter((p) => !p.annule_le).length }}</strong>
      </div>
    </div>

    <div v-if="chargement" class="liste">
      <div v-for="i in 6" :key="i" class="squelette" style="height: 64px; border-radius: 14px"></div>
    </div>

    <!-- Paiements reçus -->
    <template v-else-if="ecran === 'paiements'">
      <section v-if="!paiementsRecus.length" class="carte">
        <EtatVide :icone="MoneyReceive02Icon" titre="Aucun paiement" texte="Les paiements enregistrés sur les factures définitives apparaissent ici." />
      </section>
      <TransitionGroup v-else tag="div" name="liste" class="liste">
        <article v-for="(p, i) in paiementsRecus" :key="p.id" class="ligne carte-vivante apparait" :class="{ annule: p.annule_le }" :style="{ '--i': Math.min(i, 12) }" @click="ouvrir(p.facture)">
          <span class="icone" data-nature="paiement"><HugeiconsIcon :icon="MoneyReceive02Icon" :size="20" /></span>
          <div class="principal">
            <h3>{{ gnf(p.montant_gnf) }} · {{ MODES[p.mode] }}</h3>
            <p>{{ p.facture.numero ?? "Brouillon" }} · {{ p.facture.client_nom }}<span v-if="p.annule_le"> · annulé : {{ p.annule_motif }}</span></p>
          </div>
          <div class="meta"><span>{{ dateFr(p.date_paiement) }}</span></div>
        </article>
      </TransitionGroup>
    </template>

    <!-- Factures / impayés -->
    <section v-else-if="!affichees.length" class="carte">
      <EtatVide
        :icone="Invoice03Icon"
        :titre="filtres.q ? 'Aucun résultat' : ecran === 'impayes' ? 'Aucun impayé' : 'Aucune facture'"
        :texte="ecran === 'impayes' ? 'Toutes les factures émises sont réglées.' : 'Créez une proforma (devis) ou une facture définitive, ou demandez-la à TRIX.'"
      />
    </section>
    <TransitionGroup v-else tag="div" name="liste" class="liste">
      <article v-for="(f, i) in affichees" :key="f.id" class="ligne carte-vivante apparait" :style="{ '--i': Math.min(i, 12) }" @click="ouvrir(f)">
        <span class="icone" :data-nature="f.nature"><HugeiconsIcon :icon="f.statut === 'emise' ? SquareLock02Icon : Invoice03Icon" :size="20" /></span>
        <div class="principal">
          <h3>{{ f.numero ?? (f.nature === "proforma" ? "Proforma — brouillon" : "Facture — brouillon") }} · {{ f.client_nom }}</h3>
          <p>
            <span class="type">{{ f.nature === "proforma" ? "Proforma" : "Définitive" }}</span>
            <span v-if="f.produit">· {{ f.produit }}</span>
            <span v-if="f.reference_projet">· {{ f.reference_projet }}</span>
            <span v-if="f.origine === 'trix'">· préparée par TRIX</span>
          </p>
        </div>
        <span class="pastille-etat" :class="{ succes: f.statut === 'emise', alerte: f.statut === 'a_approuver', neutre: f.statut === 'brouillon' }">{{ STATUTS[f.statut] }}</span>
        <div class="meta">
          <strong>{{ gnf(f.net_a_payer) }}</strong>
          <span v-if="f.reste_gnf != null && f.statut === 'emise'" :class="{ du: f.reste_gnf > 0 }">{{ f.reste_gnf > 0 ? `reste ${gnf(f.reste_gnf)}` : "réglée" }}</span>
          <span v-else>{{ dateFr(f.date_facture) }}</span>
        </div>
      </article>
    </TransitionGroup>

    <!-- Création / modification -->
    <Modale :ouverte="formOuvert" :titre="enEdition ? 'Modifier le brouillon' : form.nature === 'proforma' ? 'Nouvelle proforma (devis)' : 'Nouvelle facture définitive'" large @fermer="formOuvert = false">
      <form id="form-facture" class="grille-formulaire" @submit.prevent="enregistrer">
        <label class="champ">Produit *
          <select v-model="form.produit" class="entree" required>
            <option v-for="p in catalogue" :key="p.id" :value="p.id">{{ p.name }}</option>
          </select>
        </label>
        <label class="champ">Formule (prix du catalogue) *
          <select v-model="form.offer_id" class="entree" required>
            <option v-for="o in formulesDe(form.produit)" :key="o.id" :value="o.id">
              {{ o.name }}{{ o.public_cible !== "tous" ? ` (${PUBLICS[o.public_cible]})` : "" }} — {{ gnf(o.prix_gnf) }} {{ PERIODES[o.periodicite] }}
            </option>
          </select>
        </label>
        <label class="champ">Quantité<input v-model.number="form.quantite" class="entree" type="number" min="1" max="1000" /></label>
        <label class="champ">Date de facture<input v-model="form.date_facture" class="entree" type="date" /></label>
        <p v-if="formuleChoisie" class="rappel pleine">
          Montant calculé par le serveur : <strong>{{ gnf(formuleChoisie.prix_gnf * Number(form.quantite || 1)) }}</strong> · TVA 0 % (exonéré)
        </p>
        <h4 class="pleine">Client</h4>
        <label class="champ">{{ libelleClient }} *<input v-model="form.client_nom" class="entree" required maxlength="160" /></label>
        <label class="champ">Responsable<input v-model="form.client_responsable" class="entree" maxlength="120" placeholder="Docteur …" /></label>
        <label class="champ">Adresse<input v-model="form.client_adresse" class="entree" maxlength="200" /></label>
        <label class="champ">Ville / Pays<input v-model="form.client_ville_pays" class="entree" maxlength="120" placeholder="Conakry, Guinée" /></label>
        <label class="champ">Téléphone<input v-model="form.client_telephone" class="entree" maxlength="20" pattern="\+?[0-9 ]{8,20}" placeholder="+224 620 00 00 00" /></label>
        <label class="champ">E-mail<input v-model="form.client_email" class="entree" type="email" maxlength="200" /></label>
        <label class="champ pleine">Référence projet<input v-model="form.reference_projet" class="entree" maxlength="120" placeholder="ORDIVEX — PHARMACIE …" /></label>
        <label class="champ pleine">Objet<textarea v-model="form.objet" class="entree zone" maxlength="300" rows="2" placeholder="Vide : objet standard du produit"></textarea></label>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="formOuvert = false">Annuler</button>
        <button type="submit" form="form-facture" class="btn btn-primaire" :disabled="!form.offer_id || !form.client_nom.trim()">{{ enEdition ? "Enregistrer" : "Créer le brouillon" }}</button>
      </template>
    </Modale>

    <!-- Détail -->
    <Modale :ouverte="!!ouverte" :titre="ouverte ? (ouverte.numero ?? 'Brouillon') + ' — ' + ouverte.client_nom : ''" large @fermer="fermer">
      <div v-if="ouverte" class="detail">
        <div class="apercu">
          <iframe v-if="urlApercu" :src="urlApercu + '#toolbar=0&navpanes=0'" title="Aperçu de la facture"></iframe>
          <div v-else class="squelette" style="height: 100%"></div>
        </div>
        <aside class="panneau">
          <div class="pastilles">
            <span class="pastille-etat neutre">{{ ouverte.nature === "proforma" ? "Proforma" : "Définitive" }}</span>
            <span class="pastille-etat" :class="{ succes: ouverte.statut === 'emise', alerte: ouverte.statut === 'a_approuver', neutre: ouverte.statut === 'brouillon' }">{{ STATUTS[ouverte.statut] }}</span>
            <span v-if="ouverte.archived_at" class="pastille-etat neutre">Archivée</span>
          </div>
          <dl class="infos">
            <div><dt>Net à payer</dt><dd>{{ gnf(ouverte.net_a_payer) }}</dd></div>
            <div v-if="ouverte.nature === 'definitive'"><dt>Payé</dt><dd>{{ gnf(ouverte.paye_gnf) }}</dd></div>
            <div v-if="ouverte.reste_gnf != null"><dt>Reste à payer</dt><dd :class="{ du: ouverte.reste_gnf > 0 }">{{ gnf(ouverte.reste_gnf) }}</dd></div>
            <div><dt>Formule</dt><dd>{{ ouverte.formule }}</dd></div>
          </dl>
          <p class="lettres">{{ ouverte.montant_lettres }}</p>
          <p class="conditions">{{ ouverte.conditions }}</p>
          <p v-if="ouverte.statut === 'a_approuver' && !ouverte.je_peux_approuver" class="info">
            En attente d'approbation par une autre personne (quatre yeux).
          </p>
          <p v-if="ouverte.statut === 'emise' && !ouverte.document_id" class="info">Le PDF n'est pas encore classé dans l'archive.</p>

          <template v-if="ouverte.nature === 'definitive'">
            <h4>Paiements</h4>
            <ul v-if="ouverte.paiements.length" class="paiements">
              <li v-for="p in ouverte.paiements" :key="p.id" :class="{ annule: p.annule_le }">
                <span>{{ gnf(p.montant_gnf) }} · {{ MODES[p.mode] }} · {{ dateFr(p.date_paiement) }}</span>
                <button v-if="peutGerer && !p.annule_le" type="button" class="btn btn-fantome petit-btn" @click="annulerPaiement(p)">Annuler</button>
                <em v-if="p.annule_le">annulé : {{ p.annule_motif }}</em>
              </li>
            </ul>
            <p v-else class="info">Aucun paiement enregistré.</p>
            <form v-if="paiementOuvert" class="form-paiement" @submit.prevent="enregistrerPaiement(ouverte)">
              <input v-model.number="paiement.montant_gnf" class="entree" type="number" min="1" :max="ouverte.reste_gnf ?? undefined" required aria-label="Montant" />
              <select v-model="paiement.mode" class="entree" aria-label="Mode"><option v-for="(t, k) in MODES" :key="k" :value="k">{{ t }}</option></select>
              <input v-model="paiement.date_paiement" class="entree" type="date" aria-label="Date" />
              <input v-model="paiement.detail" class="entree" maxlength="300" placeholder="Détail (facultatif)" />
              <div class="ligne-btn">
                <button type="button" class="btn btn-secondaire" @click="paiementOuvert = false">Annuler</button>
                <button type="submit" class="btn btn-primaire">Enregistrer</button>
              </div>
            </form>
            <button v-else-if="peutEcrire && (ouverte.reste_gnf ?? 0) > 0" type="button" class="btn btn-secondaire" @click="ouvrirPaiement(ouverte)">
              <HugeiconsIcon :icon="MoneyReceive02Icon" :size="16" /> Enregistrer un paiement
            </button>
          </template>
        </aside>
      </div>

      <template v-if="ouverte" #actions>
        <button v-if="peutEcrire" type="button" class="btn btn-fantome" @click="cycle(ouverte, ouverte.archived_at ? 'desarchiver' : 'archiver', ouverte.archived_at ? 'Facture sortie des archives.' : 'Facture archivée.')">
          <HugeiconsIcon :icon="Archive02Icon" :size="16" /> {{ ouverte.archived_at ? "Désarchiver" : "Archiver" }}
        </button>
        <template v-if="ouverte.statut === 'brouillon' && peutEcrire">
          <button type="button" class="btn btn-secondaire" @click="modifier(ouverte)"><HugeiconsIcon :icon="PencilEdit02Icon" :size="16" /> Modifier</button>
          <button type="button" class="btn btn-primaire" @click="cycle(ouverte, 'soumettre', 'Soumise : une autre personne doit l\'approuver.')"><HugeiconsIcon :icon="SentIcon" :size="16" /> Soumettre</button>
        </template>
        <template v-if="ouverte.statut === 'a_approuver'">
          <button v-if="peutGerer" type="button" class="btn btn-fantome" @click="cycle(ouverte, 'renvoyer', 'Renvoyée en brouillon.')"><HugeiconsIcon :icon="ArrowTurnBackwardIcon" :size="16" /> Renvoyer</button>
          <button v-if="peutGerer && ouverte.je_peux_approuver" type="button" class="btn btn-primaire" @click="approuver(ouverte)"><HugeiconsIcon :icon="CheckmarkBadge01Icon" :size="16" /> Approuver</button>
        </template>
        <button v-if="ouverte.statut === 'emise' && !ouverte.document_id && peutEcrire" type="button" class="btn btn-secondaire" @click="cycle(ouverte, 'classer', 'PDF classé dans l\'archive.')">Classer le PDF</button>
        <button v-if="ouverte.nature === 'proforma' && ouverte.statut === 'emise' && peutEcrire" type="button" class="btn btn-secondaire" @click="versDefinitive(ouverte)"><HugeiconsIcon :icon="Exchange01Icon" :size="16" /> Facture définitive</button>
        <button type="button" class="btn btn-primaire" :disabled="!urlApercu" @click="telecharger(ouverte)"><HugeiconsIcon :icon="Download04Icon" :size="16" /> PDF</button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.cadre {
  max-width: 1100px;
}
.outils {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 10px;
  padding: 14px;
  margin-bottom: 14px;
}
.recherche {
  flex: 1 1 260px;
  display: flex;
  align-items: center;
  gap: 8px;
  padding: 0 12px;
  min-height: 42px;
  border: 1px solid var(--bordure);
  border-radius: 12px;
  background: var(--blanc);
  color: var(--texte-discret);
  transition: border-color 0.2s, box-shadow 0.2s;
}
.recherche:focus-within {
  border-color: var(--primaire);
  box-shadow: var(--focus);
}
.recherche input {
  flex: 1;
  border: 0;
  outline: 0;
  background: transparent;
  font: inherit;
  color: var(--texte);
}
.petit {
  width: auto;
  flex: 0 0 auto;
}
.coche {
  display: flex;
  align-items: center;
  gap: 6px;
  font-size: 13px;
  color: var(--texte-doux);
}
.resume {
  display: grid;
  grid-template-columns: repeat(auto-fit, minmax(200px, 1fr));
  gap: 12px;
  margin-bottom: 14px;
}
.chiffre {
  padding: 16px 18px;
}
.chiffre span {
  font-size: 12.5px;
  color: var(--texte-discret);
}
.chiffre strong {
  display: block;
  margin-top: 4px;
  font-size: 22px;
  background: var(--degrade);
  -webkit-background-clip: text;
  background-clip: text;
  color: transparent;
}
.liste {
  display: grid;
  grid-template-columns: minmax(0, 1fr); /* la colonne ne dépasse jamais l'écran */
  gap: 10px;
}
.ligne {
  display: flex;
  align-items: center;
  gap: 14px;
  padding: 12px 14px;
  border: 1px solid var(--bordure);
  border-radius: 14px;
  background: var(--blanc);
  cursor: pointer;
}
.ligne.annule {
  opacity: 0.55;
}
.icone {
  display: grid;
  flex-shrink: 0;
  place-items: center;
  width: 42px;
  height: 42px;
  border-radius: 12px;
  background: var(--degrade);
  color: #fff;
}
.icone[data-nature="definitive"],
.icone[data-nature="paiement"] {
  background: linear-gradient(135deg, #00b894, #008a17);
}
.icone[data-nature="proforma"] {
  background: linear-gradient(135deg, #f47230, #f2a600);
}
.principal {
  flex: 1;
  min-width: 0;
}
.principal h3 {
  margin: 0;
  font-size: 14.5px;
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.principal p {
  margin: 2px 0 0;
  font-size: 12.5px;
  color: var(--texte-discret);
  white-space: nowrap;
  overflow: hidden;
  text-overflow: ellipsis;
}
.type {
  font-weight: 600;
  color: var(--texte-doux);
}
.meta {
  display: flex;
  flex-direction: column;
  align-items: flex-end;
  font-size: 12px;
  color: var(--texte-discret);
}
.meta strong {
  font-size: 13.5px;
  color: var(--texte);
}
.du {
  color: var(--danger);
  font-weight: 600;
}
.rappel {
  margin: 0;
  padding: 10px 12px;
  border-radius: 12px;
  background: color-mix(in srgb, var(--primaire) 6%, #fff);
  font-size: 13px;
  color: var(--texte-doux);
}
h4 {
  margin: 14px 0 6px;
  font-size: 13.5px;
}
.zone {
  min-height: auto;
  padding: 10px 12px;
  resize: vertical;
}
.detail {
  display: grid;
  grid-template-columns: minmax(0, 1.5fr) minmax(240px, 1fr);
  gap: 16px;
}
.apercu {
  height: min(70vh, 720px);
  border: 1px solid var(--bordure);
  border-radius: 14px;
  overflow: hidden;
  background: var(--surface);
}
.apercu iframe {
  width: 100%;
  height: 100%;
  border: 0;
}
.panneau {
  display: flex;
  flex-direction: column;
  gap: 8px;
  min-width: 0;
}
.pastilles {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
.infos {
  display: grid;
  grid-template-columns: 1fr 1fr;
  gap: 10px;
  margin: 4px 0;
}
.infos dt {
  font-size: 11.5px;
  color: var(--texte-discret);
}
.infos dd {
  margin: 2px 0 0;
  font-size: 13.5px;
  font-weight: 600;
}
.lettres {
  margin: 0;
  font-size: 12.5px;
  font-style: italic;
  color: var(--texte-doux);
}
.conditions,
.info {
  margin: 0;
  font-size: 12.5px;
  color: var(--texte-discret);
}
.paiements {
  display: grid;
  gap: 6px;
  margin: 0;
  padding: 0;
  list-style: none;
  font-size: 12.5px;
}
.paiements li {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  padding: 8px 10px;
  border-radius: 10px;
  background: var(--surface);
}
.paiements li.annule span {
  text-decoration: line-through;
  opacity: 0.6;
}
.petit-btn {
  padding: 2px 8px;
  min-height: 0;
  font-size: 12px;
}
.form-paiement {
  display: grid;
  gap: 8px;
}
.ligne-btn {
  display: flex;
  justify-content: flex-end;
  gap: 8px;
}
@media (max-width: 860px) {
  .detail {
    grid-template-columns: 1fr;
  }
  .apercu {
    height: 60vh;
  }
}
@media (max-width: 640px) {
  .meta {
    display: none;
  }
}
</style>
