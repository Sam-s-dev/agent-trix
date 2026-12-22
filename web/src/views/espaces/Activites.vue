<script setup lang="ts">
// Ventes et CRM › Activités et historique : le journal de tout ce qui s'est passé avec les clients
// (appels, e-mails, WhatsApp, réunions, notes, tâches), par l'équipe ou par TRIX. Calculé par la
// base avec les droits du rôle (un commercial : ses contacts et ses opportunités). Une activité
// s'ajoute mais ne se modifie ni ne se supprime : c'est un historique fidèle.
import {
  Add01Icon,
  AiBrain01Icon,
  Briefcase01Icon,
  Building03Icon,
  Call02Icon,
  Clock01Icon,
  Mail01Icon,
  Note01Icon,
  RefreshIcon,
  Search01Icon,
  SparklesIcon,
  Task01Icon,
  UserGroupIcon,
  UserIcon,
  WhatsappIcon,
} from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, ref, watch } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api } from "@/lib/api";
import { demanderATrix } from "@/lib/assistant";
import { essayer, json } from "@/lib/requete";

const props = defineProps<{ peutEcrire: boolean }>();

type TypeActivite = "appel" | "email" | "whatsapp" | "reunion" | "note" | "tache";
interface Element {
  id: string;
  type: TypeActivite;
  sujet: string;
  detail: string;
  quand: string;
  acteur: "membre" | "trix";
  auteur_id: string;
  auteur: string | null;
  entreprise: string | null;
  contact: string | null;
  opportunite: string | null;
}
interface Historique {
  total: number;
  elements: Element[];
  stats: {
    par_type: Partial<Record<TypeActivite, number>>;
    par_trix: number;
    par_jour: { jour: string; nombre: number }[];
    par_auteur: { auteur_id: string; auteur: string | null; nombre: number }[];
    a_venir: number;
  };
}

const TYPES: Record<TypeActivite, { libelle: string; icone: object; couleur: string }> = {
  appel: { libelle: "Appel", icone: Call02Icon, couleur: "#1d4ed8" },
  email: { libelle: "E-mail", icone: Mail01Icon, couleur: "#7c3aed" },
  whatsapp: { libelle: "WhatsApp", icone: WhatsappIcon, couleur: "#16a34a" },
  reunion: { libelle: "Réunion", icone: UserGroupIcon, couleur: "#c2410c" },
  note: { libelle: "Note", icone: Note01Icon, couleur: "#475569" },
  tache: { libelle: "Tâche", icone: Task01Icon, couleur: "#0891b2" },
};
const LISTE_TYPES = Object.keys(TYPES) as TypeActivite[];
const PERIODES: { jours: number | null; libelle: string }[] = [
  { jours: 7, libelle: "7 derniers jours" },
  { jours: 30, libelle: "30 derniers jours" },
  { jours: 90, libelle: "3 derniers mois" },
  { jours: 365, libelle: "12 derniers mois" },
  { jours: null, libelle: "Tout l'historique" },
];
const PAGE = 50;

const filtres = ref({ jours: 30 as number | null, type: "" as TypeActivite | "", acteur: "", auteur: "", q: "" });
const donnees = ref<Historique | null>(null);
const elements = ref<Element[]>([]);
const chargement = ref(true);
const suite = ref(false);

function parametres(decalage: number) {
  const p = new URLSearchParams({ limite: String(PAGE), decalage: String(decalage) });
  const f = filtres.value;
  if (f.jours !== null) p.set("jours", String(f.jours));
  else p.set("jours", "3650");
  if (f.type) p.set("type", f.type);
  if (f.acteur) p.set("acteur", f.acteur);
  if (f.auteur) p.set("auteur", f.auteur);
  if (f.q.trim()) p.set("q", f.q.trim());
  return p;
}
async function charger() {
  chargement.value = true;
  const r = await essayer(() => api<Historique>(`/crm/historique?${parametres(0)}`));
  if (r) {
    donnees.value = r;
    elements.value = r.elements;
  }
  chargement.value = false;
}
async function voirPlus() {
  suite.value = true;
  const r = await essayer(() => api<Historique>(`/crm/historique?${parametres(elements.value.length)}`));
  if (r) elements.value = [...elements.value, ...r.elements];
  suite.value = false;
}
onMounted(charger);
let minuterie: number | undefined;
watch(
  () => [filtres.value.jours, filtres.value.type, filtres.value.acteur, filtres.value.auteur],
  () => charger(),
);
watch(
  () => filtres.value.q,
  () => {
    window.clearTimeout(minuterie);
    minuterie = window.setTimeout(charger, 350);
  },
);

