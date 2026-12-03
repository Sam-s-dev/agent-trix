<script setup lang="ts">
import { MailSend01Icon, UserAdd01Icon, UserGroupIcon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/vue";
import { computed, onMounted, reactive, ref } from "vue";

import EtatVide from "@/components/EtatVide.vue";
import Modale from "@/components/Modale.vue";
import { api } from "@/lib/api";
import { initiales, laDate } from "@/lib/format";
import { essayer, json } from "@/lib/requete";
import { session } from "@/lib/session";

interface Membre {
  id: string;
  email: string;
  full_name: string;
  role_id: string;
  status: "invite" | "actif" | "suspendu" | "retire";
  created_at: string;
}
interface Invitation {
  id: string;
  email: string;
  role_id: string;
  expires_at: string;
  statut: "en_attente" | "acceptee" | "revoquee" | "expiree";
}
interface Role {
  id: string;
  name: string;
  description: string;
}
const STATUTS = {
  invite: { libelle: "Invité", classe: "alerte" },
  actif: { libelle: "Actif", classe: "succes" },
  suspendu: { libelle: "Suspendu", classe: "danger" },
  retire: { libelle: "Retiré", classe: "neutre" },
};

const membres = ref<Membre[]>([]);
const invitations = ref<Invitation[]>([]);
const roles = ref<Role[]>([]);
const chargement = ref(true);
const interdit = ref(false);
const modale = ref(false);
const enCours = ref(false);
const form = reactive({ email: "", role_id: "commercial" });

const nomRole = computed(() => new Map(roles.value.map((r) => [r.id, r.name] as const)));
const visibles = computed(() => membres.value.filter((m) => m.status !== "retire"));
const enAttente = computed(() => invitations.value.filter((i) => i.statut === "en_attente"));

async function charger() {
  const [m, i, r] = await Promise.all([
    essayer(() => api<Membre[]>("/admin/membres")),
    essayer(() => api<Invitation[]>("/admin/invitations")),
    essayer(() => api<Role[]>("/moi/roles")),
  ]);
  interdit.value = m === null;
  membres.value = m ?? [];
  invitations.value = i ?? [];
  roles.value = r ?? [];
  chargement.value = false;
}
onMounted(charger);

async function inviter() {
  enCours.value = true;
  const ok = await essayer(() => api("/admin/invitations", json(form)), `Invitation envoyée à ${form.email} (valable 24 h).`);
  enCours.value = false;
  if (ok) {
    modale.value = false;
    form.email = "";
    await charger();
  }
}

async function changerStatut(m: Membre, status: "actif" | "suspendu") {
  if (await essayer(() => api(`/admin/membres/${m.id}`, json({ status }, "PATCH")), status === "suspendu" ? "Membre suspendu : ses sessions sont coupées." : "Membre réactivé.")) {
    m.status = status;
  }
}
</script>

<template>
  <div>
    <div class="barre-outils">
      <p class="intro">{{ visibles.length }} membre(s) · {{ enAttente.length }} invitation(s) en attente</p>
      <span class="espace-flex"></span>
      <button v-if="!interdit" type="button" class="btn btn-primaire" @click="modale = true">
        <HugeiconsIcon :icon="UserAdd01Icon" :size="18" /> Inviter
      </button>
    </div>

    <div v-if="chargement" class="squelette" style="height: 240px; border-radius: 16px"></div>
    <section v-else-if="interdit" class="carte">
      <EtatVide :icone="UserGroupIcon" titre="Accès réservé" texte="La gestion des membres demande le rôle administrateur, avec la double vérification." />
    </section>
    <template v-else>
      <section class="carte apparait">
        <table class="tableau-donnees">
          <thead><tr><th>Membre</th><th>Rôle</th><th>Statut</th><th>Depuis</th><th></th></tr></thead>
          <TransitionGroup tag="tbody" name="liste">
            <tr v-for="m in visibles" :key="m.id">
              <td>
                <div class="identite">
                  <span class="avatar-initiales">{{ initiales(m.full_name || m.email) }}</span>
                  <div>
                    <div class="cellule-principale">{{ m.full_name || "—" }}</div>
                    <div class="cellule-secondaire">{{ m.email }}</div>
                  </div>
                </div>
              </td>
              <td>{{ nomRole.get(m.role_id) ?? m.role_id }}</td>
              <td><span class="pastille-etat" :class="STATUTS[m.status].classe">{{ STATUTS[m.status].libelle }}</span></td>
              <td class="cellule-secondaire">{{ laDate(m.created_at) }}</td>
              <td class="actions">
                <template v-if="m.id !== session.profil?.id">
                  <button v-if="m.status === 'actif'" type="button" class="btn btn-danger btn-petit" @click="changerStatut(m, 'suspendu')">Suspendre</button>
                  <button v-else-if="m.status === 'suspendu'" type="button" class="btn btn-secondaire btn-petit" @click="changerStatut(m, 'actif')">Réactiver</button>
                </template>
              </td>
            </tr>
          </TransitionGroup>
        </table>
      </section>

      <section v-if="enAttente.length" class="carte invitations apparait" style="--i: 2">
        <h3>Invitations en attente</h3>
        <ul>
          <li v-for="i in enAttente" :key="i.id">
            <HugeiconsIcon :icon="MailSend01Icon" :size="18" />
            <span class="email">{{ i.email }}</span>
            <span class="cellule-secondaire">{{ nomRole.get(i.role_id) ?? i.role_id }} · expire le {{ laDate(i.expires_at) }}</span>
          </li>
        </ul>
      </section>
    </template>

    <Modale :ouverte="modale" titre="Inviter un membre" @fermer="modale = false">
      <form id="form-invitation" class="grille-formulaire" @submit.prevent="inviter">
        <label class="champ pleine">Adresse e-mail *<input v-model="form.email" class="entree" type="email" required maxlength="254" /></label>
        <label class="champ pleine">Rôle
          <select v-model="form.role_id" class="entree">
            <option v-for="r in roles" :key="r.id" :value="r.id">{{ r.name }}</option>
          </select>
        </label>
        <p class="pleine aide">{{ roles.find((r) => r.id === form.role_id)?.description }}</p>
      </form>
      <template #actions>
        <button type="button" class="btn btn-secondaire" @click="modale = false">Annuler</button>
        <button type="submit" form="form-invitation" class="btn btn-primaire" :disabled="enCours || !form.email">Envoyer l'invitation</button>
      </template>
    </Modale>
  </div>
</template>

<style scoped>
.intro {
  margin: 0;
  color: var(--texte-doux);
  font-weight: 600;
}
.identite {
  display: flex;
  align-items: center;
  gap: 12px;
}
.actions {
  text-align: right;
}
.invitations {
  margin-top: 16px;
  padding: 18px 20px;
}
.invitations h3 {
  margin: 0 0 10px;
  font-size: 15px;
}
.invitations ul {
  margin: 0;
  padding: 0;
  list-style: none;
}
.invitations li {
  display: flex;
  align-items: center;
  gap: 10px;
  padding: 8px 0;
  color: var(--primaire);
}
.email {
  color: var(--texte);
  font-weight: 600;
}
.aide {
  margin: 0;
  font-size: 13px;
  color: var(--texte-discret);
}
</style>
