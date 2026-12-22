<script setup lang="ts">
// Ventes et CRM › Devis et propositions : la facture proforma TRILLIONX préparée depuis une
// opportunité. Les prix viennent du catalogue et la base calcule tout (remise plafonnée comprise) ;
// la Finance ou l'Administration approuve à quatre yeux ; le commercial suit la réponse du client.
import {
  Add01Icon,
  Archive02Icon,
  CheckmarkCircle02Icon,
  Download04Icon,
  File02Icon,
  MailSend01Icon,
  RefreshIcon,
  SentIcon,
  SparklesIcon,
  Cancel01Icon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api, apiFichier } from "@/lib/api";
import { demanderATrix } from "@/lib/assistant";
import { gnf, laDate } from "@/lib/format";
import { essayer, json } from "@/lib/requete";

const props = defineProps<{ peutEcrire: boolean }>();

type Etat = "brouillon" | "a_approuver" | "a_envoyer" | "envoye" | "accepte" | "refuse" | "expire";
interface Devis {
  id: string;
  numero: string | null;
  etat: Etat;
  affaire: string | null;
  deal_id: string;
  client_nom: string;
  client_responsable: string;
  client_email: string | null;
  produit: string | null;
  formule: string | null;
  quantite: number;
  remise_pct: number;
  montant_brut: number;
  net_a_payer: number;
  date_facture: string;
  valide_jusqu_au: string | null;
  suivi_le: string | null;
  suivi_motif: string | null;
  conditions: string;
  objet: string;
}
interface Resume {
  en_attente_nombre: number;
  en_attente_montant: number;
  a_approuver: number;
  a_envoyer: number;
  acceptes_montant: number;
  taux_acceptation: number | null;
}
interface Etape {
  id: string;
  is_won: boolean;
  is_lost: boolean;
}
interface Opportunite {
  id: string;
  title: string;
  product_id: string;
  stage_id: string;
  amount_gnf: number;
}
interface Formule {
  id: string;
  name: string;
  prix_gnf: number;
  periodicite: string;
}
interface Produit {
  id: string;
  name: string;
  formules: Formule[];
}

const ETATS: Record<Etat, { libelle: string; classe: string }> = {
  brouillon: { libelle: "Brouillon", classe: "neutre" },
  a_approuver: { libelle: "À approuver", classe: "alerte" },
  a_envoyer: { libelle: "Prêt à envoyer", classe: "" },
  envoye: { libelle: "Envoyé, en attente", classe: "" },
  accepte: { libelle: "Accepté", classe: "succes" },
  refuse: { libelle: "Refusé", classe: "danger" },
  expire: { libelle: "Expiré", classe: "neutre" },
};
const FILTRES: (Etat | "tous")[] = ["tous", "brouillon", "a_approuver", "a_envoyer", "envoye", "accepte", "refuse", "expire"];

const devis = ref<Devis[]>([]);
const resume = ref<Resume | null>(null);
const remiseMax = ref(0);
const chargement = ref(true);
const filtre = ref<Etat | "tous">("tous");
const enCours = ref<string | null>(null);

async function charger() {
  chargement.value = true;
  const r = await essayer(() => api<{ devis: Devis[]; resume: Resume; remise_max_pct: number }>("/devis"));
  if (r) {
    devis.value = r.devis;
    resume.value = r.resume;
    remiseMax.value = r.remise_max_pct;
  }
  chargement.value = false;
}
onMounted(charger);

const compte = (e: Etat) => devis.value.filter((d) => d.etat === e).length;
const visibles = computed(() => (filtre.value === "tous" ? devis.value : devis.value.filter((d) => d.etat === filtre.value)));

// --- Nouveau devis ---------------------------------------------------------------------------
const modale = ref(false);
const opportunites = ref<Opportunite[]>([]);
const produits = ref<Produit[]>([]);
const form = ref({ deal_id: "", offer_id: "", quantite: 1, remise_pct: 0, valide_jusqu_au: "" });
const erreurForm = ref("");

const plusTrente = () => {
  const d = new Date();
  d.setDate(d.getDate() + 30);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
};