// --- Affichage ------------------------------------------------------------------------------
const jourCle = (iso: string) => {
  const d = new Date(iso);
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
};
const formatJour = new Intl.DateTimeFormat("fr-FR", { weekday: "long", day: "numeric", month: "long", year: "numeric" });
const formatHeure = new Intl.DateTimeFormat("fr-FR", { hour: "2-digit", minute: "2-digit" });
function libelleJour(cle: string) {
  const auj = jourCle(new Date().toISOString());
  const hier = new Date();
  hier.setDate(hier.getDate() - 1);
  const demain = new Date();
  demain.setDate(demain.getDate() + 1);
  if (cle === auj) return "Aujourd'hui";
  if (cle === jourCle(hier.toISOString())) return "Hier";
  if (cle === jourCle(demain.toISOString())) return "Demain";
  const texte = formatJour.format(new Date(`${cle}T12:00:00`));
  return texte.charAt(0).toUpperCase() + texte.slice(1);
}
const groupes = computed(() => {
  const g: { cle: string; elements: Element[] }[] = [];
  for (const e of elements.value) {
    const cle = jourCle(e.quand);
    const dernier = g[g.length - 1];
    if (dernier?.cle === cle) dernier.elements.push(e);
    else g.push({ cle, elements: [e] });
  }
  return g;
});
const aVenir = (e: Element) => new Date(e.quand).getTime() > Date.now();
const ouverts = ref(new Set<string>());
function basculer(id: string) {
  const s = new Set(ouverts.value);
  if (s.has(id)) s.delete(id);
  else s.add(id);
  ouverts.value = s;
}

// Barres par jour (au plus les 30 derniers jours de la période).
const barres = computed(() => {
  const d = donnees.value;
  if (!d) return [];
  const n = Math.min(filtres.value.jours ?? 30, 30);
  const parJour = new Map(d.stats.par_jour.map((x) => [x.jour, x.nombre]));
  const liste = [];
  for (let i = n - 1; i >= 0; i--) {
    const j = new Date();
    j.setDate(j.getDate() - i);
    const cle = jourCle(j.toISOString());
    liste.push({ cle, nombre: parJour.get(cle) ?? 0 });
  }
  return liste;
});
const maxBarre = computed(() => Math.max(1, ...barres.value.map((b) => b.nombre)));
const joursSansActivite = computed(() => barres.value.filter((b) => b.nombre === 0).length);

// --- Nouvelle activité -------------------------------------------------------------------------
interface Cible {
  id: string;
  nom: string;
}
const modale = ref(false);
const cibles = ref<{ opportunites: Cible[]; contacts: Cible[]; entreprises: Cible[] } | null>(null);
const maintenantLocal = () => {
  const d = new Date();
  d.setMinutes(d.getMinutes() - d.getTimezoneOffset());
  return d.toISOString().slice(0, 16);
};
const form = ref({ type: "appel" as TypeActivite, subject: "", body: "", quand: "", deal_id: "", contact_id: "", company_id: "" });
const erreurForm = ref("");
const enCours = ref(false);

