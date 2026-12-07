// Icônes des grands espaces : le nom vient des données (table « spaces », colonne « icone »).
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

export const iconeEspace = (nom: string) => ICONES[nom as keyof typeof ICONES] ?? Folder01Icon;
