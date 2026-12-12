# BikeXercise Watch – direkte Pulsübertragung (BX-028)

## Lieferumfang und tatsächliche Grenze

Dieses getrennte Projekt enthält die echte watchOS-App für eine ausdrücklich gestartete Pulsübertragung. Die Watch startet eine Radfahrtsitzung, liest den tatsächlichen jüngsten Puls samt ursprünglichem Messintervall aus `HKLiveWorkoutBuilder` und überträgt ihn über HealthKit-Workout-Mirroring. Die iPhone-App enthält den Empfänger und nutzt zulässige frische Werte über die vorhandene `SensorHub`-Quellenauswahl.

Das reguläre iPhone-Projekt und sein Signierungsprofil werden nicht verändert. Es bettet dieses Watch-Bundle **nicht** ein. `Watch/project.yml` ist standardmäßig ohne Signierung konfiguriert. Ein grüner Compilerlauf erzeugt daher **keine auf einer echten Watch installierbare Freigabe**. Native Kompilierung, gültige Signierung und tatsächliche Übertragung auf dem Geräte-Paar müssen getrennt nachgewiesen werden.

Die vorgeschlagene Watch-Bundle-ID `de.p1337.LoRaLab.watchpulse` ist lediglich die Projektkonfiguration, kein Nachweis einer registrierten Apple-App-ID oder eines vorhandenen Profils. Das Companion-Feld verweist exakt auf die bestehende iPhone-ID `de.p1337.LoRaLab`.

Das Watch-Icon ist eine unveränderte Bytekopie des bestehenden BikeXercise-X-App-Icons aus `Sources/Assets.xcassets/AppIcon.appiconset/app-icon-1024.png`. Es gibt keine neue Grafik oder Marke. Der eigene Asset-Katalog deklariert das 1024-Pixel-Icon für watchOS; seine tatsächlich akzeptierte Verarbeitung und die erzeugten Watch-Icon-Renditions müssen durch den unten aufgeführten nativen `actool`-/App-Build nachgewiesen werden.

## Benutzung nach gültiger Installation beider Apps

1. Auf dem iPhone **Puls und Blutsauerstoff → Watch-Puls empfangen** bewusst einschalten. Die Einstellung ist anfänglich aus.
2. Auf der gekoppelten Watch **BikeXercise Puls** öffnen, Indoor- oder Outdoor-Radfahrt wählen und **Puls übertragen** antippen. Auf beiden Geräten wird keine iPhone-Fahrt automatisch gestartet.
3. Die Watch fragt die tatsächliche Health-Freigabe an. Für eine Workout-Session fordert Apple Schreibberechtigung für Workouts; die App liest zusätzlich Herzfrequenz. Der erfolgreiche Abschluss des Dialogs wird nicht als Nachweis einer Puls-Lesefreigabe behandelt. Ohne echte Messung bleibt die Anzeige leer.
4. Die iPhone-Quellenwahl unterstützt **Nur Apple Watch live**. **Automatisch** bevorzugt frisches BLE, danach die direkte Watch-Sitzung, danach frische gespeicherte Health-Samples. Explizite Quellen wechseln bei Ausfall nicht stillschweigend.
5. **Beenden und verwerfen** auf der Watch beendet die Session und verwirft den Builder. Der iPhone-Button fordert dasselbe für die bestätigte Session an und zeigt einen fehlenden Stop-Nachweis ausdrücklich an. Bei unterbrochener Verbindung auf der Watch beenden.

Dieser Pulsmodus ruft weder `finishWorkout` noch `save` auf. Er speichert kein zusätzliches Workout. watchOS kann während der aktiven Session eigene Sensor-/Energiedaten in Health speichern; die App behauptet nicht, diese Systemmessungen rückwirkend zu entfernen. Die bestehende iPhone-Fahrt und deren freiwilliger Export bleiben separat. Die unveränderte direkte-BLE-Bedingung im Recorder verhindert einen erneuten Health-Export der Watch-Pulswerte.

## Lebenszyklus und Datengrenzen

