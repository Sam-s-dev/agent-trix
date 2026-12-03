// Logos officiels des outils, servis localement. La LISTE des outils vient de la base
// (table « outils ») ; ce fichier associe seulement un identifiant à son image.
import agenda from "@/assets/logos/agenda.svg";
import docs from "@/assets/logos/docs.svg";
import drive from "@/assets/logos/drive.svg";
import gmail from "@/assets/logos/gmail.svg";
import sheets from "@/assets/logos/sheets.svg";

const LOGOS: Record<string, string> = {
  gmail,
  googlecalendar: agenda,
  googledrive: drive,
  googledocs: docs,
  googlesheets: sheets,
};

export const logoOutil = (id: string): string | undefined => LOGOS[id];
