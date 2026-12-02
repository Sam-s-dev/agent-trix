// Icônes des grands espaces. Le nom vient des données (table « spaces », colonne « icone ») ;
// seules les icônes de cette liste sont affichables, une valeur inconnue donne une icône neutre.
import {
  Calendar03Icon,
  ChartIncreaseIcon,
  CheckmarkBadge01Icon,
  CodeIcon,
  CustomerSupportIcon,
  DashboardSquare01Icon,
  Folder01Icon,
  Invoice03Icon,
  Megaphone01Icon,
  Notification03Icon,
  Settings02Icon,
  Target02Icon,
  UserGroupIcon,
} from "@hugeicons/core-free-icons";

const ICONES = {
  Calendar03Icon,
  ChartIncreaseIcon,
  CheckmarkBadge01Icon,
  CodeIcon,
  CustomerSupportIcon,
  DashboardSquare01Icon,
  Folder01Icon,
  Invoice03Icon,
  Megaphone01Icon,
  Notification03Icon,
  Settings02Icon,
  Target02Icon,
  UserGroupIcon,
} as const;

export function iconeEspace(nom: string) {
  return ICONES[nom as keyof typeof ICONES] ?? Folder01Icon;
}