async function ouvrir() {
  form.value = { type: "appel", subject: "", body: "", quand: maintenantLocal(), deal_id: "", contact_id: "", company_id: "" };
  erreurForm.value = "";
  modale.value = true;
  if (!cibles.value) {
    const [o, c, e] = await Promise.all([
      essayer(() => api<{ id: string; title: string }[]>("/crm/opportunites?limite=200")),
      essayer(() => api<{ id: string; full_name: string }[]>("/crm/contacts?limite=200")),
      essayer(() => api<{ id: string; name: string }[]>("/crm/entreprises?limite=200")),
    ]);
    cibles.value = {
      opportunites: (o ?? []).map((x) => ({ id: x.id, nom: x.title })),
      contacts: (c ?? []).map((x) => ({ id: x.id, nom: x.full_name })),
      entreprises: (e ?? []).map((x) => ({ id: x.id, nom: x.name })),
    };
  }
}
async function enregistrer() {
  const f = form.value;
  erreurForm.value = "";
  if (!f.subject.trim()) return void (erreurForm.value = "Indiquez l'objet de l'activité.");
  if (!f.deal_id && !f.contact_id && !f.company_id)
    return void (erreurForm.value = "Rattachez l'activité à une opportunité, un contact ou une entreprise.");
  enCours.value = true;
  const corps = {
    type: f.type,
    subject: f.subject.trim(),
    body: f.body.trim(),
    occurred_at: f.quand ? new Date(f.quand).toISOString() : undefined,
    deal_id: f.deal_id || undefined,
    contact_id: f.contact_id || undefined,
    company_id: f.company_id || undefined,
  };
  const r = await essayer(() => api("/crm/activites", json(corps)), "Activité ajoutée à l'historique.");
  enCours.value = false;
  if (r) {
    modale.value = false;
    await charger();
  }
}

function resumeTrix() {
  const d = donnees.value;
  if (!d) return;
  const periode = PERIODES.find((p) => p.jours === filtres.value.jours)?.libelle.toLowerCase() ?? "";
  const lignes = elements.value.slice(0, 40).map((e) => {
    const qui = e.acteur === "trix" ? "TRIX" : e.auteur ?? "";
    const sur = [e.opportunite, e.entreprise, e.contact].filter(Boolean).join(" / ");
    return `- ${jourCle(e.quand)} · ${TYPES[e.type].libelle} · ${e.sujet}${sur ? ` (${sur})` : ""} · ${qui}`;
  });
  demanderATrix(
    `Voici l'historique de nos activités commerciales (${periode}, ${d.total} au total) :\n${lignes.join("\n")}\n\n` +
      "Fais-en un résumé : ce qui avance, les clients oubliés à relancer, et les 3 prochaines actions concrètes. N'invente rien.",
  );
}
</script>

