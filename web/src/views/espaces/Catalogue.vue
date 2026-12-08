<script setup lang="ts">
import { Add01Icon, Archive02Icon, Delete02Icon, PackageIcon, PencilEdit02Icon, StarIcon, WifiOff01Icon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, reactive, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api } from "@/lib/api";
import { HORS_LIGNE, PERIODES, PUBLICS, type FicheProduit, type Formule, type Objection, type Produit } from "@/lib/crm";
import { gnf } from "@/lib/format";
import { essayer, json } from "@/lib/requete";

// Catalogue officiel : la seule source des prix et des arguments que TRIX a le droit d'utiliser.
const props = defineProps<{ peutGerer: boolean }>();
const produits = ref<FicheProduit[]>([]);
const chargement = ref(true);
const nom = ref("");
const ouvertId = ref<string | null>(null);
const onglet = ref<"fiche" | "formules">("formules");
const ouvert = computed(() => produits.value.find((p) => p.id === ouvertId.value) ?? null);

async function charger() {
  produits.value = (await essayer(() => api<FicheProduit[]>("/crm/catalogue"))) ?? [];
  chargement.value = false;
}
onMounted(charger);

function aPartirDe(p: FicheProduit): string {
  const payants = p.formules.filter((f) => f.prix_gnf > 0);
  if (!payants.length) return p.formules.length ? "Essai gratuit" : "Prix à valider";
  const min = payants.reduce((a, b) => (a.prix_gnf <= b.prix_gnf ? a : b));
  return `${payants.length > 1 ? "Dès " : ""}${gnf(min.prix_gnf)} ${PERIODES[min.periodicite]}`;
}

async function ajouter() {
  const p = await essayer(
    () => api<Produit>("/crm/produits", json({ name: nom.value, position: (produits.value.at(-1)?.position ?? 0) + 1 })),
    "Produit ajouté.",
  );
  if (p) {
    nom.value = "";
    await charger();
  }
}

async function archiverProduit(p: FicheProduit) {
  if (await essayer(() => api(`/crm/produits/${p.id}/archiver`, json({})), "Produit archivé.")) {
    ouvertId.value = null;
    produits.value = produits.value.filter((x) => x.id !== p.id);
  }
}

// ------------------------------------------------------------------ fiche
const edition = ref(false);
const fiche = reactive({
  code: "",
  statut: "disponible" as FicheProduit["statut"],
  resume: "",
  clients: "",
  probleme: "",
  avantages: "",
  distinction: "",
  hors_ligne: "a_verifier" as FicheProduit["hors_ligne"],
  objections: [] as Objection[],
  mise_en_place: "",
  a_venir: "",
  references_clients: "",
  references_autorisees: false,
});
const lignes = (t: string) => t.split("\n").map((l) => l.trim()).filter(Boolean);

function editerFiche() {
  const p = ouvert.value!;
  Object.assign(fiche, {
    ...p,
    code: p.code ?? "",
    avantages: p.avantages.join("\n"),
    a_venir: p.a_venir.join("\n"),
    objections: p.objections.map((o) => ({ ...o })),
  });
  edition.value = true;
}

async function enregistrerFiche() {
  const p = ouvert.value!;
  const corps = {
    ...fiche,
    code: fiche.code.trim().toUpperCase() || undefined,
    avantages: lignes(fiche.avantages),
    a_venir: lignes(fiche.a_venir),
    objections: fiche.objections.filter((o) => o.objection.trim() && o.reponse.trim()),
  };
  const maj = await essayer(() => api<FicheProduit>(`/crm/produits/${p.id}/fiche`, json(corps, "PATCH")), "Fiche enregistrée.");
  if (maj) {
    Object.assign(p, maj);
    edition.value = false;
  }
}

// ------------------------------------------------------------------ formules
const formuleOuverte = ref(false);
const formuleId = ref<string | null>(null);
const formule = reactive({
  name: "",
  public_cible: "tous" as Formule["public_cible"],
  prix_gnf: 0,
  periodicite: "an" as Formule["periodicite"],
  contenu: "",
  recommandee: false,
  acompte_type: "aucun" as Formule["acompte_type"],
  acompte_valeur: 0,
  acompte_moment: "",
  solde_mois: 0,
});

function editerFormule(f?: Formule) {
  formuleId.value = f?.id ?? null;
  Object.assign(
    formule,
    f
      ? { ...f, contenu: f.contenu.join("\n") }
      : { name: "", public_cible: "tous", prix_gnf: 0, periodicite: "an", contenu: "", recommandee: false, acompte_type: "aucun", acompte_valeur: 0, acompte_moment: "", solde_mois: 0 },
  );
  formuleOuverte.value = true;
}

