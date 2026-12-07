import { Text, View } from "react-native";
import { SafeAreaView } from "react-native-safe-area-context";

import { Approbations } from "@/ecrans/Approbations";
import { C } from "@/lib/theme";

export default function OngletApprobations() {
  return (
    <SafeAreaView style={{ flex: 1 }} edges={["top"]}>
      <View style={{ paddingHorizontal: 16, paddingTop: 10 }}>
        <Text style={{ fontSize: 24, fontWeight: "800", color: C.texte }}>Décisions</Text>
        <Text style={{ color: C.texteDiscret }}>Les demandes de TRIX qui attendent votre accord</Text>
      </View>
      <Approbations mode="attente" />
    </SafeAreaView>
  );
}