- Ursprünglicher Start, Ende und ID jeder Messung bleiben erhalten. Empfangszeit wird separat erfasst. Der verwendete Wert ist `mostRecentQuantity()`, kein Durchschnitt oder hochgerechneter Puls; `mostRecentQuantityDateInterval()` liefert sein echtes Messintervall.
- Die gemeinsame Produktionspolicy akzeptiert nur passende Verbindung, neu ausgehandelten Challenge-Token, gleichbleibende Session-ID/Startzeit/Aktivität und streng steigende Sequenz. Alte HKSession-Objekte, verspätete vorherige Challenges, doppelte Sequenzen und bereits beendete Session-IDs liefern keinen Livewert.
- Eine Messung gilt höchstens fünf Sekunden und mit höchstens fünf Sekunden Messintervall als live; maximal eine Sekunde Zukunftstoleranz. Der iPhone-Empfänger begrenzt zusätzlich die monotone Zeit seit Empfang. Ein neuer Empfang oder ein wiederholtes Statuspaket datiert keine alte Probe um.
- JSON-Pakete sind auf 8 KiB begrenzt; ein HealthKit-Rückstau wird auf maximal 64 Pakete pro Callback begrenzt verarbeitet. Gepufferte Werte müssen trotzdem die ursprüngliche Frischeprüfung bestehen.
- Pause, aktueller Verbindungsverlust, bestätigtes Ende und Fehler entfernen den Livewert. Wiederverbindung erfordert eine neue Challenge. Ein ausstehender ausdrücklicher Stop bleibt für dieselbe Session bestehen; eine neue Session erbt den alten Stop nicht.
- Die Handshake- und Stop-Anfragen sind auf drei Versuche je Verbindung begrenzt. Kein periodischer Health-Export, keine Internetverbindung und keine Dateiablage von Watch-Paketen.
- Nach Watch-Prozessabbruch wird die von HealthKit zurückgegebene eigene aktive Session beendet/verworfen; die App erfindet keine fortgesetzte Messidentität und startet nicht automatisch neu. Nur der sichtbare Startknopf startet eine neue Session.
- HealthKit kann bei suspendierter iPhone-App Daten erst nach mehreren Minuten gesammelt liefern. Die Implementierung garantiert deshalb keine fortlaufende Hintergrund-Liveanzeige. Die vorhandene Health-Synchronisierung bleibt ein eigener, möglicherweise verzögerter Pfad.

## Native CI – ohne Profile, Upload oder Bezahlung

Alle folgenden Befehle laufen vom Repository-Hauptverzeichnis. Der vorhandene CI-Runner wählt Xcode 26.3. Kein `-allowProvisioningUpdates`, keine Team-ID und kein Apple-Kontozugriff werden für diese Prüfungen benötigt.

### Produktionspolicy wirklich ausführen

```bash
xcrun swiftc -swift-version 5 \
  Streckenschmiede/Sources/VitalReading.swift \
  Streckenschmiede/Sources/WatchHeartRateProtocol.swift \
  Streckenschmiede/Sources/WatchHeartRatePolicy.swift \
  Streckenschmiede/Tests/WatchHeartRatePolicySelfTest.swift \
  -o "$RUNNER_TEMP/watch-pulse-policy-tests"
"$RUNNER_TEMP/watch-pulse-policy-tests"
```

Der Test verwendet dieselben Wire-/Empfangs-/Quellenfunktionen wie die App: Originalzeiten, aktuelle/alte Session, Challenge, Reihenfolge, Pause/Ende/Fehler, Rückstau, Zeitrückgang, ungültige Pakete und explizite Quellenwahl. Er ruft weder HealthKit noch eine echte Watch auf.

Die bisherigen `VitalReadingSelfTest`, `HeartRateSourceSelectionPolicySelfTest` und `HealthVitalsDisabledSelfTest` behalten ihre bisherigen Source-Listen. Nur die beiden expliziten Modusanzahl-Prüfungen im VitalReading-Test ändern sich von drei auf vier. Der neue Watch-Test ist zusätzlich.