async function enregistrerFormule() {
  const p = ouvert.value!;
  const sansAcompte = formule.acompte_type === "aucun";
  const corps = {
    name: formule.name,
    public_cible: formule.public_cible,
    prix_gnf: formule.prix_gnf,
    periodicite: formule.periodicite,
    contenu: lignes(formule.contenu),
    recommandee: formule.recommandee,
    acompte_type: formule.acompte_type,
    acompte_valeur: sansAcompte ? 0 : formule.acompte_valeur,
    acompte_moment: sansAcompte ? "" : formule.acompte_moment,
    solde_mois: sansAcompte ? 0 : formule.solde_mois,
  };
  const f = await essayer(
    () =>
      formuleId.value
        ? api<Formule>(`/crm/formules/${formuleId.value}`, json(corps, "PATCH"))
        : api<Formule>(`/crm/produits/${p.id}/formules`, json(corps)),
    "Formule enregistrée.",
  );
  if (f) {
    const i = p.formules.findIndex((x) => x.id === f.id);
    if (i >= 0) p.formules[i] = f;
    else p.formules.push(f);
    formuleOuverte.value = false;
  }
}

async function archiverFormule(f: Formule) {
  const p = ouvert.value!;
  if (await essayer(() => api(`/crm/formules/${f.id}/archiver`, json({})), "Formule archivée.")) {
    p.formules = p.formules.filter((x) => x.id !== f.id);
  }
}

function ouvrir(p: FicheProduit) {
  ouvertId.value = p.id;
  onglet.value = "formules";
  edition.value = false;
}
void props;
</script>

