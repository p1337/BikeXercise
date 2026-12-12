# Required-Reason-API-Inventar – 12.12.2026

Dieses Inventar begründet die tatsächlich verwendeten API-Kategorien im mitgelieferten `PrivacyInfo.xcprivacy`. Es ist keine vollständige Datenschutzerklärung und keine App-Store-Freigabe.

| Kategorie / Grund | Tatsächliche Verwendung | Quellbereiche |
|---|---|---|
| UserDefaults – CA92.1 | Eigene Einstellungen, Gerätezuordnungen und lokaler Testzeit-Spiegel | SensorHub, ProAccessStore, SwiftUI-AppStorage, eigene Stores |
| SystemBootTime – 35F9.1 | Verstrichene Zeit zwischen App-Ereignissen, Steuerungs-/Aufzeichnungsintervalle und Timer | SensorHub, RideSessionEngine, LibraryTrainingHistory, IndoorWorldView, ProAccessStore |
| FileTimestamp – C617.1 | Größe/Metadaten eigener Archiv-, Datenbank- und Cachedateien | RideArchive, HealthOriginal*, UnifiedRideDBStoragePathPolicy, IndoorRoadNetwork |
| FileTimestamp – 3B52.1 | Metadaten einer ausdrücklich gewählten externen Videodatei innerhalb des gewährten Zugriffs | CameraVideoInspector |
| DiskSpace – 85F4.1 | Freien Aufnahmespeicher im Kamera-UI anzeigen | CameraLiveVideo, CameraFeedView |
| DiskSpace – E174.1 | Aufnahme bei zu wenig Platz verhindern bzw. beenden | CameraLiveVideo |

Die Release-Prüfung liest das Manifest aus der tatsächlich exportierten und signierten App und vergleicht es mit der Quelle. Eine Datei nur im Repository zählt nicht als gebündeltes Manifest. Es werden keine pauschalen No-Collection- oder Tracking-Aussagen allein aus diesem API-Inventar erzeugt.

## Noch separat zu prüfen

Karten-/Routing-/Höhendienste erhalten anforderungsabhängig Koordinaten oder räumliche Ausschnitte. Ob und wie Anbieter diese verarbeiten/speichern, ist anhand ihrer Bedingungen zu prüfen und in der öffentlichen Datenschutzerklärung sowie den App-Store-Datenschutzangaben korrekt zu beschreiben. Die lokalen Trainings-/Health-Daten und jeder tatsächliche Exportpfad sind ebenfalls im gesamten Datenfluss zu berücksichtigen. Keine Werbe-/Analyse-SDKs wurden in dieser Quellprüfung gefunden; das ersetzt keine Prüfung zukünftiger Abhängigkeiten.

Vor kommerzieller Einreichung fehlen weiterhin der verifizierte Verantwortliche/Kontakt, veröffentlichte Datenschutz-/Support-URLs, abgestimmte Store-Datenschutzangaben und die tatsächliche StoreKit-/Verteilungs-Konfiguration. Der bestehende Ad-hoc-Kanal wird dadurch nicht geändert.

## Primärquellen

- Apple: [Gründe der API-Verwendung](https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitypereasons?language=objc), abgerufen 12.12.2026.
- Apple: [Required-Reason-APIs beschreiben](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api), abgerufen 12.12.2026.
- Apple: [TN3183 – Einträge im Privacy-Manifest](https://developer.apple.com/documentation/technotes/tn3183-adding-required-reason-api-entries-to-your-privacy-manifest), abgerufen 12.12.2026.