<template>
  <div class="activites">
    <section v-if="donnees" class="resume">
      <div class="carte chiffres">
        <div class="total">
          <span>Activités</span>
          <strong>{{ donnees.total }}</strong>
          <small>
            {{ PERIODES.find((p) => p.jours === filtres.jours)?.libelle.toLowerCase() }}
            <template v-if="donnees.stats.par_trix"> · dont {{ donnees.stats.par_trix }} par TRIX</template>
            <template v-if="donnees.stats.a_venir"> · {{ donnees.stats.a_venir }} à venir</template>
          </small>
        </div>
        <ul class="types">
          <li v-for="t in LISTE_TYPES" :key="t" :style="{ '--c': TYPES[t].couleur }">
            <HugeiconsIcon :icon="TYPES[t].icone" :size="16" />
            <span>{{ TYPES[t].libelle }}</span>
            <strong>{{ donnees.stats.par_type[t] ?? 0 }}</strong>
          </li>
        </ul>
      </div>
      <div class="carte rythme">
        <div class="titre-rythme">
          <span>Rythme quotidien</span>
          <small v-if="barres.length">{{ joursSansActivite }} jour(s) sans activité sur {{ barres.length }}</small>
        </div>
        <div class="barres" role="img" :aria-label="`Activités par jour sur ${barres.length} jours`">
          <div v-for="b in barres" :key="b.cle" class="barre" :title="`${libelleJour(b.cle)} : ${b.nombre}`">
            <div :style="{ height: `${(b.nombre / maxBarre) * 100}%` }" :class="{ vide: !b.nombre }"></div>
          </div>
        </div>
        <ul v-if="donnees.stats.par_auteur.length > 1" class="auteurs">
          <li v-for="a in donnees.stats.par_auteur.slice(0, 5)" :key="a.auteur_id">
            <span>{{ a.auteur ?? "—" }}</span><strong>{{ a.nombre }}</strong>
          </li>
        </ul>
      </div>
    </section>

    <div class="barre-outils filtres">
      <label class="recherche">
        <HugeiconsIcon :icon="Search01Icon" :size="18" />
        <span class="sr-only">Rechercher</span>
        <input v-model="filtres.q" class="entree" type="search" placeholder="Rechercher un client, un objet…" maxlength="80" />
      </label>
      <select v-model="filtres.jours" class="entree" aria-label="Période">
        <option v-for="p in PERIODES" :key="String(p.jours)" :value="p.jours">{{ p.libelle }}</option>
      </select>
      <select v-model="filtres.type" class="entree" aria-label="Type">
        <option value="">Tous les types</option>
        <option v-for="t in LISTE_TYPES" :key="t" :value="t">{{ TYPES[t].libelle }}</option>
      </select>
      <select v-model="filtres.acteur" class="entree" aria-label="Fait par">
        <option value="">L'équipe et TRIX</option>
        <option value="membre">L'équipe</option>
        <option value="trix">TRIX</option>
      </select>
      <select v-if="(donnees?.stats.par_auteur.length ?? 0) > 1 || filtres.auteur" v-model="filtres.auteur" class="entree" aria-label="Membre">
        <option value="">Tous les membres</option>
        <option v-for="a in donnees?.stats.par_auteur ?? []" :key="a.auteur_id" :value="a.auteur_id">{{ a.auteur }}</option>
      </select>
    </div>
    <div class="barre-outils">
      <button v-if="elements.length" type="button" class="btn btn-secondaire" @click="resumeTrix">
        <HugeiconsIcon :icon="SparklesIcon" :size="18" /> Résumé avec TRIX
      </button>
      <button v-if="props.peutEcrire" type="button" class="btn btn-primaire" @click="ouvrir">
        <HugeiconsIcon :icon="Add01Icon" :size="18" /> Ajouter une activité
      </button>
      <button type="button" class="btn btn-fantome" :disabled="chargement" aria-label="Actualiser" @click="charger">
        <HugeiconsIcon :icon="RefreshIcon" :size="18" />
      </button>
    </div>

    <div v-if="chargement && !donnees" class="squelettes">
      <div v-for="i in 4" :key="i" class="squelette" style="height: 72px; border-radius: 14px"></div>
    </div>
    <section v-else-if="!elements.length" class="carte">
      <EtatVide
        :icone="Clock01Icon"
        titre="Aucune activité"
        :texte="filtres.q || filtres.type || filtres.acteur ? 'Rien ne correspond à ces filtres.' : 'Les appels, e-mails, réunions et notes avec vos clients apparaîtront ici.'"
      />
    </section>

    <div v-else class="journal" :class="{ attenue: chargement }">
      <section v-for="g in groupes" :key="g.cle" class="jour">
        <h2>{{ libelleJour(g.cle) }}</h2>
        <ol>
          <li v-for="e in g.elements" :key="e.id" class="element" :style="{ '--c': TYPES[e.type].couleur }">
            <span class="pastille"><HugeiconsIcon :icon="TYPES[e.type].icone" :size="18" /></span>
            <div class="contenu carte">
              <div class="ligne-haut">
                <span class="heure">{{ formatHeure.format(new Date(e.quand)) }}</span>
                <span class="type">{{ TYPES[e.type].libelle }}</span>
                <span v-if="aVenir(e)" class="avenir">À venir</span>
                <span v-if="e.acteur === 'trix'" class="trix"><HugeiconsIcon :icon="AiBrain01Icon" :size="13" /> TRIX</span>
                <span v-else-if="e.auteur" class="auteur">{{ e.auteur }}</span>
              </div>
              <p class="sujet">{{ e.sujet }}</p>
              <p v-if="e.detail" class="detail" :class="{ ouvert: ouverts.has(e.id) }" @click="basculer(e.id)">{{ e.detail }}</p>
              <div v-if="e.opportunite || e.entreprise || e.contact" class="liens">
                <span v-if="e.opportunite"><HugeiconsIcon :icon="Briefcase01Icon" :size="13" /> {{ e.opportunite }}</span>
                <span v-if="e.entreprise"><HugeiconsIcon :icon="Building03Icon" :size="13" /> {{ e.entreprise }}</span>
                <span v-if="e.contact"><HugeiconsIcon :icon="UserIcon" :size="13" /> {{ e.contact }}</span>
              </div>
            </div>
          </li>
        </ol>
      </section>
      <button v-if="donnees && elements.length < donnees.total" type="button" class="btn btn-secondaire plus" :disabled="suite" @click="voirPlus">
        Voir plus ({{ donnees.total - elements.length }} restante(s))
      </button>
    </div>

    <Modale :ouverte="modale" titre="Ajouter une activité" large @fermer="modale = false">
      <form id="form-activite" class="grille-formulaire" novalidate @submit.prevent="enregistrer">
        <div class="champ pleine">Type *
          <div class="choix-type" role="radiogroup" aria-label="Type d'activité">
            <button
              v-for="t in LISTE_TYPES"
              :key="t"
              type="button"
              role="radio"
              :aria-checked="form.type === t"
              :class="{ actif: form.type === t }"
              :style="{ '--c': TYPES[t].couleur }"
              @click="form.type = t"
            >
              <HugeiconsIcon :icon="TYPES[t].icone" :size="16" /> {{ TYPES[t].libelle }}
            </button>
          </div>
        </div>
        <label class="champ pleine">Objet *
          <input v-model="form.subject" class="entree" maxlength="200" placeholder="Ex. Appel de suivi après la démo" />
        </label>
        <label class="champ pleine">Détail (facultatif)
          <textarea v-model="form.body" class="entree" rows="3" maxlength="10000" placeholder="Ce qui a été dit, décidé, la prochaine étape…"></textarea>
        </label>
        <label class="champ">Date et heure
          <input v-model="form.quand" class="entree" type="datetime-local" />
        </label>
        <label class="champ">Opportunité
          <select v-model="form.deal_id" class="entree">
            <option value="">—</option>
            <option v-for="c in cibles?.opportunites ?? []" :key="c.id" :value="c.id">{{ c.nom }}</option>
          </select>
        </label>
        <label class="champ">Contact
          <select v-model="form.contact_id" class="entree">
            <option value="">—</option>
            <option v-for="c in cibles?.contacts ?? []" :key="c.id" :value="c.id">{{ c.nom }}</option>
          </select>
        </label>
        <label class="champ">Entreprise
          <select v-model="form.company_id" class="entree">
            <option value="">—</option>
            <option v-for="c in cibles?.entreprises ?? []" :key="c.id" :value="c.id">{{ c.nom }}</option>
          </select>
        </label>
        <p class="aide pleine">Une activité enregistrée ne se modifie plus : l'historique reste fidèle. Une date future en fait une activité « à venir ».</p>
        <p v-if="erreurForm" class="erreur-form pleine" role="alert">{{ erreurForm }}</p>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="modale = false">Annuler</button>
        <button type="submit" form="form-activite" class="btn btn-primaire" :disabled="enCours">Ajouter</button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.activites {
  max-width: 1080px;
}
.resume {
  display: grid;
  grid-template-columns: 3fr 2fr;
  gap: 14px;
  margin-bottom: 16px;
}
.chiffres,
.rythme {
  min-width: 0;
  padding: 16px 18px;
}
.total {
  display: grid;
  gap: 2px;
  margin-bottom: 12px;
}
.total span,
.total small {
  color: var(--texte-discret);
  font-size: 13px;
}
.total strong {
  font-size: 28px;
}
.types {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 8px;
  margin: 0;
  padding: 0;
  list-style: none;
}
.types li {
  display: flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
  padding: 8px 10px;
  border-radius: 10px;
  background: color-mix(in srgb, var(--c) 8%, white);
  color: var(--c);
  font-size: 13px;
}
.types li span {
  flex: 1;
  min-width: 0;
  overflow: hidden;
  color: var(--texte-doux);
  text-overflow: ellipsis;
  white-space: nowrap;
}
.titre-rythme {
  display: flex;
  flex-wrap: wrap;
  justify-content: space-between;
  gap: 4px 10px;
  font-size: 13px;
}
.titre-rythme span {
  font-weight: 600;
}
.titre-rythme small {
  color: var(--texte-discret);
}
.barres {
  display: flex;
  align-items: flex-end;
  gap: 2px;
  height: 64px;
  margin: 12px 0;
}
.barre {
  display: flex;
  flex: 1;
  align-items: flex-end;
  height: 100%;
}
.barre div {
  width: 100%;
  min-height: 3px;
  border-radius: 3px 3px 0 0;
  background: #3b82f6;
}
.barre div.vide {
  background: #e2e8f0;
}
.auteurs {
  margin: 0;
  padding: 0;
  list-style: none;
  font-size: 13px;
}
.auteurs li {
  display: flex;
  justify-content: space-between;
  gap: 8px;
  padding: 4px 0;
  border-top: 1px solid #eef2f7;
}
.filtres {
  flex-wrap: wrap;
  margin-bottom: 10px;
}
.recherche {
  flex: 1 1 240px;
}
.filtres select {
  width: auto;
  min-width: 0;
}
.squelettes {
  display: grid;
  gap: 10px;
}
.journal {
  transition: opacity 0.2s;
}
.jour h2 {
  margin: 18px 0 10px;
  color: var(--texte-doux);
  font-size: 14px;
  font-weight: 700;
}
.jour ol {
  position: relative;
  margin: 0;
  padding: 0;
  list-style: none;
}
.jour ol::before {
  position: absolute;
  top: 6px;
  bottom: 6px;
  left: 17px;
  width: 2px;
  background: #e2e8f0;
  content: "";
}
.element {
  position: relative;
  display: flex;
  gap: 12px;
  margin-bottom: 10px;
}
.pastille {
  z-index: 1;
  display: grid;
  flex: none;
  place-items: center;
  width: 36px;
  height: 36px;
  border: 2px solid #fff;
  border-radius: 50%;
  background: color-mix(in srgb, var(--c) 12%, white);
  color: var(--c);
}
.contenu {
  flex: 1;
  min-width: 0;
  padding: 10px 14px;
}
.ligne-haut {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  gap: 4px 10px;
  font-size: 12px;
}
.heure {
  color: var(--texte-discret);
  font-variant-numeric: tabular-nums;
}
.type {
  color: var(--c);
  font-weight: 700;
}
.avenir {
  padding: 1px 8px;
  border-radius: 999px;
  background: #fff7ed;
  color: #c2410c;
  font-weight: 600;
}
.trix {
  display: inline-flex;
  align-items: center;
  gap: 3px;
  padding: 1px 8px;
  border-radius: 999px;
  background: var(--bleu-50);
  color: #1d4ed8;
  font-weight: 700;
}
.auteur {
  color: var(--texte-doux);
}
.sujet {
  margin: 4px 0 0;
  font-weight: 600;
  overflow-wrap: anywhere;
}
.detail {
  display: -webkit-box;
  margin: 4px 0 0;
  overflow: hidden;
  color: var(--texte-doux);
  font-size: 14px;
  white-space: pre-line;
  overflow-wrap: anywhere;
  cursor: pointer;
  -webkit-box-orient: vertical;
  -webkit-line-clamp: 3;
}
.detail.ouvert {
  display: block;
}
.liens {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  margin-top: 8px;
}
.liens span {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  max-width: 100%;
  padding: 2px 8px;
  overflow: hidden;
  border-radius: 8px;
  background: #f1f5f9;
  color: var(--texte-doux);
  font-size: 12px;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.plus {
  display: block;
  margin: 10px auto 0;
}
.attenue {
  opacity: 0.55;
}
.choix-type {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
  margin-top: 6px;
}
.choix-type button {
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
.choix-type button.actif {
  border-color: var(--c);
  background: color-mix(in srgb, var(--c) 10%, white);
  color: var(--c);
  font-weight: 700;
}
.sr-only {
  position: absolute;
  width: 1px;
  height: 1px;
  overflow: hidden;
  clip: rect(0 0 0 0);
}
@media (max-width: 860px) {
  .resume {
    grid-template-columns: 1fr;
  }
}
@media (max-width: 640px) {
  .types {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
  .filtres select {
    flex: 1 1 calc(50% - 6px);
  }
  .recherche {
    flex-basis: 100%;
  }
}
</style>