<template>
  <div class="cadre">
    <form v-if="peutGerer" class="ajout apparait" @submit.prevent="ajouter">
      <input v-model="nom" class="entree" maxlength="80" placeholder="Nom du nouveau produit" />
      <button type="submit" class="btn btn-primaire" :disabled="!nom.trim()"><HugeiconsIcon :icon="Add01Icon" :size="18" /> Ajouter</button>
    </form>

    <div v-if="chargement" class="grille">
      <div v-for="i in 5" :key="i" class="squelette" style="height: 190px; border-radius: 18px"></div>
    </div>
    <section v-else-if="!produits.length" class="carte">
      <EtatVide :icone="PackageIcon" titre="Aucun produit" texte="Ajoutez les produits que vous vendez : TRIX ne citera que ce catalogue." />
    </section>
    <TransitionGroup v-else tag="div" name="liste" class="grille">
      <button
        v-for="(p, i) in produits"
        :key="p.id"
        v-reflet
        type="button"
        class="carte carte-vivante produit apparait"
        :style="{ '--i': i }"
        @click="ouvrir(p)"
      >
        <div class="entete">
          <span class="icone">{{ p.code ?? p.name.slice(0, 2).toUpperCase() }}</span>
          <span class="pastille-etat" :class="p.statut === 'disponible' ? 'succes' : 'alerte'">
            {{ p.statut === "disponible" ? "Disponible" : "En lancement" }}
          </span>
        </div>
        <h3>{{ p.name }}</h3>
        <p class="resume">{{ p.resume || "Fiche à compléter." }}</p>
        <div class="pied">
          <strong>{{ aPartirDe(p) }}</strong>
          <span v-if="p.hors_ligne === 'total'" class="hors-ligne"><HugeiconsIcon :icon="WifiOff01Icon" :size="14" /> Hors ligne</span>
        </div>
      </button>
    </TransitionGroup>

    <!-- Détail d'un produit -->
    <Modale :ouverte="!!ouvert" :titre="ouvert?.name ?? ''" large @fermer="ouvertId = null">
      <template v-if="ouvert">
        <div class="onglets">
          <button type="button" :class="{ actif: onglet === 'formules' }" @click="onglet = 'formules'">Formules et tarifs</button>
          <button type="button" :class="{ actif: onglet === 'fiche' }" @click="onglet = 'fiche'">Fiche commerciale</button>
        </div>

        <!-- Formules -->
        <div v-if="onglet === 'formules'" class="formules">
          <p v-if="!ouvert.formules.length" class="discret">Aucun prix validé : TRIX ne donnera pas de prix pour ce produit.</p>
          <article v-for="f in ouvert.formules" :key="f.id" class="formule" :class="{ recommandee: f.recommandee }">
            <header>
              <div>
                <h4>{{ f.name }} <HugeiconsIcon v-if="f.recommandee" :icon="StarIcon" :size="14" class="etoile" /></h4>
                <span class="discret">{{ PUBLICS[f.public_cible] }}</span>
              </div>
              <div class="prix">
                <strong>{{ f.prix_gnf ? gnf(f.prix_gnf) : "Gratuit" }}</strong>
                <span v-if="f.prix_gnf">{{ PERIODES[f.periodicite] }}</span>
              </div>
            </header>
            <ul v-if="f.contenu.length" class="contenu">
              <li v-for="c in f.contenu" :key="c">{{ c }}</li>
            </ul>
            <ol v-if="f.echeancier.length > 1" class="echeancier">
              <li v-for="e in f.echeancier" :key="e.libelle">
                <span>{{ e.libelle }}</span><strong>{{ gnf(e.montant_gnf) }}</strong>
              </li>
            </ol>
            <footer v-if="peutGerer">
              <button type="button" class="btn btn-fantome" @click="editerFormule(f)"><HugeiconsIcon :icon="PencilEdit02Icon" :size="16" /> Modifier</button>
              <button type="button" class="btn btn-fantome" @click="archiverFormule(f)"><HugeiconsIcon :icon="Archive02Icon" :size="16" /> Archiver</button>
            </footer>
          </article>
          <button v-if="peutGerer" type="button" class="btn btn-secondaire" @click="editerFormule()"><HugeiconsIcon :icon="Add01Icon" :size="16" /> Ajouter une formule</button>
          <p class="discret">Prix en GNF, sans TVA. L'échéancier est calculé par le serveur ; aucune remise sans l'accord de la direction.</p>
        </div>

        <!-- Fiche : lecture -->
        <div v-else-if="!edition" class="fiche">
          <p class="hors-ligne-ligne"><HugeiconsIcon :icon="WifiOff01Icon" :size="15" /> {{ HORS_LIGNE[ouvert.hors_ligne] }}</p>
          <section v-for="[titre, texte] in ([['En une phrase', ouvert.resume], ['Pour quels clients', ouvert.clients], ['Problème résolu', ouvert.probleme], ['Ce qui le distingue', ouvert.distinction], ['Mise en place', ouvert.mise_en_place]] as const)" :key="titre">
            <template v-if="texte">
              <h4>{{ titre }}</h4>
              <p>{{ texte }}</p>
            </template>
          </section>
          <section v-if="ouvert.avantages.length">
            <h4>Avantages</h4>
            <ul><li v-for="a in ouvert.avantages" :key="a">{{ a }}</li></ul>
          </section>
          <section v-if="ouvert.objections.length">
            <h4>Objections et réponses</h4>
            <details v-for="o in ouvert.objections" :key="o.objection" class="objection">
              <summary>« {{ o.objection }} »</summary>
              <p>{{ o.reponse }}</p>
            </details>
          </section>
          <section v-if="ouvert.a_venir.length">
            <h4>Bientôt disponible</h4>
            <ul><li v-for="a in ouvert.a_venir" :key="a">{{ a }}</li></ul>
          </section>
          <section v-if="ouvert.references_clients">
            <h4>Références clients</h4>
            <p>{{ ouvert.references_clients }}</p>
            <span class="pastille-etat" :class="ouvert.references_autorisees ? 'succes' : 'neutre'">
              {{ ouvert.references_autorisees ? "Citables aux prospects" : "Non citées par TRIX (accord des clients à confirmer)" }}
            </span>
          </section>
        </div>

        <!-- Fiche : modification -->
        <form v-else id="form-fiche" class="grille-formulaire" @submit.prevent="enregistrerFiche">
          <label class="champ">Code (factures)<input v-model="fiche.code" class="entree" maxlength="5" placeholder="ORD" /></label>
          <label class="champ">Statut
            <select v-model="fiche.statut" class="entree"><option value="disponible">Disponible</option><option value="en_lancement">En lancement</option></select>
          </label>
          <label class="champ pleine">En une phrase<textarea v-model="fiche.resume" class="entree zone" maxlength="600" rows="2"></textarea></label>
          <label class="champ pleine">Pour quels clients<textarea v-model="fiche.clients" class="entree zone" maxlength="3000" rows="3"></textarea></label>
          <label class="champ pleine">Problème résolu<textarea v-model="fiche.probleme" class="entree zone" maxlength="3000" rows="3"></textarea></label>
          <label class="champ pleine">Avantages (un par ligne)<textarea v-model="fiche.avantages" class="entree zone" rows="5"></textarea></label>
          <label class="champ pleine">Ce qui le distingue<textarea v-model="fiche.distinction" class="entree zone" maxlength="3000" rows="3"></textarea></label>
          <label class="champ">Hors ligne
            <select v-model="fiche.hors_ligne" class="entree"><option v-for="(t, k) in HORS_LIGNE" :key="k" :value="k">{{ t }}</option></select>
          </label>
          <div class="champ pleine">
            Objections et réponses
            <div v-for="(o, i) in fiche.objections" :key="i" class="ligne-objection">
              <input v-model="o.objection" class="entree" maxlength="300" placeholder="Objection" />
              <textarea v-model="o.reponse" class="entree zone" maxlength="1500" rows="2" placeholder="Réponse"></textarea>
              <button type="button" class="btn btn-fantome btn-icone" aria-label="Retirer" @click="fiche.objections.splice(i, 1)"><HugeiconsIcon :icon="Delete02Icon" :size="16" /></button>
            </div>
            <button type="button" class="btn btn-fantome" @click="fiche.objections.push({ objection: '', reponse: '' })"><HugeiconsIcon :icon="Add01Icon" :size="16" /> Ajouter une objection</button>
          </div>
          <label class="champ pleine">Mise en place<textarea v-model="fiche.mise_en_place" class="entree zone" maxlength="3000" rows="3"></textarea></label>
          <label class="champ pleine">Bientôt disponible (un par ligne)<textarea v-model="fiche.a_venir" class="entree zone" rows="2"></textarea></label>
          <label class="champ pleine">Références clients<textarea v-model="fiche.references_clients" class="entree zone" maxlength="2000" rows="2"></textarea></label>
          <label class="case pleine"><input v-model="fiche.references_autorisees" type="checkbox" /> Les clients ont accepté d'être cités aux prospects</label>
        </form>
      </template>

      <template v-if="ouvert && peutGerer && onglet === 'fiche'" #actions>
        <template v-if="edition">
          <button type="button" class="btn btn-secondaire" @click="edition = false">Annuler</button>
          <button type="submit" form="form-fiche" class="btn btn-primaire">Enregistrer</button>
        </template>
        <template v-else>
          <button type="button" class="btn btn-fantome" @click="archiverProduit(ouvert)"><HugeiconsIcon :icon="Archive02Icon" :size="16" /> Archiver le produit</button>
          <button type="button" class="btn btn-primaire" @click="editerFiche"><HugeiconsIcon :icon="PencilEdit02Icon" :size="16" /> Modifier la fiche</button>
        </template>
      </template>
    </Modale>

    <!-- Formule : ajout ou modification -->
    <Modale :ouverte="formuleOuverte" :titre="formuleId ? 'Modifier la formule' : 'Nouvelle formule'" @fermer="formuleOuverte = false">
      <form id="form-formule" class="grille-formulaire" @submit.prevent="enregistrerFormule">
        <label class="champ pleine">Nom *<input v-model="formule.name" class="entree" required maxlength="80" /></label>
        <label class="champ">Prix (GNF) *<input v-model.number="formule.prix_gnf" class="entree" type="number" min="0" step="1000" required /></label>
        <label class="champ">Paiement
          <select v-model="formule.periodicite" class="entree"><option v-for="(t, k) in PERIODES" :key="k" :value="k">{{ t }}</option></select>
        </label>
        <label class="champ">Pour
          <select v-model="formule.public_cible" class="entree"><option v-for="(t, k) in PUBLICS" :key="k" :value="k">{{ t }}</option></select>
        </label>
        <label class="case"><input v-model="formule.recommandee" type="checkbox" /> Formule recommandée</label>
        <label class="champ pleine">Contenu (un élément par ligne)<textarea v-model="formule.contenu" class="entree zone" rows="4"></textarea></label>
        <label class="champ">Échéancier
          <select v-model="formule.acompte_type" class="entree">
            <option value="aucun">Paiement en une fois</option>
            <option value="pourcentage">Acompte en %, puis mensualités</option>
            <option value="montant">Premier paiement fixe, puis mensualités</option>
          </select>
        </label>
        <template v-if="formule.acompte_type !== 'aucun'">
          <label class="champ">{{ formule.acompte_type === "pourcentage" ? "Acompte (%)" : "Premier paiement (GNF)" }}
            <input v-model.number="formule.acompte_valeur" class="entree" type="number" min="1" :max="formule.acompte_type === 'pourcentage' ? 100 : formule.prix_gnf" />
          </label>
          <label class="champ pleine">À quel moment<input v-model="formule.acompte_moment" class="entree" maxlength="200" placeholder="après l'installation et la formation" /></label>
          <label class="champ">Solde réparti sur (mois)<input v-model.number="formule.solde_mois" class="entree" type="number" min="0" max="24" /></label>
        </template>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="formuleOuverte = false">Annuler</button>
        <button type="submit" form="form-formule" class="btn btn-primaire" :disabled="!formule.name.trim()">Enregistrer</button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.cadre {
  max-width: 1100px;
}
.ajout {
  display: flex;
  gap: 10px;
  max-width: 520px;
  margin-bottom: 18px;
}
.grille {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(260px, 1fr));
  gap: 16px;
}
.produit {
  display: flex;
  flex-direction: column;
  gap: 8px;
  padding: 20px;
  text-align: left;
  font: inherit;
  color: inherit;
  cursor: pointer;
}
.entete {
  display: flex;
  align-items: center;
  justify-content: space-between;
}
.icone {
  display: grid;
  place-items: center;
  width: 48px;
  height: 48px;
  border-radius: 14px;
  background: var(--degrade);
  color: #fff;
  font-weight: 700;
  font-size: 13px;
  letter-spacing: 0.04em;
}
h3 {
  margin: 4px 0 0;
  font-size: 16px;
}
.resume {
  flex: 1;
  margin: 0;
  font-size: 13px;
  line-height: 1.5;
  color: var(--texte-doux);
  display: -webkit-box;
  -webkit-line-clamp: 3;
  line-clamp: 3;
  -webkit-box-orient: vertical;
  overflow: hidden;
}
.pied {
  display: flex;
  align-items: center;
  justify-content: space-between;
  padding-top: 10px;
  border-top: 1px solid var(--bordure);
  font-size: 13px;
}
.pied strong {
  color: var(--primaire);
}
.hors-ligne,
.hors-ligne-ligne {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 12px;
  color: var(--texte-discret);
}
.onglets {
  display: flex;
  gap: 6px;
  margin-bottom: 16px;
  padding: 4px;
  border-radius: 12px;
  background: var(--surface);
}
.onglets button {
  flex: 1;
  padding: 8px 12px;
  border: 0;
  border-radius: 9px;
  background: transparent;
  font: inherit;
  font-size: 13px;
  font-weight: 600;
  color: var(--texte-doux);
  cursor: pointer;
  transition: background 0.2s, color 0.2s;
}
.onglets button.actif {
  background: var(--blanc);
  color: var(--primaire);
  box-shadow: 0 1px 4px rgb(15 23 42 / 0.08);
}
.formules {
  display: grid;
  gap: 12px;
}
.formule {
  padding: 16px;
  border: 1px solid var(--bordure);
  border-radius: 14px;
  transition: border-color 0.2s, box-shadow 0.2s;
}
.formule.recommandee {
  border-color: var(--primaire);
  box-shadow: 0 6px 20px rgb(29 78 216 / 0.08);
}
.formule header {
  display: flex;
  justify-content: space-between;
  gap: 12px;
}
h4 {
  display: flex;
  align-items: center;
  gap: 6px;
  margin: 0 0 4px;
  font-size: 14px;
}
.etoile {
  color: #f2a600;
}
.prix {
  text-align: right;
}
.prix strong {
  display: block;
  font-size: 18px;
  color: var(--primaire);
}
.prix span,
.discret {
  font-size: 12px;
  color: var(--texte-discret);
}
.contenu {
  margin: 10px 0 0;
  padding-left: 18px;
  font-size: 13px;
  color: var(--texte-doux);
}
.echeancier {
  margin: 12px 0 0;
  padding: 10px 12px;
  list-style: none;
  border-radius: 10px;
  background: var(--surface);
  font-size: 13px;
}
.echeancier li {
  display: flex;
  justify-content: space-between;
  gap: 10px;
  padding: 3px 0;
}
.formule footer {
  display: flex;
  justify-content: flex-end;
  gap: 6px;
  margin-top: 10px;
}
.fiche section {
  margin-bottom: 14px;
}
.fiche p,
.fiche ul {
  margin: 0;
  font-size: 13.5px;
  line-height: 1.55;
  color: var(--texte-doux);
}
.fiche ul {
  padding-left: 18px;
}
.objection {
  margin-bottom: 6px;
  padding: 8px 12px;
  border-radius: 10px;
  background: var(--surface);
}
.objection summary {
  cursor: pointer;
  font-size: 13.5px;
  font-weight: 600;
}
.objection p {
  margin-top: 6px;
}
.zone {
  min-height: auto;
  padding: 10px 12px;
  resize: vertical;
}
.ligne-objection {
  display: grid;
  grid-template-columns: 1fr 1.6fr auto;
  gap: 8px;
  align-items: start;
}
.case {
  display: flex;
  align-items: center;
  gap: 8px;
  font-size: 13px;
}
</style>