async function ouvrirCreation(dealId = "") {
  erreurForm.value = "";
  form.value = { deal_id: dealId, offer_id: "", quantite: 1, remise_pct: 0, valide_jusqu_au: plusTrente() };
  modale.value = true;
  if (!opportunites.value.length) {
    const [etapes, opps, cat] = await Promise.all([
      essayer(() => api<Etape[]>("/crm/etapes")),
      essayer(() => api<Opportunite[]>("/crm/opportunites?limite=200")),
      essayer(() => api<Produit[]>("/crm/catalogue")),
    ]);
    const closes = new Set((etapes ?? []).filter((e) => e.is_won || e.is_lost).map((e) => e.id));
    opportunites.value = (opps ?? []).filter((o) => !closes.has(o.stage_id));
    produits.value = cat ?? [];
  }
  choisirFormuleParDefaut();
}
const affaire = computed(() => opportunites.value.find((o) => o.id === form.value.deal_id) ?? null);
const formules = computed(() => {
  const p = produits.value.find((x) => x.id === affaire.value?.product_id);
  return p ? [{ produit: p, formules: p.formules }] : produits.value.map((x) => ({ produit: x, formules: x.formules }));
});
function choisirFormuleParDefaut() {
  const toutes = formules.value.flatMap((g) => g.formules);
  if (!toutes.some((f) => f.id === form.value.offer_id)) form.value.offer_id = toutes[0]?.id ?? "";
}
const formule = computed(() => produits.value.flatMap((p) => p.formules).find((f) => f.id === form.value.offer_id) ?? null);
const apercu = computed(() => {
  if (!formule.value) return null;
  const brut = formule.value.prix_gnf * (form.value.quantite || 0);
  const remise = Math.round((brut * form.value.remise_pct) / 100);
  return { brut, remise, net: brut - remise };
});

async function creer() {
  erreurForm.value = "";
  if (!form.value.deal_id) return void (erreurForm.value = "Choisissez l'opportunité.");
  if (!form.value.offer_id) return void (erreurForm.value = "Choisissez la formule du catalogue.");
  if (!(form.value.quantite >= 1)) return void (erreurForm.value = "La quantité doit être d'au moins 1.");
  enCours.value = "creation";
  const r = await essayer(
    () => api<Devis>("/devis", json({ ...form.value, valide_jusqu_au: form.value.valide_jusqu_au || null })),
    "Devis préparé : soumettez-le pour approbation.",
  );
  enCours.value = null;
  if (r) {
    modale.value = false;
    filtre.value = "tous";
    await charger();
  }
}

// --- Actions ---------------------------------------------------------------------------------
async function agir(d: Devis, operation: () => Promise<unknown>, succes: string) {
  enCours.value = d.id;
  const r = await essayer(operation, succes);
  enCours.value = null;
  if (r) await charger();
}
const soumettre = (d: Devis) =>
  agir(d, () => api(`/factures/${d.id}/soumettre`, json({})), "Devis soumis : la Finance est prévenue.");
const archiver = (d: Devis) => agir(d, () => api(`/factures/${d.id}/archiver`, json({})), "Devis archivé.");
const suivre = (d: Devis, suivi: "envoye" | "accepte", succes: string) =>
  agir(d, () => api(`/devis/${d.id}/suivi`, json({ suivi })), succes);

const refus = ref<Devis | null>(null);
const motif = ref("");
async function confirmerRefus() {
  const d = refus.value;
  if (!d || motif.value.trim().length < 3) return;
  await agir(d, () => api(`/devis/${d.id}/suivi`, json({ suivi: "refuse", motif: motif.value.trim() })), "Refus enregistré.");
  refus.value = null;
  motif.value = "";
}

async function telecharger(d: Devis) {
  const blob = await essayer(() => apiFichier(`/factures/${d.id}/pdf`));
  if (!blob) return;
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = `${d.numero ?? "devis-brouillon"}.pdf`;
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 10_000);
}

