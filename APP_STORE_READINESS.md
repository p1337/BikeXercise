# BikeXercise – App-Store-Freigabecheck

Stand 12.12.2026; keine Einreichung und keine Zusage einer Zulassung. Maßgeblich sind die zum Einreichungszeitpunkt geltenden Apple-Richtlinien. Bestehende Ad-hoc-OTA-Verteilung bleibt separat.

## Mindestumfang der ersten öffentlichen Version

Apple schreibt keine Mindestanzahl von Features vor. Empfohlener eigener MVP: funktionierende lokale Fahrradprofile, verlässliche Outdoor-Aufzeichnung und Fahrtenhistorie mit Karten, eine brauchbare Indoor-Streckenfahrt mit Demo ohne Zusatzhardware, verständliche Einstellungen und Hilfe. GPX/Video/Trainer-Funktionen nur im beworbenen Umfang veröffentlichen, wenn vollständig getestet. Keine Platzhalter, leeren Ansichten, unfertigen Menüs oder nutzlosen Bezahlschranken. Nicht alle geplanten Erweiterungen sind zwingend für Version 1 erforderlich.

## Verbindliche Prüfpunkte

- [ ] App Review 2.1 / 4.2: abgeschlossene Kernfunktionen, keine Abstürze, reale Gerätetests und aussagekräftige Review-Anleitung. Demo-Strecke offline/ohne Trainer nachvollziehbar; Zubehördetails und erforderliche Testressourcen für Review.
- [ ] Review 5.2: Rechte an Quellcode, Logo, Fotos, Videos, Protokollreferenzen und Kartendaten geklärt; GPL-/MIT-Lizenzpflichten und Apple-/OSM-/Routing-Nutzungsbedingungen prüfen. Siehe [IP_AND_LICENSES.md](IP_AND_LICENSES.md).
- [ ] Review 5.1.1: vollständige, zutreffende Datenschutzerklärung unter öffentlicher HTTPS-URL, innerhalb der App leicht erreichbar. Anbieter/Verantwortlicher und Kontakt vom Inhaber freigeben. Datenflüsse, Zwecke, Empfänger, Rechtsgrundlagen, Speicherung, Löschung und Widerruf erfassen. Keine erfundenen Anbieterangaben.
- [ ] Apple Privacy Labels vollständig und wahrheitsgemäß anhand Datenflussanalyse; Kartensuche, externe Routing-/OSM-Dienste, Kamera-WLAN, lokale Dateien, HealthKit und optionale Integrationen prüfen. Nicht pauschal behaupten, dass keinerlei Daten übertragen werden.
- [ ] PrivacyInfo.xcprivacy erstellen und in das App-Bundle aufnehmen: alle tatsächlich genutzten Required Reason APIs anhand Quellcode/SDK inventarisieren, ausschließlich passende Apple-Codes deklarieren, Tracking-/Datenerhebungsangaben prüfen; keine erfundenen Gründe. Plist und archiviertes Bundle validieren.
- [ ] Berechtigungen nur bei Bedarf, verständliche Purpose Strings und funktionierende Ablehnungs-/Widerrufswege (GPS, Bluetooth, Kamera, lokales Netzwerk, Musik, Motion und ggf. HealthKit).
- [ ] HealthKit nur mit korrektem Entitlement, Freigaben, sachlich richtigen Fitnessdaten und ohne Werbe-/Trackingnutzung; Demo-/Testdaten nicht exportieren. Health-Funktionen nicht als fertig bewerben, solange BX-004 blockiert. Keine unzulässige iCloud-Speicherung persönlicher Health-Daten.
- [ ] Hintergrundmodi auf tatsächliche Funktionen beschränken, Akku-/Standort-/Sperrbildschirmtests, kontrollierter Trainer-Stop/Verbindungsverlust. Kein unnötiger Login; falls Konten eingeführt werden, Löschung innerhalb der App ermöglichen.
- [ ] App-Store-Connect-Datensatz, Titel, Untertitel, Kategorie, Beschreibung, Keywords, Support-URL, Datenschutzerklärungs-URL, Altersfreigabefragebogen, Copyright-Angabe mit bestätigtem Rechteinhaber, Export-Compliance und EU-Händlerstatus/DSA soweit anwendbar. Echte Screenshots der geforderten Geräteklassen, keine Renderings als tatsächliche App-Screenshots.
- [ ] SDK: ab 28.04.2026 mindestens Xcode 26 / iOS-26-SDK; ab 09.09.2026 Deployment Target mindestens iOS 13; ab April 2027 SDK iOS 27, Deployment Target mindestens iOS 15 (bestehendes iOS 17 erfüllt Target-Untergrenzen). Tatsächliche Xcode-/SDK-Version des Archives prüfen; ggf. Runner migrieren. Beta-Signing nicht verändern.
- [ ] Separate App-Store-Distribution mit passendem Apple-Provisioning/Entitlements, stabilem bestehendem Bundle-Identifier sofern im Entwicklerkonto möglich, App-Store-Connect Upload, TestFlight, Review und Freigabe. Ad-hoc-IPA ist keine öffentliche App-Store-Einreichung.
- [ ] Monetarisierung erst nach ausdrücklicher Freigabe BX-012: kostenloser Kern ausreichend nützlich, dauerhafter Kauf und/oder echtes Abo für laufenden Mehrwert; StoreKit/IAP nach geltenden territorialen Regeln, transparente Preise/Laufzeiten, Wiederherstellen von Käufen, Sandbox-Test, Erstattungs-/Aboablauf. Keine Gesundheitsdaten monetarisieren. Paid-Apps-Vertrag, Bank-/Steuerangaben bei Bedarf vom Inhaber.
- [ ] CI-Nachweise, reale Tests und App-Review-Entscheidung getrennt dokumentieren. Keine "App Store ready"-Behauptung nur aufgrund grüner Ad-hoc-Builds.