### Reale Watch-APIs gegen das Watch-SDK kompilieren

```bash
xcrun --sdk watchos swiftc -emit-sil -whole-module-optimization -parse-as-library \
  -swift-version 5 -module-name BikeXerciseWatch \
  -target arm64_32-apple-watchos10.0 \
  -sdk "$(xcrun --sdk watchos --show-sdk-path)" \
  Streckenschmiede/Sources/VitalReading.swift \
  Streckenschmiede/Sources/WatchHeartRateProtocol.swift \
  Streckenschmiede/Sources/WatchHeartRatePolicy.swift \
  Streckenschmiede/Watch/Sources/WatchPulseWorkout.swift \
  Streckenschmiede/Watch/Sources/BikeXerciseWatchApp.swift \
  -o /dev/null
```

Die vorhandenen beiden vollständigen nativen iPhone-Sourceprüfungen kompilieren den neuen `WatchHeartRateMonitor` einmal mit `HEALTHKIT_ENABLED` und einmal ohne HealthKit. `#if HEALTHKIT_ENABLED && os(iOS)` verhindert die Verwendung von iOS-17-Workout-Mirroring im reinen macOS-Policytest.

### Separates vollständiges unsigned Watch-App-Bundle bauen

```bash
xcodegen generate --spec Streckenschmiede/Watch/project.yml --project Streckenschmiede/Watch
xcodebuild \
  -project Streckenschmiede/Watch/BikeXerciseWatch.xcodeproj \
  -scheme BikeXerciseWatch -configuration Release \
  -sdk watchos -destination 'generic/platform=watchOS' \
  -derivedDataPath "$RUNNER_TEMP/watch-unsigned" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
```

Die erzeugte `.xcodeproj` und `Generated/Info.plist` sind lokale Buildprodukte. Dieses Buildkommando ändert das reguläre iPhone-Projekt nicht. Der Watch-Quellstand verwendet Apples moderne einzelne App-Target-Konfiguration; keine veraltete separate WatchKit-Extension bei watchOS 10.

## Konkrete Signierungsübergabe – noch auszuführen

Vor einer echten Geräteinstallation ist der folgende konkrete Abgleich erforderlich. Es wurden keine Kennungen registriert, Profile erzeugt, Zertifikate ersetzt oder vorhandenen iPhone-Secrets geändert.

1. Im tatsächlich zuständigen Apple-Developer-Team prüfen, ob die vorgeschlagene Watch-App-ID verfügbar und passend ist. Ein konkretes Watch-Bundle mit HealthKit-Fähigkeit und kompatibler Companion-ID muss eingerichtet bzw. bestätigt sein. Bei abweichender bestätigter ID nur das getrennte Watch-Projekt gezielt anpassen; bestehende iPhone-ID erhalten.
2. Für den gewählten Geräte-/Verteilungskanal ein tatsächlich gültiges Watch-Profil und passende Signieridentität bereitstellen. HealthKit-Entitlement, Team, Bundle-ID, Gültigkeit und Testgeräte prüfen. Das bisherige spezifische iPhone-Profil ist kein Watch-Profilnachweis.
3. Die getrennte Watch-App mit den echten bestätigten Einstellungen signieren. Erst dafür `CODE_SIGNING_ALLOWED` und `CODE_SIGNING_REQUIRED` bewusst aktivieren. Keine Beispiel-Team-ID, kein erfundenes Profil und kein automatisches Umstellen des bestehenden Release-Workflows.
4. Watch-App und vorhandene iPhone-App müssen auf dem gekoppelten realen Paar als Companion zusammenpassen. Das hier gebaute unsigned Bundle allein kann nicht installiert werden. Eine später erforderliche signierte Companion-Einbettung/Verteilung muss separat und mit validierten Profilen vorbereitet werden; das reguläre OTA-IPA enthält derzeit absichtlich kein Watch-Bundle.
5. Erst nach geprüften Signaturen und tatsächlicher Installation die folgende Geräteabnahme durchführen. Eine Store-Veröffentlichung erfordert zusätzlich deren eigene Assets/Store-/Datenschutzprüfung und ist nicht Teil dieser unsigned Vorbereitung.