function emailTrix(d: Devis) {
  demanderATrix(
    `Rédige l'e-mail qui accompagne notre devis ${d.numero} pour ${d.client_nom}` +
      `${d.client_responsable ? ` (à l'attention de ${d.client_responsable})` : ""} : ${d.produit ?? ""} – ${d.formule ?? ""} (quantité ${d.quantite}), ` +
      `montant ${gnf(d.net_a_payer)}${d.remise_pct > 0 ? ` après une remise de ${pct(d.remise_pct)}` : ""}, ` +
      `valable jusqu'au ${d.valide_jusqu_au ? laDate(d.valide_jusqu_au) : "—"}. Conditions : ${d.conditions} ` +
      "Ton professionnel et chaleureux, court. Prépare seulement le texte : n'envoie rien sans mon accord.",
  );
}
function analyseTrix() {
  const ouverts = devis.value
    .filter((d) => d.etat === "envoye" || d.etat === "a_envoyer" || d.etat === "expire")
    .slice(0, 15)
    .map((d) => `- ${d.numero} · ${d.client_nom} · ${gnf(d.net_a_payer)} · ${ETATS[d.etat].libelle}${d.suivi_le ? ` depuis le ${laDate(d.suivi_le)}` : ""}`);
  const refuses = devis.value.filter((d) => d.etat === "refuse").slice(0, 10).map((d) => `- ${d.client_nom} : ${d.suivi_motif}`);
  demanderATrix(
    `Voici mes devis en cours :\n${ouverts.join("\n") || "(aucun)"}\n\nMotifs des derniers refus :\n${refuses.join("\n") || "(aucun)"}\n\n` +
      "Dis-moi quels devis relancer en premier et comment, et ce que les refus m'apprennent. Prépare les relances sans rien envoyer.",
  );
}

const pct = (n: number) => `${new Intl.NumberFormat("fr-FR", { maximumFractionDigits: 2 }).format(n)} %`;
/** Une barre d'actions seulement s'il y a au moins un bouton à montrer. */
const aDesActions = (d: Devis) =>
  !!d.numero || (props.peutEcrire && ["brouillon", "a_envoyer", "envoye", "expire"].includes(d.etat));

const joursRestants = (d: Devis) =>
  d.valide_jusqu_au ? Math.ceil((new Date(`${d.valide_jusqu_au}T23:59:59`).getTime() - Date.now()) / 86_400_000) : null;
</script>

<template>
  <div class="devis">
    <section v-if="resume" class="indicateurs">
      <div class="carte"><span>En attente de réponse</span><strong>{{ gnf(resume.en_attente_montant) }}</strong><small>{{ resume.en_attente_nombre }} devis envoyé(s)</small></div>
      <div class="carte"><span>Prêts à envoyer</span><strong>{{ resume.a_envoyer }}</strong><small>{{ resume.a_approuver }} en attente d'approbation</small></div>
      <div class="carte"><span>Taux d'acceptation</span><strong>{{ resume.taux_acceptation === null ? "—" : `${resume.taux_acceptation} %` }}</strong><small>sur les réponses reçues</small></div>
      <div class="carte"><span>Acceptés</span><strong>{{ gnf(resume.acceptes_montant) }}</strong><small>montant signé</small></div>
    </section>

    <div class="barre-outils">
      <div class="filtres" role="tablist" aria-label="Filtrer les devis">
        <button
          v-for="f in FILTRES.filter((x) => x === 'tous' || x === filtre || compte(x) > 0)"
          :key="f"
          type="button"
          role="tab"
          :aria-selected="filtre === f"
          :class="{ actif: filtre === f }"
          @click="filtre = f"
        >
          {{ f === "tous" ? "Tous" : ETATS[f].libelle }}
          <span class="compte">{{ f === "tous" ? devis.length : compte(f) }}</span>
        </button>
      </div>
      <button v-if="devis.length" type="button" class="btn btn-secondaire" @click="analyseTrix">
        <HugeiconsIcon :icon="SparklesIcon" :size="18" /> Relances avec TRIX
      </button>
      <button v-if="props.peutEcrire" type="button" class="btn btn-primaire" @click="ouvrirCreation()">
        <HugeiconsIcon :icon="Add01Icon" :size="18" /> Nouveau devis
      </button>
      <button type="button" class="btn btn-fantome" :disabled="chargement" aria-label="Actualiser" @click="charger">
        <HugeiconsIcon :icon="RefreshIcon" :size="18" />
      </button>
    </div>

    <div v-if="chargement && !devis.length" class="liste">
      <div v-for="i in 3" :key="i" class="squelette" style="height: 130px; border-radius: 14px"></div>
    </div>
    <section v-else-if="!visibles.length" class="carte">
      <EtatVide
        :icone="File02Icon"
        :titre="devis.length ? 'Aucun devis dans cette catégorie' : 'Aucun devis pour le moment'"
        :texte="devis.length ? '' : 'Préparez un devis depuis une opportunité : les prix viennent du catalogue, la Finance l\'approuve, puis vous suivez la réponse du client.'"
      />
    </section>

    <ul v-else class="liste">
      <li v-for="(d, i) in visibles" :key="d.id" class="carte fiche apparait" :style="{ '--i': i }">
        <div class="entete">
          <div class="identite">
            <p class="numero">{{ d.numero ?? (d.etat === "brouillon" ? "Brouillon" : "Numéro attribué à l'approbation") }}</p>
            <h3>{{ d.client_nom }}</h3>
            <p class="discret">{{ d.affaire }} · {{ d.produit }} – {{ d.formule }} × {{ d.quantite }}</p>
          </div>
          <div class="montant">
            <strong>{{ gnf(d.net_a_payer) }}</strong>
            <small v-if="d.remise_pct > 0">remise {{ pct(d.remise_pct) }} (avant : {{ gnf(d.montant_brut) }})</small>
          </div>
        </div>
        <div class="details">
          <span class="pastille-etat" :class="ETATS[d.etat].classe">{{ ETATS[d.etat].libelle }}</span>
          <span>Daté du {{ laDate(d.date_facture) }}</span>
          <span v-if="d.valide_jusqu_au && ['a_envoyer', 'envoye'].includes(d.etat)" :class="{ urgent: (joursRestants(d) ?? 99) <= 5 }">
            Valable jusqu'au {{ laDate(d.valide_jusqu_au) }} ({{ joursRestants(d) }} j)
          </span>
          <span v-if="d.etat === 'expire' && d.valide_jusqu_au">Expiré le {{ laDate(d.valide_jusqu_au) }}</span>
          <span v-if="d.suivi_le && d.etat !== 'expire'">Mis à jour le {{ laDate(d.suivi_le) }}</span>
        </div>
        <p v-if="d.etat === 'refuse' && d.suivi_motif" class="motif">Motif du refus : {{ d.suivi_motif }}</p>
        <p v-if="d.etat === 'a_approuver'" class="info">En attente de l'accord de la Finance ou de l'Administration (une autre personne que vous).</p>

        <footer v-if="aDesActions(d)" class="actions">
          <template v-if="props.peutEcrire && d.etat === 'brouillon'">
            <button type="button" class="btn btn-primaire btn-petit" :disabled="enCours === d.id" @click="soumettre(d)">
              <HugeiconsIcon :icon="SentIcon" :size="16" /> Soumettre pour approbation
            </button>
            <button type="button" class="btn btn-fantome btn-petit" :disabled="enCours === d.id" @click="archiver(d)">
              <HugeiconsIcon :icon="Archive02Icon" :size="16" /> Archiver
            </button>
          </template>
          <button v-if="d.numero" type="button" class="btn btn-secondaire btn-petit" @click="telecharger(d)">
            <HugeiconsIcon :icon="Download04Icon" :size="16" /> PDF
          </button>
          <template v-if="props.peutEcrire && ['a_envoyer', 'envoye'].includes(d.etat)">
            <button type="button" class="btn btn-secondaire btn-petit" @click="emailTrix(d)">
              <HugeiconsIcon :icon="MailSend01Icon" :size="16" /> E-mail avec TRIX
            </button>
            <button v-if="d.etat === 'a_envoyer'" type="button" class="btn btn-secondaire btn-petit" :disabled="enCours === d.id"
                    @click="suivre(d, 'envoye', 'Devis marqué comme envoyé.')">
              <HugeiconsIcon :icon="SentIcon" :size="16" /> Marquer envoyé
            </button>
            <button type="button" class="btn btn-succes btn-petit" :disabled="enCours === d.id"
                    @click="suivre(d, 'accepte', 'Bravo ! Opportunité gagnée, la Finance est prévenue.')">
              <HugeiconsIcon :icon="CheckmarkCircle02Icon" :size="16" /> Accepté
            </button>
            <button type="button" class="btn btn-fantome btn-petit" :disabled="enCours === d.id" @click="refus = d">
              <HugeiconsIcon :icon="Cancel01Icon" :size="16" /> Refusé
            </button>
          </template>
          <button v-if="props.peutEcrire && d.etat === 'expire'" type="button" class="btn btn-secondaire btn-petit" @click="ouvrirCreation(d.deal_id)">
            <HugeiconsIcon :icon="Add01Icon" :size="16" /> Refaire un devis
          </button>
        </footer>
      </li>
    </ul>

    <Modale :ouverte="modale" titre="Nouveau devis" large @fermer="modale = false">
      <form id="form-devis" class="grille-formulaire" novalidate @submit.prevent="creer">
        <label class="champ pleine">Opportunité *
          <select v-model="form.deal_id" class="entree" @change="choisirFormuleParDefaut">
            <option value="" disabled>Choisir une opportunité en cours</option>
            <option v-for="o in opportunites" :key="o.id" :value="o.id">{{ o.title }}</option>
          </select>
          <small v-if="!opportunites.length" class="aide">Aucune opportunité en cours : créez-en une dans « Opportunités ».</small>
        </label>
        <label class="champ pleine">Formule du catalogue *
          <select v-model="form.offer_id" class="entree">
            <optgroup v-for="g in formules" :key="g.produit.id" :label="g.produit.name">
              <option v-for="f in g.formules" :key="f.id" :value="f.id">{{ f.name }} — {{ gnf(f.prix_gnf) }}</option>
            </optgroup>
          </select>
        </label>
        <label class="champ">Quantité *
          <input v-model.number="form.quantite" class="entree" type="number" min="1" max="1000" inputmode="numeric" />
        </label>
        <label class="champ">Valable jusqu'au
          <input v-model="form.valide_jusqu_au" class="entree" type="date" />
        </label>
        <label class="champ pleine">Remise : <strong>{{ pct(form.remise_pct) }}</strong>
          <input v-model.number="form.remise_pct" type="range" min="0" :max="remiseMax" step="0.5" :disabled="remiseMax === 0" />
          <small class="aide">Plafond fixé par l'administration : {{ pct(remiseMax) }}. La remise est relue par l'approbateur.</small>
        </label>
        <div v-if="apercu" class="apercu pleine">
          <span>Montant catalogue <strong>{{ gnf(apercu.brut) }}</strong></span>
          <span v-if="apercu.remise">Remise <strong>− {{ gnf(apercu.remise) }}</strong></span>
          <span class="net">Net à payer <strong>{{ gnf(apercu.net) }}</strong></span>
          <small>Aperçu : le montant officiel est recalculé par la base depuis le catalogue.</small>
        </div>
        <p class="aide pleine">Le client (nom, ville, téléphone, e-mail, responsable) est repris de l'opportunité ; vous pourrez le corriger dans Facturation avant l'approbation si besoin.</p>
        <p v-if="erreurForm" class="erreur-form pleine" role="alert">{{ erreurForm }}</p>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="modale = false">Annuler</button>
        <button type="submit" form="form-devis" class="btn btn-primaire" :disabled="enCours === 'creation'">Préparer le devis</button>
      </template>
    </Modale>

    <Modale :ouverte="!!refus" titre="Devis refusé par le client" @fermer="refus = null">
      <form id="form-refus" class="grille-formulaire" novalidate @submit.prevent="confirmerRefus">
        <label class="champ pleine">Pourquoi le client a-t-il refusé ? *
          <textarea v-model="motif" class="entree" rows="3" maxlength="500" placeholder="Ex. budget insuffisant cette année, a choisi un concurrent…"></textarea>
          <small class="aide">Le motif aide TRIX à comprendre les refus et à mieux vendre.</small>
        </label>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="refus = null">Annuler</button>
        <button type="submit" form="form-refus" class="btn btn-primaire" :disabled="motif.trim().length < 3">Enregistrer le refus</button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.devis {
  max-width: 1080px;
}
.indicateurs {
  display: grid;
  grid-template-columns: repeat(4, minmax(0, 1fr));
  gap: 12px;
  margin-bottom: 18px;
}
.indicateurs .carte {
  display: grid;
  gap: 4px;
  min-width: 0;
  padding: 14px 16px;
}
.indicateurs span,
.indicateurs small {
  color: var(--texte-discret);
  font-size: 13px;
}
.indicateurs strong {
  font-size: 20px;
  overflow-wrap: anywhere;
}
.filtres {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
.filtres button {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 7px 12px;
  border: 1px solid var(--bordure, #e2e8f0);
  border-radius: 999px;
  background: #fff;
  color: var(--texte-doux);
  font: inherit;
  font-size: 13px;
  cursor: pointer;
}
.filtres button.actif {
  border-color: var(--bleu-600, #2563eb);
  background: var(--bleu-50);
  color: var(--bleu-700, #1d4ed8);
  font-weight: 600;
}
.compte {
  min-width: 20px;
  padding: 0 6px;
  border-radius: 999px;
  background: #f1f5f9;
  font-size: 12px;
  text-align: center;
}
.liste {
  display: flex;
  flex-direction: column;
  gap: 12px;
  margin: 0;
  padding: 0;
  list-style: none;
}
.fiche {
  padding: 16px 18px;
}
.entete {
  display: flex;
  justify-content: space-between;
  gap: 12px;
}
.identite {
  min-width: 0;
}
.numero {
  margin: 0;
  color: var(--bleu-700, #1d4ed8);
  font-size: 12px;
  font-weight: 700;
  letter-spacing: 0.02em;
}
h3 {
  margin: 2px 0;
  font-size: 16px;
  overflow-wrap: anywhere;
}
.discret {
  margin: 0;
  color: var(--texte-discret);
  font-size: 13px;
  overflow-wrap: anywhere;
}
.montant {
  display: grid;
  flex: none;
  justify-items: end;
  text-align: right;
}
.montant strong {
  font-size: 18px;
}
.montant small {
  color: #15803d;
  font-size: 12px;
}
.details {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 6px 14px;
  margin-top: 10px;
  color: var(--texte-doux);
  font-size: 13px;
}
.urgent {
  color: #c2410c;
  font-weight: 600;
}
.motif,
.info {
  margin: 10px 0 0;
  padding: 8px 12px;
  border-radius: 10px;
  font-size: 13px;
}
.motif {
  background: #fef2f2;
  color: #991b1b;
}
.info {
  background: #fff7ed;
  color: #9a3412;
}
.actions {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
  margin-top: 14px;
  padding-top: 12px;
  border-top: 1px solid #eef2f7;
}
.btn-succes {
  border-color: #16a34a;
  background: #16a34a;
  color: #fff;
}
.apercu {
  display: flex;
  flex-wrap: wrap;
  align-items: baseline;
  gap: 6px 18px;
  padding: 12px 14px;
  border-radius: 12px;
  background: var(--bleu-50);
  font-size: 14px;
}
.apercu .net strong {
  color: #1e3a8a;
  font-size: 17px;
}
.apercu small {
  flex-basis: 100%;
  color: var(--texte-discret);
  font-size: 12px;
}
input[type="range"] {
  width: 100%;
  accent-color: #1d4ed8;
}
@media (max-width: 860px) {
  .indicateurs {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
}
@media (max-width: 640px) {
  .indicateurs strong {
    font-size: 16px;
  }
  .filtres {
    flex-wrap: nowrap;
    flex-basis: 100%;
    overflow-x: auto;
    padding-bottom: 4px;
    scrollbar-width: none;
  }
  .filtres button {
    flex: none;
  }
  .entete {
    flex-direction: column;
  }
  .montant {
    justify-items: start;
    text-align: left;
  }
}
</style>