## Festgestellter Stand

Native iOS-App und Ad-hoc-Workflow vorhanden; project.yml target iOS 17.0, iPhone, Purpose Strings für wesentliche Funktionen. Das integrierte Paket vom 12.12. enthält ein quellbezogenes PrivacyInfo.xcprivacy mit vier Required-Reason-API-Kategorien, eine XcodeGen-Ressourcenzuordnung und einen Release-Gate, der das Manifest aus der tatsächlich signierten/exportierten App mit der Quelle vergleicht. [API-Inventar](Streckenschmiede/PRIVACY_API_INVENTORY.md). Der Quellstand allein bestätigt noch kein erfolgreiches Archiv.

Build 453/454 verwenden nachgewiesen Xcode 16.4. Build 456 verwendet nachgewiesen Xcode 26.3 / iOS-SDK 26.2; beide echten iOS-Kompilierungen mit/ohne HealthKit sind erfolgreich. Die Prüfung stoppte später an einem zu komplexen Ausdruck im Varianten-Test; spätere Regressionen, Simulatorlauf, Signierung und Privacy-Bundleprüfung dieses Pakets sind noch nicht nachgewiesen. Der identische Testausdruck wird vereinfacht und der vollständige Prüflauf erneut ausgeführt. Bundle-ID, Provisioning und bisheriger Ad-hoc-Kanal werden nicht umgestellt.

Die heutigen Bibliotheks-/Ghost-/Health-Funktionen, Free/Pro-Grenzen, Wetter, Höhen-HUD und StoreKit-2-Anbindung sind integriert und nativ kompiliert. Reale Produktkennungen und Verkauf bleiben ohne tatsächliche Store-Einrichtung deaktiviert; synthetische Store-Policytests sind keine ausgeführten Store-Käufe. Der lokale Ad-hoc-Testzeitraum ist kein Nachweis eines einmaligen öffentlichen Store-Trials pro Person. Der zusätzliche Watch-Pulsquellstand hat ein separat unsigned prüfbares Projekt; iPhone-Signing allein liefert keine installierbare Watch-App.

Die kostenlose Register-Vorrecherche und das aktuelle Asset-Inventar sind in [IP_AND_LICENSES.md](IP_AND_LICENSES.md) dokumentiert. Keine geprüfte öffentliche Datenschutzerklärung/Support-Seite gefunden. App Store Connect, tatsächlicher Rechteinhaber, kommerzielle Providerbedingungen und vollständige Datenflüsse sind nicht abschließend verifiziert. Die GPL-Datei bleibt unverändert. Keine kostenpflichtige Aktion oder öffentliche Store-Einreichung durchgeführt.

## Offizielle Quellen

- [Apple App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) (2.1, 3.1, 4.2, 5.1, 5.2)
- [Apple SDK-Anforderungen](https://developer.apple.com/support/upcoming-requirements/)
- [Apple Einreichung / kommende SDK-Anforderungen](https://developer.apple.com/app-store/submitting/)
- [Apple Required Reason APIs](https://developer.apple.com/documentation/BundleResources/describing-use-of-required-reason-api)
- [Apple Privacy Manifest](https://developer.apple.com/documentation/bundleresources/adding-a-privacy-manifest-to-your-app-or-third-party-sdk)
- [App Privacy in App Store Connect](https://developer.apple.com/help/app-store-connect/manage-app-information/manage-app-privacy)
- [Apple Screenshot-Anforderungen](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/)