## Geräteabnahme BX-028 – bleibt offen

Ein eindeutiger Mindestbuild darf erst nach erfolgreicher nativer Prüfung und verfügbarer signierter Watch-App eingetragen werden. Auf echter Watch und gekoppeltem iPhone prüfen:

- Freigabe ablehnen: kein erfundener Puls, verständlicher Status, Beenden jederzeit erreichbar.
- Freigabe und ausdrücklicher Start: aktueller Watch-Wert und sein Messzeitpunkt stimmen mit der iPhone-Anzeige überein. Automatische Quelle und feste Watch-Quelle reagieren wie beschrieben; bevorzugtes frisches BLE bleibt vorrangig.
- Watch pausieren/entfernen, Verbindung trennen oder iPhone sperren: alte Werte verschwinden spätestens nach ihrer Frist. Verspätete Pakete nach Rückkehr werden nicht als gerade gemessen angezeigt.
- Wiederverbindung derselben aktiven Session und anschließender bewusster neuer Start: keine alte Session, kein wiederkehrender alter Puls, kein Stop-Befehl der vorigen Session für die neue.
- Auf Watch und auf iPhone beenden: ein fehlender Remote-Stop wird nicht als bestätigt angezeigt; Watch-Sitzung endet tatsächlich. Ein zusätzlicher von diesem Pulsmodus gespeicherter Health-Workout darf nicht entstehen. Automatisch von watchOS erzeugte einzelne Messwerte sind davon getrennt.
- Watch-App während aktiver Übertragung beenden/Absturz-Recovery: keine automatische Wiederaufnahme mit neuer erfundener Messidentität; eigene zurückgegebene Session wird beendet/verworfen.
- Echte iPhone-Radfahrt aufzeichnen und den späteren Health-Export prüfen: Watch-Puls bleibt als Watch-Quelle erkennbar und wird nicht erneut als eigener BLE-Puls an Health geschrieben.

## Primärquellen

Direkt geprüft am 12.12.2026:

- [Apple: Multidevice-Workout-App, iOS 17 / watchOS 10](https://developer.apple.com/documentation/healthkit/building-a-multidevice-workout-app)
- [Mirroring-Start, mehrere Instanzen bei Wiederverbindung](https://developer.apple.com/documentation/healthkit/hkhealthstore/workoutsessionmirroringstarthandler)
- [Watch startet Mirroring](https://developer.apple.com/documentation/healthkit/hkworkoutsession/startmirroringtocompaniondevice(completion:))
- [Datenübertragung zwischen Workout-Sessions](https://developer.apple.com/documentation/healthkit/hkworkoutsession/sendtoremoteworkoutsession(data:completion:))
- [Gepufferte Daten bei suspendiertem iPhone](https://developer.apple.com/documentation/healthkit/hkworkoutsessiondelegate/workoutsession(_:didreceivedatafromremoteworkoutsession:))
- [Workout-Sessions, Freigaben, automatisch gespeicherte Systemmessungen und Hintergrundmodus](https://developer.apple.com/documentation/healthkit/running-workout-sessions)
- [Tatsächliche jüngste Menge](https://developer.apple.com/documentation/healthkit/hkstatistics/mostrecentquantity()) und [deren Messintervall](https://developer.apple.com/documentation/healthkit/hkstatistics/mostrecentquantitydateinterval())
- [Builder ohne Workout-Speicherung verwerfen](https://developer.apple.com/documentation/healthkit/hkworkoutbuilder/discardworkout())
- [Wiederherstellung einer unterbrochenen eigenen Session](https://developer.apple.com/documentation/healthkit/hkhealthstore/recoveractiveworkoutsession(completion:))
- [Modernes einzelnes Watch-App-Target](https://developer.apple.com/documentation/watchos-apps/migrating-to-a-single-target-watchos-app)
- [XcodeGen-Projektspezifikation](https://github.com/yonaskolb/XcodeGen/blob/master/Docs/ProjectSpec.md)
