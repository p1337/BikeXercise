# BikeXercise – aktuelles verbindliches Backlog

Stand: 08.12.2026 · Branch `streckenschmiede-ios` · Store: https://p1337.github.io/BikeXercise/

**Offene Geräteabnahmen:** [ABNAHME_OFFEN.md](ABNAHME_OFFEN.md). Keine Abnahme ohne ausdrückliche Bestätigung der jeweiligen Test-ID und des tatsächlich installierten Builds.

**Neue Anforderungen zuerst hier erfassen.** Diese Liste hat Vorrang vor den historischen Aufgaben weiter unten. Verbindlicher Ablauf: [AGENTS.md](AGENTS.md). `[ ]` offen, `[~]` in Arbeit, `[!]` blockiert, `[x]` nachgewiesen erledigt. Ein Commit, grüner Build und iPhone-Abnahme sind unterschiedliche Nachweise. Nicht committed Codefragmente zählen nicht.

## P0 · BX-001 – Indoor-Tasten und Feedback [~]

Code-Folgekorrektur: gemeinsame Eingabehaptik für Steuerbuttons und Click, auch Zoom-Grenzwerte, Leistung über bestehenden separaten Pfad; bestätigte Kehrtwende mit eigenem Manöverfeedback nach vorhandener Rückweggeometrie. Andere App-Bedienelemente und reale Geräteabnahme offen. Doppelkehrtwendenursache nach Video prüfen.

**P0 Robert 08.12.2026 16:24:** Jeder Indoor-Steuerbutton (Touch, Click-Controller, auch unveränderte Grenzwerte) löst genau ein unmittelbares Eingabe-Haptikfeedback aus; jede ausgeführte manuelle oder automatische Kehrtwende zusätzlich ein eigenes deutliches Manöverfeedback, nicht pro Frame und nicht bei abgelehnter Wende. Pause, Zoom, Watt, Abbiegen und Umfahrung einbeziehen; iPhone-Hardwaretest.

Stand: [cd36710](https://github.com/p1337/BikeXercise/commit/cd36710ee4d571da9e11c58fdd7e036da73dfa77), [Build 335](https://github.com/p1337/BikeXercise/actions/runs/47986585560) erfolgreich signiert und via Pages veröffentlicht (Swift-Syntax, ausgewählte Referenztests und Signatur/OTA erfolgreich; übrige Tests/Simulator teils übersprungen; öffentlicher Direktabruf in diesem Lauf nicht verifizierbar). Sofortlauf: [1e2f6cf](https://github.com/p1337/BikeXercise/commit/1e2f6cf088b4e609496a57761aabbf8723769219) ergänzt getrennte Eingabe-/Ausführungsrückmeldung (orange/grün), einmalige Haptik bei abgeschlossenen bestätigten Abbiegevorgängen einschließlich automatischem Geradeausfahren und Kehrtwenden, Ausführungsfeedback bei tatsächlicher Zoom-/Tempoänderung. [Build 338](https://github.com/p1337/BikeXercise/actions/runs/47993471635) gestartet; CI, öffentlicher Abruf, iPhone-Abnahme, allgemeine automatische Routenmanöver, Pause/Weiter und vollständiges Controller-/Wattfeedback noch offen. Kein zusätzlicher Build während 338.

- [x] Code: echte Layoutzeilen, 44-pt-Trefferflächen und mindestens 10 pt Abstand; Minus-/Plus-Lupe oben, Geradeaus oben im Steuerkreuz, links/rechts mittig, Kehrtwende unten, Schildkröte links/Hase rechts darunter im Demo-Modus.
- [x] Code: gemeinsamer Touch-/Click-Eingabepfad, Blinkfeedback, Haptik bei performUTurn.
- [ ] Alle tatsächlichen Aktionen einschließlich automatischer Abbiegungen, Notwenden, Geradeaus, Pause/Weiter, Zoom und Leistungsänderungen rückmelden. Eingabe und ausgeführte Aktion unterscheiden; keine Vibration pro Frame.
- [ ] Controller: D-Pad links/rechts/oben/unten = abbiegen/geradeaus/wenden, Z/A links/rechts, Y/B Zoom, +/- künftig Demo-Watt. Wiederholte Abbiegungsauswahl bleibt erhalten.
- [ ] Build, Installation, Hoch-/Querformat und kleines Display abnehmen. Keine überlappenden Tasten oder verdeckten Marker; alle Funktionen per Touch und Controller testen.

## P0 · BX-002 – Ungewollte Rückwärtsfahrt / Sackgassen [ ]

08.12.2026 18:55 – Parallelstand geprüft: Build 360 abgebrochen, [Build 361](https://github.com/p1337/BikeXercise/actions/runs/48123476704) mit [Commit 83d3c5f](https://github.com/p1337/BikeXercise/commit/83d3c5ff2afde67108a46129252f757af08e49c6) läuft. Renderer zeichnet 3D-Vordergrundlinie ausschließlich anhand tatsächlich platzierter nativer Terrain-Annotationen; kein Ersatz durch flache unabhängige Kartenprojektion. Während Layoutwechseln kann die Zeichnung vorübergehend fehlen. Syntax, Physik-, Routing- und FTMS-Tests in CI bestanden, signiertes Archiv/Pages noch offen. T07 bleibt bis bestätigtem Release und Geräteprüfung offen. Kein konkurrierender Build durch diesen Lauf.


**P0 · BX-002/T07 – Sichtbare Streckenlinie in der 3D-Ansicht (Robert, 08.12.2026) [ ]**

- Ist: MapKits native Linie kann trotz höchster Overlay-Ebene unter 3D-Gelände oder Gebäuden verschwinden. Diese Vorgabe ersetzt für 3D die frühere Sperre der Vordergrundlinie.
- Ziel/Schritte: Strecke und gewählte Abzweige in der 3D-Fahrt als transparente Vordergrundzeichnung über der Kartenfläche halten. Vorhandene Streckenkoordinaten, Fahrt, 3D-Kamera und Pfeilposition unverändert lassen. Flache Ansicht behält die native Linie; keine doppelte Linie. Optische Perspektivartefakte an Viadukten/Fassaden sind gegenüber einer unsichtbaren Route nachrangig; keine falsche Höhen- oder Routingkorrektur daraus ableiten.
- Test/Abnahme: freie Fahrt und geführte Route bei Gelände, Gebäude und Viadukt, Zoom, Umschalten 3D/flach, Rückkehr aus dem Hintergrund, neue Route. Linie sichtbar, Pfeil erkennbar, keine alte oder doppelte Linie. Nach verifiziertem Download Build und konkrete Schritte in ABNAHME_OFFEN.md führen. Erst nach Nutzerabnahme schließen.

08.12.2026 17:35: [Build 357](https://github.com/p1337/BikeXercise/actions/runs/48096694977) bestätigt Swift-Syntax, Indoor-Kreuzungsregression, Physik, Signatur-/OTA-Prüfung und erfolgreichen Pages-Job. Tatsächlicher öffentlicher Direktabruf nicht separat bestätigt; Wiederholungsfahrt T01/T06 offen. Mehrere Vollvalidierungstests (u.a. FTMS-Codec, GPS-Grade, Simulator) wurden übersprungen.

Videoanalyse 08.12.2026 (55 s, 30 km/h, 200 W): bei ca. 37 s kurz entgegengesetzter Pfeil, danach starker Kameraschwenk und neue Abzweiggeometrie, bei 43–49 s weitere Rotation. Distanz steigt; exakte Ursache nicht allein aus Video beweisbar. Codebefund: auf Null geklemmte Projektion kann bereits passierte OSM-Kreuzung als unmittelbar voraus einstufen; Commit akzeptierte kurzen Rückwärtsanschluss. Korrektur: gerichtete Vorwärtsprüfung bei Graph und Commit, Abweisung kurzer Rücklaufspitzen im Anschluss, Kamerachord nicht mehr entgegen aktuellem Kurs, keine Kursneuberechnung aus degeneriertem Segment. Regressionen für passierte/exakte/vorausliegende Kreuzung ergänzt. Manuelle Kehrtwenden und importierte Geometrie unverändert; iOS-CI und Wiederholungsfahrt offen. Video nicht ins Repository kopiert.

**P0 Robert 08.12.2026 16:24:** Wiederholte Doppelkehrtwende während laufender Fahrt, Video angekündigt. Nach Videoeingang tatsächlichen Ablauf prüfen; zwischen Kamerarotation, fehlerhafter Routengeometrie und automatischer Notwende unterscheiden. Ungewollte A→B→A-Rücksprünge verhindern, echte Sackgassen genau einmal verlassen, keine pauschale Sperre legitimer manueller Wenden/Spitzkehren. Reproduzierbaren Regressionstest und Gerätetest ergänzen.

Code-Folgekorrektur: native Route auf oberster MapKit-Overlay-Ebene `.aboveLabels`, 7 pt, neue Linie vor Entfernen der alten, freie Fahrt 30 m statt 5 m Aktualisierungsabstand, Konfigurationswechsel erzwingt Neuanlage. Keine Screen-Space-Fassadenlinie. Tatsächliche 3D-Tiefenverdeckung bleibt mit MapKit möglich; flache Straßenansicht ist der Rückfall. CI und iPhone-Abnahme offen.

**P0 Reklamation Robert:** Streckenlinie verschwindet weiterhin unter Karte/Terrain. Native Overlay-Ebene, Aktualisierungsflackern und 3D-Tiefenverdeckung getrennt prüfen; stabile Überlagerung oberhalb Labels, neue Linie vor Entfernen alter Linie installieren, freie Fahrt nicht je 5 m neu zeichnen. Flache Straßenansicht als zuverlässiger geometrischer Rückfall; keine Fassaden-Screen-Space-Linie. iPhone-Tests an Bergen, Gebäuden, Zoom, Wiederaufnahme und Routenwechsel.

[Build 351](https://github.com/p1337/BikeXercise/actions/runs/48081205320), HEAD 797c9eb: nach den Korrekturen 349/350 ist Signatur/OTA/Pages laut CI erfolgreich. Letzter Commit ergänzt OSM-Regeln/Tests. Neue Straßenstart-/3D-Abnahmen T03/T04 in ABNAHME_OFFEN.md; frühere Reklamationen sind nicht durch CI abgenommen.

08.12.2026 – Folgekorrektur: OSM-Zugangshierarchie bicycle > vehicle > access im bestehenden Graph-Decoder; explizite Radfreigaben erhalten, allgemeine Fahrzeugverbote und zweckgebundene Sperren beachten. Isolierter Swift-Regelkern lokal 15/15 Assertions bestanden; Graph-Regressionen für nächstgelegenen gesperrten Weg, Einbahnrichtung und Rad-Gegenrichtung ergänzt. Regulärer iOS-CI, Signatur, Deployment und Gerätetest offen. Zeitabhängige und komplexe OSM-Zugangsregeln bleiben offen. Referenz: https://wiki.openstreetmap.org/wiki/Key:access.

**Umsetzungsstand:** Commit d12bf7f / [Build 350](https://github.com/p1337/BikeXercise/actions/runs/48080414922): native Karten-Polylinien statt Fassaden-Overlay, Pitch 55° (flache Ansicht optional), manuelle Straßenplatzierung sowie konservative automatische Wiederplatzierung bei anhaltender Abweichung >25 m in bestätigter OSM-Abdeckung. Distanz bleibt erhalten; keine Änderung importierter oder geführter Routen. Kompilierung, Darstellung/Okklusion am iPhone, Regressionstests und Deployment noch offen. Vorheriger Build 349 erfolgreich.

**Nutzerreklamation – 3D-Straßenplatzierung:** Screenshot nach Watt-Fix zeigt 38 km/h und 500 W, aber Linie und Pfeil optisch auf Gebäudefassade. Zwei Ursachen getrennt prüfen: tatsächliche Koordinaten gegen erlaubtes OSM-Segment und Bildschirmprojektion der 3D-Karte. Aktueller Renderer verbindet Bildschirmpositionen von Annotationen als UIKit-Layer ohne Tiefentest, Kamera mit 85° Pitch. Native MapKit-Overlay-Linie auf Kartenebene statt überlagerter Fassaden-Zickzacklinie; moderate Perspektive und explizite flache Straßenansicht. Ein-Klick „Auf Straße setzen“ im freien Modus, nur bestätigte befahrbare Kante, keine Distanz durch Versatz, Ziele und importierte Tracks nicht eigenmächtig ersetzen. Bei fehlender Graphabdeckung klar anzeigen und nachladen. Tests: Start neben Straße, laufende Fahrt versetzen, alte Routingantwort, Höhenwechsel, Gebäude, Karte und Minimap konsistent, iPhone-Geräteabnahme. Öffentliche MapKit-API garantiert keine perfekte Gebäudeokklusion oder exakte Straßenhöhe; ggf. flache Ansicht als Rückfall.

**Nutzerreklamation 08.12.2026 15:03 – P0 Startposition:** Virtuellen Fahrer bei freier Fahrt ohne befahrbaren Weg am Start automatisch auf den nächstgelegenen bestätigten, für Fahrräder zulässigen OSM-Straßenabschnitt setzen und von dort weiterfahren. Keine gerade Verbindung durch Gebäude oder Wiesen, kein künstlicher Distanzgewinn; Richtung des zulässigen Weges übernehmen, Start-/Kamera-/Indexzustand gemeinsam aktualisieren. Wenn lokale Abdeckung noch fehlt, auf bestätigten Graph warten und automatisch erneut versuchen; keine erfundene Straße. Bei laufender Fahrt echte Sackgassenlogik und bestehendes Ziel erhalten. Tests abseits Straße, Einbahnstraße, gesperrte Wege, Graphlücke, Neustart und Gas ohne Sensor.

- [ ] Ursache mit Route-Revision, Segmentindex, Distanz, Kurs und Wendungsgrund nachvollziehen: echte rückwärts verlaufende Geometrie, doppelter Streckenabschnitt, Kamera oder veralteter Routing-Callback.
- [ ] Regressionen A→B→A→C, doppelte Segmente, Kreuzungen, 180°-Winkel, veraltete asynchrone Antworten, Sackgasse testen. Aktive Route stabil halten, Fortschritt je Revision monoton; nur bestätigte Änderung ersetzt Geometrie.
- [ ] Unbeabsichtigte Umkehr in neuen Verlängerungen erkennen und ablehnen, legitime Spitzkehren und ausdrücklich importierte Strecken bewahren. Keine Umkehr wegen fehlender Daten.
- [ ] Sackgassen aus Vorschlägen ausschließen; bei tatsächlicher Sackgasse genau eine kontrollierte Wende, geeignete Kreuzung anfahren und ursprüngliches Ziel beibehalten. Jede echte Wende kurz vibrieren und U-Turn blinken lassen.
- [ ] Testfahrt bei hohem Demo-Tempo ohne Wendependel, unnötige Neuberechnung oder rückwärts springende Distanz. OSM-Abzweige grau zeigen und durchschalten; Gegenrichtung/Geradeaus beendet vorige Auswahl.

## P0 · BX-003 – Gemeinsame Fahrtenbibliothek [ ]

- [ ] "Aufgezeichnete Fahrten" öffnet unmittelbar eine chronologische Liste aller lokalen und freigegebenen Apple-Health-Radfahrten, keine Untermenüs statt Fahrten.
- [ ] Jede Fahrt mit tatsächlicher Kartenlinie, Datum, Distanz, Zeit und Kennzahlen; bei Video tatsächliches Vorschaubild oberhalb der Karte; mehrere Clips gruppieren. Health-Fahrten ohne GPS klar kennzeichnen.
- [ ] Direkt GPX oder Real Video nachfahren, ohne erneute Dateiauswahl. Externe Importe nur als Zusatzaktion. Vorhandene lokale Videoverknüpfungen und Zeitanker erhalten, fehlende Dateien nicht vortäuschen.
- [ ] Eigene Health-Exporte anhand stabiler ID deduplizieren. Lazy-Vorschauen, begrenzte Thumbnail-Auflösung, keine AVPlayer je Zeile, bestätigte Löschung.
- [ ] Gemischte Liste mit lokalen und Health-Fahrten, Video/ohne Video, mehreren Clips, fehlender Datei und doppeltem Export auf iPhone testen.

## P0 · BX-004 – HealthKit Import und Export [!]

08.12.2026 – Import-Datenerhalt: Direktes Nachfahren einer Health-Fahrt konnte die bestehende Datenbankzeile mit neu fehlenden Messwerten überschreiben; überlappende asynchrone Importe konnten inzwischen gespeicherte Routen verlieren. Beide Health-Schreibpfade verwenden jetzt eine gemeinsame Merge-Funktion, die unmittelbar vor dem synchronen SQLite-Speichern die aktuelle Zeile und Originalroute liest, fehlende/ungültige Messwerte nicht überschreibt und die vorhandene GPX bewahrt. Lokaler Swift-Regeltest 30/30 Assertions (16 neue), Geräte-/SQLite-Integration und CI offen. Keine Aktualisierung bereits gespeicherter Originalrouten erzwungen; automatische Exportintegration weiterhin offen.

**Ergänzung Robert 08.12.2026 10:46 MEZ (P0, BX-004/BX-021):** Automatischer bidirektionaler HealthKit-Abgleich nach einmaliger ausdrücklicher iOS-Freigabe; kein manueller Synchronisationsknopf als Voraussetzung. App-Start/Vordergrund sowie HealthKit ObserverQuery und Background Delivery soweit berechtigt und von iOS zugelassen; persistenter inkrementeller Import (Anchor), sichere Wiederholung, SQLite, UUID/Sync-ID-Deduplizierung, keine Löschschleife. Automatischer Export geeigneter abgeschlossener eigener Radfahrten (Maximaltempo strikt unter 70 km/h, keine Demo/Auto/Testfahrten), auch nach Tageswechsel/Wiederherstellung und rückwirkend nach Freigabe. Workout- und Routenteilfehler getrennt wiederholen. Keine erfundenen Daten, keine Cloud-Übertragung. Einmalige Verbindungsaktion und optionaler Diagnose-/Retry-Knopf zulässig. Keine Profil-/Signaturänderung ohne separate Freigabe.

- [ ] Automatischer initialer Import nach Autorisierung, App-Start/Vordergrund, lokale Aktualisierung ohne manuellen Sync; Test mit Neustart und neuer Health-Fahrt.
  - Code-Teilstand: [73fa4ef](https://github.com/p1337/BikeXercise/commit/73fa4eff25912b6ca3319723325c186eb104776c) implementiert einmalige Verbindungsaktion, persistent aktivierten automatischen Import bei App-Start/Vordergrund/Fahrtenbibliothek, gemeinsame Health-Instanz und Aktualisierung der lokalen Liste nach Import. Ein manueller Retry bleibt optional. Vollständiger Import statt Anchor; Hintergrundbeobachtung und Export fehlen. CI/Signatur/Deployment und Geräteabnahme noch nicht nachgewiesen.
- [ ] HealthKit ObserverQuery/Background Delivery, tatsächliches signiertes Entitlement und persistenter Anchor; iOS-Ausführungsgrenzen, Fehler-/Retry-Verhalten prüfen.
  - 08.12.2026: [Build 342](https://github.com/p1337/BikeXercise/actions/runs/48033566350) erfolgreich signiert und Pages-Job erfolgreich; Basis-HealthKit-Entitlement im CI geprüft. Hintergrundzustellung benötigt separates signiertes `com.apple.developer.healthkit.background-delivery`; keine Profiländerung ohne Freigabe. Neuer Code-Teilstand: persistenter Workout-Anchor, idempotenter inkrementeller Import, Wiederholung fehlender GPS-Routen, ObserverQuery für Workouts und Routen während laufender App, zusammengefasste parallele Refresh-Anfragen. 14 lokal bestandene Assertions des isolierten Import-Regelkerns; [Build 343](https://github.com/p1337/BikeXercise/actions/runs/48042561418) hat diesen Test, signierten iOS-Build, OTA-Signaturprüfung und Pages-Job erfolgreich abgeschlossen. Unabhängiger Downloadabruf und HealthKit-Gerätetest, Export sowie echte Hintergrundzustellung offen. Kein Fortschreiben des Anchors nach lokalem Speicherfehler. Keine Löschweitergabe an lokale Archive.
- [ ] Automatischer Export mit Schreibfreigabe, persistenter ID/Status, Teilfehlern und Echo-Deduplizierung; keine Duplikate, Demo oder unzulässigen Fahrten.
- [ ] Geräteabnahme: einmal verbinden, externe Fahrt ohne Knopf importieren, eigene Fahrt ohne Knopf exportieren, Neustart/Offline/fehlende Freigabe und doppelte Synchronisierung prüfen.


Signaturnachweis: Build 342 prüfte die Basis-HealthKit-Berechtigung im bestehenden Profil und in der exportierten IPA erfolgreich. Separates Background-Delivery-Entitlement ist im aktuellen Signing-Workflow nicht enthalten; Hintergrundzustellung über suspendierte App und etwaige Profiländerung bleiben gesondert zu klären. Schreibberechtigung, Exportintegration und echte Geräteabnahme bleiben offen. Bundle-ID und bestehende Profile unverändert.

Export-Sicherheitsbefund 08.12.2026: `writeDailyGPX` erzeugt auch Archivzeilen für laufende Fahrten (Bibliothek und manueller GPX-Export). `RideArchiveEntry` enthält keine eindeutige Abschluss- oder Aktivitätsherkunft. Nicht alle vorhandenen Archivzeilen blind als echte abgeschlossene Radfahrten zu Apple Health schreiben. Persistente Abschluss- und Herkunftsnachweise ergänzen; unklare Altdaten nicht automatisch als Radfahrt einstufen. Lokaler separater Kandidaten-Regelkern: 24/24 neue Assertions, bestehender Export-Regelkern erneut 37/37. Noch nicht integriert oder in CI getestet.

[Build 344](https://github.com/p1337/BikeXercise/actions/runs/48043892093): CI bestätigt Syntax, Health-Import-Regeln, RideSession-Recovery, RideArchive-Tests, signierte IPA, OTA-Verifikation und erfolgreichen Pages-Job. Andere Regressionen teilweise übersprungen; unabhängiger Abruf und Gerätetest offen.

Code-Teilstand nach Build 343: optionaler persistenter Abschlusszeitpunkt im RideArchiveEntry (Alt-/Zwischenstände bleiben nil), Schutz vor Überschreiben abgeschlossener Archivzeilen durch Zwischenstände, Recovery von finished/finishing ohne erneute Fahrt oder zusätzliche Zeit und Blockade neuer Aufzeichnung bei fehlgeschlagenem Archivieren. Tests für die neuen Zustände in normalen CI-Build integriert. Aktivitätsherkunft, HealthKit-Export, Geräteabnahme und Build-Nachweis noch offen.

- [ ] HealthKit-Featureflag, Lese-/Schreib-Usage-Descriptions, signiertes Entitlement und Nutzerfreigabe. Ohne Freigabe keine behaupteten Exporte.
- [ ] Eigene abgeschlossene Radfahrten mit Maximalgeschwindigkeit streng unter 70 km/h automatisch übertragen; 70,0 und darüber ausschließen. Interpretation als Fahrt-Maximum dokumentieren; bekannte Auto-/Testfahrten sowie Demo ausschließen.
- [ ] Vergangene geeignete Fahrten nach Freigabe nachziehen; Abschluss, Tageswechsel, Wiederherstellung und erneute Versuche unterstützen. Stabile Sync-ID, persistenter Exportstatus, keine Duplikate; Workout-/Route-Teilfehler getrennt wiederholen.
- [ ] GPS-Zeitstempel, tatsächliche Distanz, Fahrtzeit, Route und vorhandene unterstützte Sensorwerte übertragen; keine erfundenen Daten. In Apple Health/Fitness nachweisen und Karten in BX-003 integrieren.
- [ ] Grenztests 69,9 / 70,0 / 70,1 km/h, fehlende Werte, verweigerte Freigabe, doppelte Exporte, GPS-Lücken und Gerätetest.

## P0 · BX-018 – Automatische oder manuelle Outdoor-Aufzeichnung [~]

[Build 345](https://github.com/p1337/BikeXercise/actions/runs/48053613744) bestätigt regulären Recording-Policy-Test, signiertes Archiv, OTA-Verifikation und erfolgreichen Pages-Job. Geräteabnahme bleibt offen.

08.12.2026: Code-Teilstand: persistenter Moduswahl-Picker (Bestand standardmäßig automatisch), integrierte Entscheidungspolitik im bestehenden RideTracker, ausdrücklicher Start einschließlich Standortfreigabe, Wiederherstellung auf ausdrückliche Aktion im manuellen Modus, Tageswechsel-/Stopp-Sperre, bestehende LocationModePolicy für Live-Position ohne Recording. Kein neues paralleles Aufzeichnungssystem. 46 Assertions des isolierten vorbereiteten Entscheidungskerns lokal wiederholt bestanden; regulärer CI-Test ergänzt. Gesamte SwiftUI-/iOS-Integration, Wechsel während aktiver Aufzeichnung, signierter Build und Geräteabnahme noch offen.

**Nutzeranforderung 08.12.2026:** Aufzeichnungsmodus in den Optionen dauerhaft zwischen automatisch und manuell umschalten. Bestehende Navigation, Standortanzeige, Kamera, Sensoren und App-Grunddesign bleiben erhalten.

- [ ] Bestehenden RideTracker, RideSessionEngine, DailyRidePolicy und Fahrt-Kontextmenü erweitern; keine konkurrierende Aufzeichnungslogik. Automatisch = bisherige automatische Tagesaufzeichnung; manuell = Aufzeichnung ausschließlich nach ausdrücklichem Start. Live-Standort und Navigation bleiben auch ohne Aufzeichnung verfügbar.
- [ ] Einstellung persistent speichern; klare Zustände Start, Pause, Fortsetzen, Stoppen/Speichern und neue Fahrt. Wechsel während laufender Fahrt darf weder stillschweigend löschen noch ungewollt neue Fahrt beginnen; bei Bedarf ausdrücklich abschließen oder bisherige Fahrt fortsetzen.
- [ ] Manueller Stopp hat Vorrang vor automatischem Start, auch bei GPS-Updates, App-Wechsel, Relaunch und Tageswechsel gemäß gewähltem Modus. Vorhandene Aufzeichnungen und GPX-/Videoverknüpfungen erhalten.
- [ ] Tests: beide Modi, Standortberechtigung, Start/Stop, Wechsel während aktiver Fahrt, Wiederherstellung, Tageswechsel, Navigation ohne Recording. iPhone-Abnahme ohne ungewollte Aufzeichnungen.

## P0 · BX-019 – AutoPause, GPS-Stillstand und Display-Wachhalten [~]

[Build 351](https://github.com/p1337/BikeXercise/actions/runs/48081205320) bestätigt Autopause- und Sampling-Regressionstests, signiertes Archiv, OTA-Verifikation und erfolgreichen Pages-Job. Geräteabnahmen T01/T02 weiterhin offen.

08.12.2026: [Build 347](https://github.com/p1337/BikeXercise/actions/runs/48062061032) erfolgreich signiert, OTA-Verifikation und Pages-Job erfolgreich; GPS-Evidenz-, AutoPause- und Display-Policy-CI-Tests bestanden. Unabhängiger Downloadabruf und Gerätetest offen. Folgekorrektur: Core Location während aktiver Aufzeichnung/AutoPause bei aktiviertem AutoPause-Regelwerk ohne Distanzfilter betreiben, bei manueller Pause, deaktivierter AutoPause oder inaktiver Fahrt den bisherigen 5-m-Filter wiederherstellen. Reaktion auch bei Einstellungswechsel. 8/8 lokale Assertions des isolierten Sampling-Regelkerns bestanden; regulären CI-Test ergänzt. Tatsächliche Fix-Frequenz und Distanzdrift auf iPhone prüfen; keine Garantie kontinuierlicher Zustellung.

08.12.2026: GPS-Evidenzfilter vor dem bestehenden AutoPauseController, 10-s-Default (explizit gespeicherte Werte erhalten), temporäre/persistente Deaktivierung und Reaktivierung im bestehenden Fahrtmenü, Textlabel und Display-Default bei aktiver Fahrt in Code integriert. Der vorbereitete identische Entscheidungsalgorithmus (53 Assertions) lokal erneut bestanden; neue und bestehende AutoPause- sowie Display-Policy-Tests im regulären CI aktiviert. Signierter Build, GPS-Drift/Distanz im Gesamtsystem, Persistenz temporärer Ausnahme bei Recovery, Display ohne laufende Aufnahme/Indoor und iPhone-Abnahme offen. Keine vollständige Fertigmeldung.

**Nutzeranforderung 08.12.2026:** Nach 10 Sekunden ohne relevante Bewegung automatisch pausieren. GPS-Ungenauigkeit berücksichtigen. Bei aktiver automatischer Pause den Fahrt-/Pause-/Stop-Knopf sichtbar mit „Autopause“ beschriften; beim Antippen direkt im bestehenden Kontextmenü temporär oder dauerhaft deaktivieren und wieder aktivieren. Display während der Fahrt standardmäßig eingeschaltet lassen, solange die Fahrt/Standortverfolgung im Vordergrund aktiv ist.

- [ ] Bestehenden AutoPauseController und RideSessionEngine verwenden. Default-Verzögerung 10 s statt 8 s für neue bzw. nicht individuell konfigurierte Einstellungen; bestehende ausdrücklich gewählte Werte erhalten bzw. Migration nachvollziehbar gestalten. Kleine GPS-Positionssprünge innerhalb der Genauigkeit nicht als Bewegung werten. Geschwindigkeit, Zeitstempel, horizontale Genauigkeit, tatsächliche Verschiebung und optional zuverlässigen Radsensor berücksichtigen; Hysterese beim Wiederanfahren, keine Pause-/Resume-Oszillation. Fehlende, alte oder ungenaue Fixes nicht mit bestätigtem Stillstand gleichsetzen.
- [ ] AutoPause bei automatischer und manueller Aufzeichnung separat steuerbar. Kontextmenü enthält „Autopause für diese Fahrt deaktivieren“, „Autopause dauerhaft deaktivieren“ und „Autopause aktivieren“. Temporäre Ausnahme endet beim Start einer neuen Fahrt, persistente Einstellung bleibt über Neustarts erhalten. Deaktivieren während AutoPause setzt die Aufzeichnung fort, sofern keine manuelle Pause/kein Stopp vorliegt. Manuelle Pause bleibt stets vorrangig.
- [ ] Fahrtsteuerung während automatisch pausierter Aufzeichnung zeigt gut lesbar „Autopause“ statt bloßem Symbol, im Hoch- und Querformat ohne Überdeckung. Übliche Stop-/Speicher-/Reset-Aktionen weiter erreichbar; manuelle Pause visuell eindeutig unterscheiden. Einstellungen synchron zum Kontextmenü.
- [ ] Bestehende RideDisplayAwakePolicy und Einstellung „Display eingeschaltet lassen“ nutzen: Default an bei aktiver Fahrt/Standortverfolgung im Vordergrund, ausdrücklich deaktivierbar. Standortverfolgung und erlaubte Hintergrundaufzeichnung nicht an Display-Wachhaltung koppeln; Idle-Timer nach Fahrtende/Verlassen des Cockpits/Hintergrund wieder freigeben. Indoor-Training analog prüfen. Keine dauerhafte systemweite Wachhaltung.
- [ ] Abnahme: Stillstand 9,9/10/10,1 s, GPS-Drift, Tunnel, schlechte Genauigkeit, veraltete Fixes, Wiederanfahren, Stop-and-go, manuelle Pause, temporäre/dauerhafte Deaktivierung und Reaktivierung, Relaunch, Bildschirm/Hintergrund, Hoch-/Querformat und Akku. Keine künstliche Strecke oder Distanz während bestätigtem Stillstand.

## P1 · BX-020 – Ghostrider pro Strecke, Outdoor und Indoor [ ]

**Nutzeranforderung 08.12.2026:** Pro Routen-Eintrag Ghostrider aktivieren und gegen eine gespeicherte Fahrt antreten. Transparenter zweiter Richtungspfeil auf der Karte, schmale Live-Vergleichsleiste links mit Zeitvorsprung/-rückstand (+/−) und Streckendifferenz in km. Sowohl im Outdoor-Cockpit als auch im Indoor-Training einschließlich GPX und Real Video. Kein neues Grunddesign.

- [ ] Abhängigkeit BX-003/BX-021: pro stabiler Strecken-ID historische Referenzfahrt oder zeitgestempeltes Training auswählen; bevorzugt letzte/beste oder konkret gewählte Fahrt als sinnvolle Auswahl anbieten. Nur tatsächliche Zeit-/Distanzdaten verwenden, fehlende Zeitdaten eindeutig kennzeichnen; keine erfundene Referenzleistung.
- [ ] Referenzprofil aus Original-GPX-Zeitstempeln bzw. Indoor-Distanz-Zeit-Messreihe ableiten, entlang derselben Streckenrichtung interpolieren. Einheitliche Zeitbasis für Referenz und aktuelle Fahrt (Fahrtzeit ohne Pausen, alternativ ausdrücklich gekennzeichneter Gesamtzeitvergleich); konsistente Vorzeichen und Einheiten. Zeitdelta am gleichen Streckenfortschritt, Distanzdelta zur gleichen verstrichenen Vergleichszeit, kein Luftlinienabstand. Hinter Referenz = +Zeit / negativer Distanzvorsprung, vor Referenz = −Zeit / positiver Distanzvorsprung; verständliche Beschriftung.
- [ ] Robuste Projektion auf Route bei GPS-Drift, Schleifen, Kreuzungen, Umwegen, Gegenrichtung, Streckenvarianten und schlechter Positionsqualität; bei fehlender Vergleichbarkeit Anzeige aussetzen statt springen. Ghost-Zeit bei gemeinsamer Pause entsprechend gewählter Zeitbasis einfrieren, Start/Ziel/Wiederaufnahme korrekt behandeln. Ghostrider beeinflusst keine echte Navigation, Trainerlast oder GPS-Aufzeichnung.
- [ ] Transparenter Pfeil mit korrekter Position/Fahrtrichtung im Outdoor-Kartenrenderer sowie Indoor-Karte/Minimap. Linke schmale Glass-Leiste mit +/− Zeit, Distanz in km, klarer Kennzeichnung „Ghostrider“, optional Fortschritt; grün/rot zusätzlich zur textlichen Kennzeichnung. Keine Verdeckung des eigenen Markers, Abbiegehinweise, Kamera oder anderer Bedienelemente; Hoch-/Querformat berücksichtigen. Aktivierung/Referenzwechsel/Deaktivierung pro Route speichern und in Fahrtsteuerung erreichbar halten.
- [ ] Tests: gleiche Fahrt = 0, schneller/langsamer, Pause/Fortsetzen, Kreuzung/Schleife, GPS-Lücke, abweichende Route, keine Zeitstempel, Referenzende, Demo und Trainer ohne GPS, Video-Training. Vergleich mit bekannten Zeit-/Distanzwerten; echte iPhone-Outdoor- und D100-Indoor-Abnahme. Kein zusätzlicher GPX-Track für Indoor- oder Ghostrider.

## P1 · BX-021 – Streckenstammdaten, wiederholte Fahrten, Trainingshistorie und nachträgliche Anreicherung [~]

**Nutzeranforderung 08.12.2026:** Eine Strecke als dauerhafter Stammdatensatz, unter der alle zugehörigen Outdoor-Fahrten, Indoor-/Video-Trainings, Zeitpunkte, Messdaten und Videos gesammelt werden. Maximal mögliche nachträgliche Datenanreicherung und spätere Auswertung, auch historische Wetterdaten zum tatsächlichen Ort und Fahrtzeitpunkt. Keine erneute GPS-Geometrie beim Indoor-Training. Gemeinsame Fahrtenliste aus Apple Health, GPX, gespeicherten Routen, eigenen Outdoor- und Videoaufzeichnungen; Quellen oben rechts kennzeichnen, große Karten, Glass-Bubble um gesamte Karte, bestehende App-Navigation und Grunddesign unverändert.

- [~] Codevorstand: lokale SQLite-Fahrtenbibliothek und Health-UUID-Import in Commit 9142463 / Build 340; Trainingstabelle, Streckenzuordnung und Historie in Commit 4912e2e / Build 341. Kompilierung, Migration, tatsächliche Datenpersistenz, Gruppierung und Hardwareabnahme separat prüfen. Alte Dateien und Videos erhalten. Keine bereits nachgewiesene Fertigstellung behaupten.
- [ ] Health-Synchronisierung speichert freigegebene Radfahrten samt GPS, verfügbaren Höhen-/Zeit-/Sensorwerten dauerhaft lokal, UUID-basierte idempotente Updates; ohne erneute Health-Verbindung sichtbar. Fehlende Daten später ergänzen, nicht mit Null oder Schätzwerten überschreiben. Health-Sensorzeitreihen ergänzen. Datenschutz/Schutz der lokalen Daten, keine Cloud-Übertragung von Gesundheitsdaten.
- [ ] Stabile Routen-ID, Originalgeometrie unverändert, Outdoor-Instanzen mit vollständigen Originaltracks, Datum/Uhrzeit, Distanz, Dauer, Pausen, Geschwindigkeiten, Höhe/Steigung, verfügbaren Puls-/Leistungs-/Kadenz-/Energie-/Temperatur-/E-Bike-Werten, Fahrradprofil, Videoverknüpfungen und Zeitankern. Wiederholte Fahrten anhand konservativer Geometrie-/Richtungs-/Start-/Zielprüfung gruppieren; manuell zusammenführen/trennen und nachträglich zuordnen. Kein Datenverlust, keine automatische Zusammenführung unklarer Varianten.
- [ ] Indoor-Training pro Route mit eigener ID, Datum, Dauer, Distanz, Modus, Abschlussstatus, Messreihen und Kennzahlen; Trainingsplan ohne Route separat im gleichen Datenbestand. Keine simulierte GPS-Geometrie, Demomodus nicht als reale Leistung zählen. Abbruch/Wiederherstellung, Checkpoints, keine Doppelzählung; Gesamtanzahl, getrennte Outdoor-/Indoor-Zähler, Anzahl erfolgreich nachgefahren und Datum jeder Einheit. 
- [ ] Historisches Wetter nach Nutzerfreigabe und Providerprüfung: aus Startzeit/Ort und bei langen Fahrten ggf. mehreren Streckenabschnitten, Temperatur, Windgeschwindigkeit/-richtung, Niederschlag und Wetterzustand; Einheiten, Zeitzone, Quelle, Datenauflösung und Kennzeichnung historischer Modell-/Messdaten speichern. Minimal nötige Orts-/Zeitdaten, keine Übermittlung von Gesundheitswerten oder kompletter GPS-Historie. Kosten/kommerzielle Nutzungsbedingungen prüfen, keine kostenpflichtige Schnittstelle ohne Freigabe. Offline-Cache und spätere Wiederholungsversuche; fehlendes Wetter nicht erfinden.
- [ ] Nachträgliche Anreicherung alter und neuer Fahrten: Health-Messreihen, echte Höheninformationen, Kamera-/Videodateien, Wetter und andere autorisierte Datenquellen. Herkunft, Zeitbezug und Qualität dokumentieren; Originaldaten unverändert, manuelle Korrektur nachvollziehbar. Auswertungen pro Strecke/Fahrrad/Zeitraum: Trainingshäufigkeit, Bestzeit, Trend, Ø/Max Tempo, Watt, Puls, Kadenz, Höhenmeter, Wettervergleich, Fortschritt; Indoor/Outdoor nicht unkritisch vermischen.
- [ ] Tests: alter Datenbestand, Migration/Neustart/Offline, doppelter Health-Import, identische/ähnliche/umgekehrte Strecken, mehrere Videos, nachträglich verfügbare Daten, fehlende Werte, abgebrochenes Training, Demo, Zähler, keine neue Indoor-GPX-Datei, Wetter-Zeit-/Zeitzonen-/Fehlerfälle und Berechtigungen. Signierter Build und echte Geräteabnahme.

## P0 · BX-022 – Persönliches Fahrerprofil und Systemgewicht [~]

08.12.2026 17:35: Massenauflösung im bestehenden Fahrerprofil und gemeinsamen Indoor-Startpfad ergänzt: fehlendes Radgewicht bei gültiger Fahrermasse mit ausdrücklich gekennzeichneter 10-kg-Modellannahme, echtes Radgewicht hat Vorrang, ungültige Profile fallen auf Modellgewicht zurück. Keine Änderung gespeicherter Profile. Isolierter Swift-Test mit unverändertem RiderProfile-Auszug 14/14; fünf Regressionen im bestehenden BikeProfileSelfTest ergänzt. [Commit 5234b55](https://github.com/p1337/BikeXercise/commit/5234b550cb2c9caf737e1e7000c99898cef22dab), [Build 358](https://github.com/p1337/BikeXercise/actions/runs/48108118651): Profiltests, signiertes Archiv, OTA-Verifikation und Pages-Deployment erfolgreich; unabhängiger Abruf und Gerätetest T02 noch offen.


08.12.2026: Commit [6084013](https://github.com/p1337/BikeXercise/commit/60840130b015d302fc3d50d9151cacea2c2ec102), [Build 356](https://github.com/p1337/BikeXercise/actions/runs/48093691463) einschließlich Profil-Selftest, signiertem Archiv, OTA-Verifikation und Pages-Job erfolgreich. Zwei Backlog-Einträge konsolidiert, Anforderungen erhalten. Abweichung: bei bekanntem Fahrergewicht und fehlendem Fahrradgewicht nutzt der ausgelieferte Code bisher das gesamte Modellgewicht, nicht die ausdrücklich gewünschte markierte 10-kg-Annahme für das Rad. Lokaler Korrekturkern (12/12 Swift-Assertions mit extrahiertem Profilvertrag) vorbereitet; Integration, vollständiger Profiltest und Geräteabnahme offen.

**Anforderung Robert:** Eigenständiges lokal gespeichertes Fahrerprofil neben Fahrradprofil, nachträglich editierbar. Name, Körpergewicht kg, Größe cm, optional Geburtsjahr, FTP, Ruhe-/Maximalpuls und Gepäckgewicht; Werte nicht aus Nutzerkontext übernehmen oder erfinden. Fahrergewicht + tatsächlich ausgewähltes Fahrradgewicht + Gepäck für alle Indoor-Modi verwenden; bei unbekanntem Fahrradgewicht ausdrücklich angenommene 10 kg, ohne Fahrergewicht bisherigen Systemgewicht-Fallback beibehalten. Körpergröße nicht direkt als gemessene CdA interpretieren. Einstellungen mit klarer Eingabevalidierung, Abbruch, Neustart, Profilwechsel beim Fahrrad, keine automatische HealthKit-Freigabe/Cloud. Abnahme: Profil speichern/ändern, fehlende Werte, Dezimaltrennzeichen, tatsächliche Masse, bestehende Bike-Profile unverändert, Physiktests und iPhone-Build. FTP/Puls als optionale Profildaten, Integration in Trainingszonen separat prüfen.


Code-Teilstand: unabhängiges lokal atomar gespeichertes Fahrerprofil, Editor in Einstellungen → Fahrrad/Aufzeichnung → Fahrerprofil, optionale Trainingsdaten, Gesamtmasse aus Fahrer/Fahrrad/Ausrüstung beim Indoor-Start; Fallback auf bisherigen Modellwert bei unvollständigen Angaben. Persistenz-/Validierungs-/Massentests ergänzt. CI und Geräteabnahme offen.

**Robert 08.12.2026:** Eigenständiges, lokal gespeichertes Fahrerprofil analog Fahrradprofil, in Einstellungen erreichbar und nachträglich editierbar. Name, Gewicht kg, Größe cm, optional Geburtsjahr, FTP W, Ruhe-/Maximalpuls und Ausrüstung/Gepäck kg; keine Pflicht zu Gesundheitsdaten, keine erfundenen Standardwerte als persönliche Daten. Validierung, Abbruch, Relaunch und bestehende Profile erhalten. Bei Indoor-Start Gesamtmasse aus Fahrer + aktivem Fahrrad + Ausrüstung übernehmen, falls vollständig; sonst ausdrücklich gekennzeichneter bisheriger Modellwert, keine stillschweigende Doppelsumme. Profile getrennt halten, keine Cloud/Health-Freigabe voraussetzen. Tests für ungültige Werte, fehlende Felder, Speicherung und Masse, iPhone-Abnahme. Mehrere Fahrerprofile/Foto und historische Gewichtsentwicklung optional nach Basisumfang prüfen.

## P0 · BX-005 – Wattbasierte Fahrphysik [~]

Analyse: kein 46-km/h-Limit im Physikkern (100 km/h Sicherheitsgrenze). Unabhängige numerische Lösung für Default 90 kg, Crr .006, CdA .40, Wirkungsgrad .96, Ebene: 500 W → 42,98 km/h, 750 W → 49,76 km/h, 1000 W → 55,11 km/h. Hochlast- und Gefälle-Regression im Swift-Selftest ergänzt; CI/realer Sensorvergleich offen. Keine künstliche Beschleunigung.

**P0 Reklamation Robert:** Geschwindigkeit steigt nicht über 46 km/h. Kein künstliches 46-km/h-Limit; physikalisches Gleichgewicht anhand Watt, Steigung, Masse, Crr und CdA nachweisen. 500/750/1000 W und Gefälle testen; Modellparameter und maximale Geschwindigkeit unterscheiden, keine erfundenen Sensorwatt oder künstlichen Geschwindigkeitsmultiplikator. Bei unveränderter Leistung ist Gleichgewicht normal, bei höherer Leistung muss neues Gleichgewicht erreicht werden.

Code-Teilstand: zentrale 64-pt Demo-Watt-Einblendung, 750 ms Haltezeit + 250 ms Fade, erneuerbarer Task, Touch-/Controller-/VoiceOver-Wattaktionen mit gemeinsamem Haptikpfad; Wischschritte mit Einblendung. SwiftUI-Build und Geräteabnahme noch offen.

**P0 Nutzeranforderung 08.12.2026:** Vollständige Watt-Physik in freier Fahrt, GPX und Video, inklusive Anfahren und Steigung. Hase/Schildkröte ±25 W im Demo-Modus, Wischgeste ebenfalls. Bei jedem Tastendruck unmittelbares Haptikfeedback (keine doppelte Vibration); große zentrale Watt-Einblendung ohne Layoutverschiebung, 750 ms sichtbar, dann innerhalb 250 ms ausblenden; schnelle Folgeeingaben erneuern den Timer, keine Interaktionsblockade. Controller, Touch und VoiceOver konsistent. Gemessene Watt nicht künstlich ändern. Abnahme 0/100/250 W bei 0/+5/-5 %, mehrere schnelle Eingaben und Randwerte, iPhone/D100.

**Nutzerreklamation 08.12.2026 15:03 – P0 Sofortkorrektur:** Screenshot zeigt 0 km/h, „Watt – Sensor fehlt“, fehlenden Hasen und fehlende Schildkröte. Ohne frische Leistung beim Start automatisch klar gekennzeichnete manuelle Demo-Wattsteuerung anbieten/aktivieren; Hase/Schildkröte immer sichtbar in freier Fahrt, GPX und Video, jeder Druck ±25 W. Bei bewusstem Wechsel während einer echten Fahrt Demo nicht als echtes Training speichern; Rückkehr zur Sensormessung ausdrücklich anbieten. Keine Umdeutung fehlender Messung als gemessene Leistung. UI-Abnahme: Start ohne Sensor, Gas geben, sichtbare Watt und zunehmende virtuelle Distanz, Controller und Touch; echte Sensorfahrt unverfälscht.

[Build 346](https://github.com/p1337/BikeXercise/actions/runs/48056786901) bestätigt den Test der wattbasierten Beschleunigung/des Ausrollens, signiertes Archiv, OTA-Verifikation und Pages-Job. Teilimplementierung auf 4a3912b; vollständige Modellanforderungen, echte Sensorwerte und D100-Abnahme bleiben zu prüfen.

**Erneute Nutzerreklamation 08.12.2026, 13:03:** Beschleunigung über Watt funktioniert weder in Freie Fahrt noch in GPX-Streckenfahrt. Codeprüfung Build 345: `demoSpeed` und `trainerSpeedFactor` steuern weiterhin direkt km/h, kein Leistungsgeschwindigkeitsmodell. Sofortige Implementierungspriorität: gemeinsame SI-Physik für alle Indoor-Modi einschließlich Real Video, Demo-Watt +/- und Wischgeste (0 W zulässig), tatsächliche frische Trainer-/Leistungsmessung ohne künstlichen Tempo-Multiplikator, kontinuierliche Beschleunigung/Abbremsung und sichtbares Wattfeld. Steigung aus tatsächlich vorhandenen Höhenwerten, sonst gekennzeichneter Ebenen-Fallback; keine erfundene Höhenmessung. Vergleichstest für 100/250 W in freier und geführter Fahrt, Pause/Ausrollen, Controller und Gerätetest. Keine Fertigmeldung nur aufgrund eines grünen Builds.

- [ ] ROUVY, Incyclist, Bluetooth SIG FTMS und D100-Herstellerangaben recherchieren und mit Quellen/Datum dokumentieren; eigene Modellannahmen von belegten Funktionen trennen.
- [ ] Testbarer SI-Physikkern mit Antriebsleistung/Wirkungsgrad, Hangabtrieb, Roll- und Luftwiderstand, Fahrer-/Radmasse, optionalem Wind, kinetischer Energie und stabiler numerischer Integration aus dem Stand. Keine negativen Geschwindigkeiten, Divisionsfehler oder Zeitsprünge.
- [ ] Tatsächlich gemessene Watt treiben virtuelle Geschwindigkeit an; Frische der Sensorwerte prüfen, fehlende Leistung nicht als gemessene 0 W oder Demo tarnen. Definierter gekennzeichneter Fallback.
- [ ] Schildkröte/Hase ändern im Demo-Modus Watt statt km/h. 0 W möglich; bergab rollen/beschleunigen ohne Pedalieren, Ebene ausrollen, bergauf langsamer werden. Pause stoppt Simulation. Video und virtuelle Distanz nutzen dieselbe Geschwindigkeit.
- [ ] Fahrer-/Radgewicht, Crr/CdA und Wirkungsgrad konfigurierbar; dokumentierte Defaults, keine unbestätigten persönlichen Werte. Rechner für erforderliche Leistung/Gleichgewichtstempo mit unabhängigen Referenzwerten.
- [ ] Tests 0/100/250 W, 0/+5/-5 %, Anfahren, Ausrollen, Gefälle bei 0 W, Pause/Relaunch, fehlende Sensorwerte und Geschwindigkeitsgrenze; reale D100-Abnahme.

## P0 · BX-006 – Höhenprofil und geglättete FTMS-Steuerung [~]

08.12.2026 19:05 – GPX-Höhenlücken: `IndoorGradeProfile.Observation` übernimmt fehlende/ungültige Höhen ausdrücklich als Abschnittstrennung statt sie vor der Regression zu entfernen. `IndoorWorldView` nutzt diese Beobachtungen, verwirft widersprüchliche Höhen derselben gerundeten Koordinate konservativ und leert bei neuer freier Route alte Höhen. Isolierter Swift-Kern mit bestehender Regressionsfunktion lokal 13/13 Assertions bestanden; 13 Regressionen in regulären IndoorPowerPhysicsSelfTest aufgenommen. CI und Geräteabnahme noch offen (T03); keine Trainerlast aktiviert. Valhalla-Höhen und revisionsgebundene Leg-Abbildung bleiben nächster Schritt. Koordinatenbasierte GPX-Zuordnung bleibt eine Einschränkung; bei widersprüchlichen Wiederholungen wird Höhe nicht erfunden.

08.12.2026 18:55 – [Build 359](https://github.com/p1337/BikeXercise/actions/runs/48121299019) inzwischen vollständig erfolgreich: FTMS-Selftest, signiertes Archiv, IPA-Export, Signatur-/OTA-Prüfung und Pages-Job bestätigt. Reale Abnahme und Timeout-Wiederverbindung/Workout-Abschluss bleiben offen; keine automatische Laststeuerung freigeben. Während des parallelen Build 361 lokal `RouteElevationProfile` mit 41/41 Swift-Assertions geprüft: Endpunkt auf tatsächlicher Leg-Länge, falsche Stichprobenzahl/ungültige Werte abweisen, explizite null-Höhen nicht überbrücken, gültiges zusammenhängendes Glättungsfenster, alte Revisionen abweisen. Kein App-Commit dieses Kerns, keine iOS-Integration. Codebefund: `IndoorGradeProfile` entfernt fehlende Werte und kann eine explizite 30-m-Lücke zwischen zwei gültigen Werten bei genau 60 m Abstand überbrücken; `physicsElevations` ist koordinatenbasiert statt revisionsgebunden. Nächster Schritt: optionale Valhalla-Höhenanforderung für bestätigte Zielroute, legweise Abbildung auf tatsächliche Streckenindizes, gültiges zusammenhängendes Fenster an bestehende robuste Glättung (Steigung als Verhältnis, nicht Prozent) übergeben und bei Geometriewechsel verwerfen. Keine Änderung der Laststeuerung. Lokale Dateien: Arbeitsstand 1855 (Swift-Kern und Selftest). Referenz: https://valhalla.github.io/valhalla/api/route/api-reference/.


**Nächster ausführbarer Teil: Höhenprofil zunächst in der App, ohne Trainerlast.** Der in BikeXercise konfigurierte Valhalla-Demo-Host lieferte am 08.12.2026 auf einer kleinen öffentlichen Teststrecke in Stuttgart für beide Legs korrekte `elevation`-Felder mit `elevation_interval: 30` (30/32 Werte in Metern; auch `/height` lieferte 26 Distanz-/Höhenpaare). Das ist bestätigte Quellenkompatibilität, keine App-Integration. Für geführte Strecken im vorhandenen Request die Höhen optional anfordern, je Leg nach Distanz entlang der Route lesen (Endwert am tatsächlichen Leg-Ende statt `index × Intervall`), an Route-Revision binden. Fehlende Werte nicht überbrücken oder als Ebene behaupten; keine alten Antworten nach Routenwechsel. Bei freier Fahrt später nur den bestätigten vorausliegenden Abschnitt abfragen, nicht jeden Frame. Regression: 0/30/60/90/120/150 m, Höhen 100/101,5/103/null/106/107,5 m → 5 % bei 15/45/135 m, unbekannt bei 75/105 m; eine alte Antwort für Route 1 bleibt bei Route 2 wirkungslos. GPX-Originale und gemessene Watt unverändert. Kein Geländemodell als verifizierte Brücken-/Tunnelhöhe ausgeben, physische Laststeuerung getrennt bis zur sicheren Stopp-Abnahme. [Valhalla-Vertrag](https://valhalla.github.io/valhalla/api/route/api-reference/#route-request).

08.12.2026 18:36: [Commit 3036711](https://github.com/p1337/BikeXercise/commit/3036711ba91b57b6165aa320baa069d3762230ea), [Build 359](https://github.com/p1337/BikeXercise/actions/runs/48121299019): Stop-Priorisierung in SensorHub und Trainer-UI integriert; Stop während laufender Prozedur vorgemerkt, weitere Lastbefehle gesperrt; nächste Prozedur erst nach Write-ACK und passender FTMS-Indikation. Timeout/Schreibfehler mit eindeutigem Prozedur-Token, Quarantäne bis zur Trennung und ausdrücklicher manueller Bestätigung; kein automatischer Wiederanlauf. Isolierter Zustandskern 31/31 lokale Assertions einschließlich erneutem explizitem Stopp nach Bestätigung; CI-Swift-Syntax und regulärer FTMS-Codec-/Stop-Gate-Selftest bestanden; signierte Archivierung läuft, iPhone/BLE-Integration nicht abgenommen. Automatische Laststeuerung bleibt unverändert nicht aktiviert. Bluetooth-Stopp ist kein physischer Not-Stopp.

Offene Folgekorrekturen (Quellcode-Review 08.12.2026): (1) Nach Timeout bei vorher laufendem Trainer kann removeSensorAssignment den zum Wiederverbinden notwendigen Trennvorgang blockieren. Separaten ausdrücklichen Wiederverbindungsweg nach manuellem Stopp anbieten, ohne Sensorzuordnung zu löschen; tatsächliche neue Verbindung und aktive Control-Point-Indikationen vor Freigabe prüfen. (2) IndoorWorkoutView überspringt Pause bei laufendem Befehl und markiert ERG-Schritte auch nach nicht akzeptiertem Senden als angewandt; Abschluss/Abbruch/Pause und Schrittabnahme mit tatsächlicher Prozedurbestätigung und Trainerzuordnung verbinden, keine unbeabsichtigte Steuerung fremder Sitzungen. Bis Korrektur/Tests HIST/T05, BX-006/T01/T02 und reale Workout-Lasttests gesperrt. (3) Vollständige Callback-Integrationstests (beide ACK-Reihenfolgen, falsche/verspätete Antworten, Gerätewechsel) ergänzen. Keine weitere CI während Build 359.

Lokaler unabhängiger Fortschritt FTMS-Rampenplaner: explizite Neutral-Rampe bei fehlender Höhe, keine Darstellung als gemessene 0 %; unterhalb normaler Hysterese Neutralwert erreichen, 0,10-Grenzwert gegen Rundungsfehler abgesichert. 28/28 lokale Swift-Assertions bestanden nach aufgedecktem/behobenem Floating-Point-Grenzfall bei 5,9→6,0 %. Unbekannte Trainergrenzen sperren automatische Laststeuerung; D100 0…6 % konservative Anwendungspolitik (0 % Untergrenze Annahme). Nur bestätigte Ausgangswerte, kein automatisch gestarteter Trainer. Quelltext und Tests im lokalen Arbeitsstand 1836, noch nicht in App integriert.

08.12.2026 17:35 – Lokaler Sicherheitsentwurf für priorisierte Stop-Anforderung: laufendes FTMS-Verfahren nicht parallel überschreiben (Bluetooth FTMS 4.16.3, Procedure Already In Progress); Lastbefehle sofort sperren, Stopp-Anforderung merken, nach passender Bestätigung des laufenden Verfahrens priorisiert senden; fehlende Bestätigung, Kontrollverlust oder Transportfehler als unbestätigt mit manueller Stoppaufforderung behandeln. Stop/Pause teilen Opcode 0x08; alte Antworten dürfen nicht als Stopp-Bestätigung gelten. Expliziter neuer Start erst nach bestätigtem Stopp und freiem Control Point. Isolierter Zustandskern lokal 25/25 Assertions (noch nicht integriert). Kein garantierter Hardware-Not-Stopp über Bluetooth, keine automatische Laststeuerung aktiviert. HIST/T05 und BX-006/T01 für Last-/Stopptests gesperrt, bis Integration, CI und geeignete sichere Testbedingungen vorliegen. Nächster Schritt: SensorHub-Callbacks, Geräte-/Verbindungsgeneration, Schreibfehler und Timeout mit Zustandskern verknüpfen, UI-Warnung, Freigabe und Hardwaretest. Quelle: https://www.bluetooth.com/specifications/specs/fitness-machine-service-1-0-1/ .

08.12.2026: [Build 356](https://github.com/p1337/BikeXercise/actions/runs/48093691463) mit erfolgreichem Physik-/Höhenglättungstest und signiertem Release; FTMS-Codec-Selftest in diesem Release übersprungen. Codebefund: IndoorWorldView nutzt routeGrade für Physik, sendet daraus aber keine FTMS-SIM-Last. SensorHub verwirft bei laufendem Befehl auch einen Not-Stopp; vor automatischer Laststeuerung muss Stopp priorisiert, bestätigt und bei fehlender Bestätigung eine sichere manuelle Handlung angezeigt werden. Lokal isolierter FTMS-Rampenplaner mit 26/26 Swift-Assertions getestet: bestätigter Ausgangswert, mindestens 1 s zwischen Befehlen, 0,5 Prozentpunkte je Schritt, keine parallelen Kommandos, gerätespezifische explizite Grenzen, keine automatische Freigabe/Start, kein ERG. D100 konservative Untergrenze 0 % als Modellannahme (keine Herstellerangabe zum FTMS-Bereich), +6 % Herstellerangabe. Keine Hardwaresteuerung durch diesen Entwurf; Integration und reale Hardwaretests offen.

Code-Teilstand: distanzbasierte robuste Median-Paarsteigungsregression (60 m, gleichmäßig 5-m-Abtastung, Fortschritt inklusive carry, keine Interpolation über Höhenlücken >60 m) ersetzt Zweipunktdifferenz in gemeinsamer Indoor-Physik. Rohdaten bleiben unverändert. Tests für Rauschen, Ausreißer, unregelmäßige Abstände, Lücken, Übergänge und 25%-Steigung in bestehendem Physik-Selftest ergänzt; CI/Hardware noch offen. Verfügbare GPX-Höhen werden genutzt; freie Fahrt benötigt noch eine echte Höhenquelle und FTMS-Integration bleibt offen.

**Präzisierung Robert 08.12.2026 (P0):** Glättung meint räumliche Mittelung gegen GPS-Höhenschwankungen, nicht bloß eine zeitliche Verzögerung der Trainerlast. Robuste lokale Steigungsregression über 60 m (initiale Fensterannahme), Ausreißerresistenz, gleichmäßige Distanzgewichtung bei unregelmäßiger Abtastung, kontinuierlicher Fortschritt inklusive carry, fehlende Höhen nicht erfinden; Rohdaten unverändert. Reale Anstiege/Gefälle erhalten. Gemeinsame geglättete Steigung für Wattphysik und FTMS; keine globale D100-Kappung: bekannte gerätespezifische Grenzen separat anwenden, unbekannte Fähigkeiten nicht erfinden. Regressionen 6 % mit Rauschen, Einzel-Ausreißer, Ebene/Anstieg/Gefälle, Lücken, unterschiedliche Punktabstände und Trainergrenzen; Gerätetest offen.

**P0 Nutzeranforderung 08.12.2026:** State-of-the-art geglättete Laststeuerung in allen Indoor-Streckenmodi. Tatsächliche Höhenprofile entlang der Strecke (auch freie Fahrt), räumliche Glättung, kontinuierliche Steigungsinterpolation und zeitliche Rampe; echte Steigung treibt Physik, separate begrenzte FTMS-SIM-Steigung treibt Widerstand. D100 laut Decathlon bis 6 %/600 W; negative Steigung kann keine Motorunterstützung erzeugen. Reality-Level optional, Default 100 %, keine künstliche Veränderung gemessener Watt. Nur bestätigte Fähigkeiten und Kommandos, Pause/Stop/Verlust sicher. ROUVY Referenz: https://support.rouvy.com/hc/de/articles/360018681117 ; D100: https://www.decathlon.de/p/rollentrainer-d100-interaktiv-mit-zwift-cog-und-click/_/R-p-355194 . Abnahme: 0→5→0→−5 %, +10 % virtuelle Steigung bei max. +6 % D100, verzögerte/abgelehnte Befehle, keine Lastsprünge; reale Hardware erforderlich.

- [ ] GPX-, Health-, Video- und freie Routen mit geeigneten Höhenquellen an Streckendistanz koppeln; fehlende Höhen markieren, keine erfundenen Höhen aus 3D-Karte.
- [ ] Robustes räumliches Höhen-Smoothing (Startwert 40–80 m), Ausreißer/Lücken behandeln, kontinuierlich interpolieren und bei Routewechsel neu ausrichten. Rohdaten bewahren.
- [ ] Zeitliche Rampe (Startwert 0,5 Prozentpunkte/s), ca. 1 Hz bestätigte FTMS-Kommandos mit Hysterese; Streckensteigung und angewandte Trainersteigung getrennt anzeigen.
- [ ] FTMS Capability/Control/Start/Resume, SIM-Opcode 0x11 mit korrekten Einheiten; keine parallelen unbestätigten Befehle, kein ERG für freie Strecken. Geprüfter Fallback bei fehlender SIM-Fähigkeit.
- [ ] D100-Grenzen verifizieren (Herstellerangaben bis 6 % und 600 W unter definierten Bedingungen), Gerätelimits/Reality-Level auf Last anwenden; kein motorisierter Antrieb voraussetzen.
- [ ] Sichere Beendigung bei Pause/Stop/Ziel/Verbindungsverlust/App-Wechsel, Not-Stopp priorisieren. Tests verrauschte Höhen, +8→-5 %, fehlende Höhen, abgelehnte/verspätete FTMS-Antworten, Pause/Stop; realer Lastwechseltest ohne fühlbare Sprünge.

## P1 · BX-007 – Indoor-Datenfelder [ ]

- [ ] Oben Tempo und Watt gemeinsam anzeigen, zusätzlich Steigung in % und Distanz. Demo-Watt kennzeichnen, gemessene Watt separat.
- [ ] Dauerhaft konfigurierbare Datenfelder Leistung, Steigung, Trainer-Sollsteigung, Puls, Kadenz, Höhenprofil, Distanz, Trainerstatus; fehlende Werte als „–“. Im Trainerbetrieb ein-/ausblendbar, Demo übersichtlich.
- [ ] Minimap maximal halbe Breite, transparent, echte OSM-Wege und mehrere Abzweige, keine verdeckte Positionsmarke. Displaytests mit/ohne Trainer, Demo und fehlenden Sensorwerten.

## P1 · BX-008 – Store, Branding und Release [~]

- [x] Repo umbenannt, Store https://p1337.github.io/BikeXercise/. Build 311 mit korrigiertem Manifest und unveränderter signierter IPA erneut veröffentlicht: [Deployment](https://github.com/p1337/BikeXercise/actions/runs/47689281291). Straßen-X und statischer Installationslink.
- [ ] Jeden veröffentlichten Build über release.json, Manifest, HTTPS-IPA, Version, Signatur und Pages prüfen. Alte sichtbare Namen/Links aufräumen, interne Pfade/Bundle-ID und bestehende Nutzerdaten erhalten.
- [ ] Regressionstest automatische DJI-WLAN-Verbindung, Wiederverbindung, 16:9, Bilddrehung, Drag-and-Drop und gekoppelte Videoaufnahme. Signaturberechtigungen unverändert, Node-24-Workflow beibehalten. Reale Geräteabnahme bleibt offen.


## P0 · BX-016 – Beta-Webstore im iOS-App-Store-Stil [~]

Code-Teilstand: 30-s OTA-Aktivitätsanzeige, sessionStorage-/Safari-Rückkehr, Mehrfachtap-Sperre, unbekannter Status danach; echte itms-services-URL bleibt unverändert. Root-Fallback ohne gültige OTA-URL startet keine Anzeige. Publisher-Validierung angepasst. CI/Deployment und Safari-Abnahme offen.

**P0 Nutzeranforderung 08.12.2026:** Nach gültiger OTA-Übergabe mindestens 30 Sekunden kreisförmige Aktivitätsanzeige mit „Wird installiert …“ und klarer Kennzeichnung „Installation an iOS übergeben“; kein erfundener Fortschritt, kein automatisch behaupteter Erfolg. Nach Ablauf zurück zu unbekanntem Installationsstatus/Installieren-Aktualisieren, sofern keine echte Bestätigung. Schnelle Mehrfachtaps verhindern, bei Safari-Rückkehr Mindestzeit anhand Startzeit wahren, Fehler vor Übergabe sofort anzeigen. Beide Store-HTML-Dateien und CI/Pages prüfen.

[Build 346](https://github.com/p1337/BikeXercise/actions/runs/48056786901) hat Code auf 4a3912b signiert und den Pages-Job abgeschlossen; unabhängiger Abruf, Darstellung und tatsächliche Installationszustände am iPhone bleiben offen.

**Erneute Nutzerreklamation 08.12.2026, 13:03:** Die Seite soll wie die Produktdetailseite einer App im iOS App Store aussehen, nicht wie eine mittig platzierte Landingpage. Installieren/Aktualisieren oben direkt beim Icon/Titel, blau und sofort erreichbar. App-Icon, Titel, Beta/Entwicklerinfo, Versions-/Builddaten, echte vorhandene Screenshots, Beschreibung und Versionsinformationen darunter. Keine erfundenen Bewertungen/Installationszustände, kein Apple-Logo oder Behauptung eines offiziellen App Stores. Beide vorhandenen HTML-Dateien und der tatsächliche Pages-Release konsistent aktualisieren; bisherige geprüfte OTA-Pipeline erhalten. Veröffentlichung und tatsächlich abrufbare Seite prüfen.

**Anforderung (08.12.2026):** Bestehende Beta-Downloadseite unter https://p1337.github.io/BikeXercise/ als native iOS-App-Store-ähnliche Produktkarte gestalten, mit eigenem BikeXercise-Branding und eindeutiger Kennzeichnung als unabhängiger Beta-Store (kein offizieller Apple App Store). App-Icon, Titel, Beta-Hinweis, Version/Build, Beschreibung und vorhandene echte Screenshots; helle/dunkle Darstellung, iPhone-Layout. Kostenlos, keine Kaufabfrage.

- [ ] Zentraler blauer Aktionsknopf mit Zuständen „Laden“, „Wird installiert …“ bzw. „Installation gestartet“, „Aktualisieren“, „Öffnen“; kreisförmige Aktivitätsanzeige während der Übergabe an iOS, keine erfundenen Prozentwerte oder Erfolgsanzeigen. Aktuell verfügbare Version aus release.json, nicht aus fest eingetragenem Build.
- [ ] Installierte Version nur bei verifizierbarem Rückkanal aus nativer App oder ausdrücklicher Nutzerbestätigung nutzen; bestätigte ältere Version → Aktualisieren, bestätigte aktuelle Version → Öffnen, unbekannter Zustand → exakt „Installieren / Aktualisieren“ als gemeinsamer Hauptbutton (verbindlicher Nutzerwunsch, keine separate Auswahl). Safari/OTA kann installierte App, Build und Installationsfortschritt nicht zuverlässig direkt abfragen; Klick/LocalStorage allein ist kein Installationsnachweis. Falls kein Rückkanal, Update-Option dennoch klar anbieten und nach Übergabe verständlich auf iOS-Homescreen verweisen.
- [ ] Bestehendes signiertes OTA-Manifest, Bundle-ID, IPA, Store-URL und lokale App-Daten erhalten. Native App-Öffnung nur über tatsächlich unterstützten Link. Beide HTML-Templates und Release-Erzeugung konsistent halten; keine Duplikate, keine Änderung an Signierung oder Apple-Konto.
- [ ] Tests: Erstinstallation, Abbruch/Fehler, erneuter Besuch, neuer Build, Update ohne Datenverlust, aktuelle Version, unbekannter Status, Safari/iOS-Homescreen, Dark Mode, Desktop-Fallback. Veröffentlichten Pages-Build und echtes iPhone-Verhalten getrennt nachweisen. Keine Fertigmeldung ohne Deployment und Geräteabnahme.


## P1 · BX-017 – Beta-Einladungen ohne manuelle UDID-/Signaturarbeit [ ]

**Anforderung (08.12.2026):** Administrator kann pro Tester eine einmalig nutzbare Einladung erstellen/verschicken oder Tester gezielt hinzufügen. Tester akzeptiert auf dem iPhone und erhält kostenlos Beta-Zugriff, ohne UDID/Zertifikate manuell auszulesen oder zu übermitteln. Keine wiederkehrende manuelle Zertifikatserstellung durch Robert. Bestehender OTA-Store bleibt bis erfolgreicher Abnahme unverändert.

- [ ] TestFlight bevorzugt evaluieren: externe Tester via individueller E-Mail oder separate Gruppe mit öffentlichem Link und Testerlimit 1; nach erfolgreicher Aufnahme Link deaktivieren, dauerhafte Wiederverwendung nach Entfernen eines Testers ausschließen. Linklimit ist nicht selbst ein kryptografischer Einmal-Token. Tester muss Einladung/Installation in TestFlight bestätigen; keine lautlose Installation versprechen. Apple Beta Review, 90-Tage-Buildgültigkeit, bestehende Bundle-ID, Entitlements und CI-Upload prüfen. Quellen: https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers und https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/ .
- [ ] Alternativ Ad-hoc mit autorisiertem automatisiertem Geräte-/Provisioning-Profil-Workflow evaluieren: bestehendes gültiges Distribution-Zertifikat wiederverwenden; bei neuen Geräten neues Profil und neu signierte IPA notwendig; UDID weiterhin erforderlich und ohne Nutzerzustimmung aus Safari nicht verfügbar. Keine privaten APIs, keine öffentlichen UDIDs/Secrets, keine Signaturumgehung. https://developer.apple.com/help/account/provisioning-profiles/create-an-ad-hoc-provisioning-profile .
- [ ] Falls eigener Einladungsdienst erforderlich: kryptografisch zufälliger kurzlebiger Einmal-Token, nur Hash serverseitig speichern, atomare Einlösung, Authentifizierung des Administrators, Widerruf/Rate-Limit; Link-Vorschau/GET verbraucht Token nicht. Statische GitHub Pages allein reicht nicht für sichere Einlösung. Keine zusätzlichen kostenpflichtigen Dienste ohne Freigabe.
- [ ] BX-015 kostenlose Premium-Aktivierung für bestätigte Beta-Berechtigung erhalten; keine echten Käufe. BX-016 Store-UX und vorhandene OTA-Installation erhalten. Vor Änderung der Distribution bzw. Einreichung notwendige Apple-Zugänge und Freigabe gemäß AGENTS.md einholen. **Verbindlicher Nutzer-Haltepunkt:** Sobald BX-017 zur aktiven Umsetzung ansteht, Robert persönlich im Chat kontaktieren und gemeinsam Schritt für Schritt die nötigen Einstellungen in Apple Developer/App Store Connect, Zugänge und Wahl der Verteilung klären. Keine eigenmächtige Umstellung, Einreichung oder Änderung von Zertifikaten/Profilen vor dieser Abstimmung; unabhängige Vorbereitungen und andere Aufgaben weiterbearbeiten. Zugangsdaten oder private Schlüssel nicht im Chat anfordern. Tests: erster und zweiter Einlöseversuch, Weiterleitung, Widerruf, iPhone-Erstinstallation und Update ohne Datenverlust, kostenlose Beta-Aktivierung; dokumentierter Build-/Gerätenachweis.

## P1 · BX-009 – Fahrradprofil vollständig nachträglich bearbeiten [~]

Code in Arbeit: vorhandener Editor erweitert, optionale Setup-/Gewichtsdaten und Messhilfe; automatisierte Persistenztests ergänzt. Build und tatsächliche Kamera-/Mediathek-/Sensorabnahme offen.

**Anforderung:** Auch nach Erstellung eines Fahrrads ein Foto aufnehmen oder aus der Mediathek hinzufügen, ersetzen und entfernen. Sämtliche gespeicherten Informationen inklusive Name und Setup vom Fahrradprofil aus bearbeiten können. Jede erforderliche technische Angabe zuerst verständlich erklären: was ist gemeint, warum benötigt die App sie, wie misst der Nutzer sie richtig?

- [ ] Profilkarte mit eindeutigem Bearbeiten-Zugang, keine Neuanlage erforderlich. Bei fehlendem Foto klarer Button „Foto hinzufügen“, bei vorhandenem Foto „Foto ändern“/Entfernen. Foto per Kamera und Mediathek, lokale Speicherung, Berechtigungsfehler und Abbruch behandeln.
- [ ] Bestehenden Namen, Typ, Radgröße, Setup/Komponenten und Sensor-/Trainerzuordnung anzeigen und nachträglich bearbeiten. Setup-Freitext für individuelle Ausstattung, optionales Fahrradgewicht für Physik (BX-005). Bestehende Profile ohne neue optionale Felder kompatibel laden.
- [ ] Sensor-Setup vom Bearbeitungsbildschirm erreichbar: zugeordnete Sensoren, Messquellen, Trainer und Controller. Keine versehentliche Aktivierung, kein Zurücksetzen anderer Profile; Änderungen während aktiver Trainersteuerung sicher behandeln.
- [ ] Radgröße: Unterschied Zoll/ETRTO-Felgennennmaß, tatsächlicher Reifenumfang und effektiver Abrolldurchmesser erklären. Für Geschwindigkeit/Distanz aus Radumdrehungen zählt der Umfang. Ventil nach unten, Start am Boden markieren, mit normalem Reifendruck und möglichst Fahrerlast eine volle Radumdrehung geradeaus rollen, Endpunkt markieren, Abstand in mm messen; alternativ mehrere Umdrehungen mitteln. Umfang direkt eingeben, Durchmesser = Umfang/π berechnen. Beispiel 2100 mm → ca. 668 mm. Presets ausdrücklich als Näherungen markieren.
- [ ] Eingabevalidierung, verständliche Einheiten, Hilfe auch nach Anlage erreichbar; keine Pflicht zu einem Foto oder ungemessenen Zusatzwerten. Speichern behält UUID, aktive Auswahl, bestehende Sensoren, Foto und übrige Daten; Abbrechen verwirft nicht gespeicherte Änderungen.
- [ ] Tests: Altprofil-Migration, Name/Typ/Setup/Radumfang ändern, Foto später hinzufügen/ersetzen/entfernen, Sensorzuordnung erhalten, Wechsel/Neustart. iPhone-Test inklusive Kamera-/Mediathekfreigabe.

## P1 · BX-010 – Webstore und native App am Homescreen unterscheiden [~]

- [x] Code: Browser-Titel „BXRCS AppStore“, vorgeschlagener iOS-Homescreen-Name „BXRCS Store“ (kürzer, ohne Verwechslung mit der nativen App). Sichtbares BikeXercise-Logo und zentraler Installationsbutton bleiben unverändert.
- [x] Beide HTML-Templates angepasst. Native CFBundleDisplayName, Bundle-ID, OTA-Manifest-Titel, Store-URL und Installationslogik unverändert.
- [ ] Veröffentlichtes Paket auf beide Namen und funktionierenden OTA-Link prüfen.
- [ ] Release/Pages prüfen; auf dem iPhone neues Safari-Homescreen-Lesezeichen anlegen und Namen bestätigen. Bereits angelegte Symbole werden nicht automatisch zuverlässig umbenannt.

## P2 · BX-011 – Schutzrechte und vertrauliche Zukunftsforschung [!]

**Langzeitwunsch – bewusst zurückgestellt, keine aktive Bearbeitung, keine Ausgaben, keine Implementierung und keine Veröffentlichung neuer Erfindungsdetails.** Wiederaufnahme ausschließlich nach ausdrücklicher Entscheidung des Projektinhabers, wenn BikeXercise Einnahmen erzielt, ausreichende freie finanzielle Mittel vorhanden sind und eine Schutzrechtsprüfung ein wirtschaftlich sinnvolles Kosten-Nutzen-Verhältnis ergibt. Bis dahin weder Anmeldung noch kostenpflichtige Beratung beauftragen. Die stündliche Aufgabenprüfung überspringt dieses Ticket vollständig. Achtung: Aufschub kann durch öffentliche Offenlegung oder Fristablauf spätere Schutzmöglichkeiten einschränken; neue potenziell schutzfähige Konzepte vertraulich halten. Externe Freigabe durch den Projektinhaber nach vertraulicher Schutzrechtsprüfung erforderlich. Dieses öffentliche Ticket enthält bewusst keine vertraulichen technischen Lösungsansätze.

- [ ] Markenrecherche EU/USA, Wort-/Bildmarke, Klassen, Kosten und mögliche Kollisionen prüfen.
- [ ] Bestehende öffentliche Offenlegungen, Drittanbieterrechte, Lizenzen und Erfinder-/Anmelderzuordnung prüfen; vertrauliche Patentfähigkeitsrecherche mit Patentanwalt.
- [ ] Zukunftskonzepte ausschließlich vertraulich dokumentieren und ihre technische Neuheit, Machbarkeit, Sicherheitsanforderungen, regulatorische Anforderungen und wirtschaftlichen Nutzen bewerten.
- [ ] Prioritäten, Anmeldestrategie, Kosten bis zur Erteilung und laufende Gebühren bewerten.
- [ ] Separate ausdrückliche Freigabe vor jeder Implementierung oder Offenlegung von Forschungsergebnissen. Automatisierte Aufgabenprüfung darf dieses Ticket nicht zur Programmierung auswählen.

## P2 · BX-012 – Monetarisierung / Free, Pro und optionales Abo [!]

**Langzeitstrategie, noch keine Implementierung, keine Bezahlschranke und keine verbindliche Preisfestlegung.** Erst nach ausdrücklicher Freigabe und wirtschaftlicher Prüfung aktivieren. Die laufende Entwicklung der vollständigen Beta bleibt unberührt.

- [ ] Freemium-Modell prüfen: dauerhaft nutzbare, sinnvoll abgespeckte Gratisversion als Einstieg; Vollversion optional dauerhaft per Einmalkauf oder zeitlich befristet per Abo freischalten. Keine Pflichtabos für rein lokale Grundfunktionen.
- [ ] Konkreten Funktionsumfang von Free/Pro/Abo anhand Nutzungsdaten, Nachfrage, laufender Infrastrukturkosten, Lizenzbedingungen und Zahlungsbereitschaft bestimmen. Kernaufzeichnung, Zugriff auf eigene Daten und Datenexport nicht durch nachträgliche Bezahlschranken gefährden. Premium-Funktionen etwa erweitertes Indoor-Training, Real Video, Kamera-Integration und Zusatzdienste als unverbindliche Kandidaten bewerten.
- [ ] Einmalkauf, monatliches/jährliches Abo und Hybridmodell wirtschaftlich vergleichen; Gebühren, Steuern, Rückerstattungen, Support und laufende Kosten einrechnen. Abo nur bei nachvollziehbarem Mehrwert; keine künstliche Einschränkung allein zur Erzwingung eines Abos.
- [ ] Vor Implementierung aktuelle App-Store-Regeln, StoreKit-2-Kauf-/Abo-Typen, Wiederherstellung von Käufen, verifizierte Berechtigungen, Offline-Verhalten, Kündigung, Ablauf und Datenzugriff prüfen. Keine privaten Schlüssel oder Verkaufszahlen im öffentlichen Repo.
- [ ] Tatsächliche bezahlte Downloads, In-App-Käufe oder zahlungspflichtige Abos anhand autorisierter Verkaufs-/Zahlungsberichte nachweisen; Testkäufe, Gratisdownloads, Probeabos ohne Zahlung und vollständig erstattete Zahlungen ausschließen. Bei ersten bestätigten Einnahmen Robert erinnern und BX-011 (Schutzrechte) wirtschaftlich neu bewerten, aber nicht automatisch aktivieren.
- [ ] Monetarisierungsmodell, Preise und Umsetzung erst nach ausdrücklicher Entscheidung des Projektinhabers. Stündliche Entwicklungsprüfung darf dieses zurückgestellte Ticket nicht zur Programmierung auswählen.

## P1 · BX-013 – Kostenfreie Schutzmaßnahmen und Lizenzinventar [~]

- [x] Datierten Herkunfts-/Lizenznachweis mit tatsächlichen Git-Referenzen anlegen: [IP_AND_LICENSES.md](IP_AND_LICENSES.md). Keine Schutzrechtsanmeldung.
- [x] GPL-Bestand und Drittanbieterhinweise identifiziert; vorhandene Rechte nicht überschreiben.
- [ ] Kostenfreie Markenähnlichkeitsrecherche (DPMA, EUIPO, USPTO/WIPO und tatsächliche Nutzung); keine Marke als eingetragen bezeichnen.
- [ ] Menschliche Entwurfsbeiträge und Erstveröffentlichungen privat belegen, Designvoraussetzungen/Fristen prüfen; keine neuen Erfindungsdetails veröffentlichen.
- [ ] Lizenzinventar und Rechtekette für iOS-App/Assets/Abhängigkeiten vollständig aufklären; App-Store-Verträglichkeit und kommerzielle Freigabe prüfen. Keine proprietäre Relizenzierung ohne Rechtsgrundlage.
- [ ] Keine Ausgaben ohne Freigabe; BX-011 bleibt zurückgestellt.

## P1 · BX-014 – App-Store-Mindestanforderungen und Freigabe [~]

- [x] Offizielle Apple-Mindestanforderungen und vorhandenen Repository-Stand recherchiert: [APP_STORE_READINESS.md](APP_STORE_READINESS.md).
- [ ] Alle dortigen Prüfpunkte in einzelnen überprüfbaren Arbeitsschritten umsetzen, insbesondere Datenschutz-URL und In-App-Link, PrivacyInfo.xcprivacy, Rechte-/Lizenzinventar, Geräte-/Demo-Abnahme, Metadaten, Support und SDK-/Distribution-Prüfung.
- [ ] Reale App-Store-Connect-Einreichung erst nach Freigabe des Inhabers. Nicht für laufende Ad-hoc-OTA-Tests die Signierung umstellen. Keine neuen Ausgaben, keine Preise oder Abos ohne ausdrückliche Freigabe.

## P1 · BX-015 – Kostenlose Beta-Premium-Aktivierung / Abo-Simulation [~]

08.12.2026 – Lokaler Beta-Zustandskern in Sources aufgenommen, 12/12 Swift-Assertions für Erststart, Opt-in, Persistenz, Rückkehr und Kanalwechsel bestanden; regulärer CI-Test ergänzt. Der Kern hat keinen StoreKit-/Zahlungspfad. Noch keine Laufzeitverdrahtung, keine vertrauenswürdige signierte Kanalübergabe und kein neues UI; bestehender Funktionsumfang bleibt unverändert bis zur Freigabe der Matrix. Nicht als Geräteberechtigung oder vollständige Aktivierung ausgeben.

**Anforderung (08.12.2026):** Neue Nutzer starten im kostenlosen Demo-/Mindestmodus. Dauerhaft sichtbarer Zugang „Abo“ bzw. „Premium“ ermöglicht registrierten Beta-Geräten eine freiwillige, vollständig kostenlose Premium-Aktivierung. Keine echten Käufe, Abbuchungen, Verlängerungen, Zahlungsdaten oder Umsatzzählung. Der bisherige vollständige Beta-Funktionsumfang bleibt kostenlos erreichbar; BX-012 (echte Monetarisierung) bleibt zurückgestellt.

- [ ] Berechtigungsmodell getrennt von späterem StoreKit: Demo, Beta-berechtigt (noch nicht aktiviert), Beta-Premium (aktiviert). Demo immer zugänglich; Wechsel zurück ohne Löschen von Fahrten, Profilen, Videos oder Einstellungen. Bestehende Nutzer bei Einführung verständlich über kostenlose Freischaltung informieren.
- [ ] Aktuelle Ad-hoc-Distribution als kostenlose Beta-Vertrauensgrenze nutzen: iOS lässt signierte Builds nur auf den im Profil freigegebenen Geräten installieren. Explizites, signiertes Beta-Build-Merkmal (nur Ad-hoc-Pipeline, nicht öffentliche Distribution) prüfen; keine öffentlich eingecheckten UDIDs, keine private Apple-API, keine Gerätefingerabdrücke. Kein zusätzlicher Login oder Code für vorhandene Beta-Geräte. Falls später individuelle Beta-Freigaben in öffentlicher App nötig werden, separates verifiziertes Berechtigungssystem planen; IDFV allein nicht als dauerhafte Identität verwenden.
- [ ] Abo-Schaltfläche leicht erreichbar; bei bestätigter Beta-Berechtigung prominent grün, mit Häkchen und Text „Dieses Gerät ist für die kostenlose Aktivierung freigeschaltet!“, „0,00 €“, „Keine Zahlung. Keine Abbuchung. Keine automatische Verlängerung.“ und Button „Premium kostenlos aktivieren“. Barrierefrei durch Text/Icon statt Farbe allein; Hoch-/Querformat und Dark Mode.
- [ ] Ein Tap aktiviert vollständigen Beta-Funktionsumfang; eindeutiger Status „Beta-Premium aktiv · kostenlos“. Aktivierung lokal persistieren, bei App-Neustart/Update und offline erhalten, jedoch Berechtigung bei Distribution-Wechsel erneut prüfen. Simulierte Aktivierung strikt von realen StoreKit-Transaktionen, Einnahmen und Abonnements trennen; öffentliche Builds dürfen Beta-Flag nicht übernehmen. Ohne bestätigte Freigabe Demo; keine echte Kaufaktion und kein unfreigegebener Preis.
- [ ] Demo-/Premium-Funktionsmatrix explizit dokumentieren und vom Inhaber freigeben, bevor vorhandene Kernfunktionen eingeschränkt werden. Demo-Grundfunktionen und Zugriff auf eigene Daten jederzeit erhalten. Abhängigkeiten: BX-012, BX-014, vorhandene Ad-hoc-Pipeline, bestehende App-Einstellungen/Startansicht.
- [ ] Automatisierte Tests: Erststart Demo, Beta-Berechtigung und grüner Hinweis, Ein-Tap-Aktivierung, Persistenz/Offline/Update, Zurückwechseln in Demo, fehlende Berechtigung, Produktionsbuild ohne Beta-Flag, null StoreKit-Kaufaufrufe und null Umsatzereignisse, Altbestand/Migration. Zwei reale registrierte iPhones prüfen; Produktionskonfiguration separat negativ testen. CI, Signatur, OTA-Manifest und Pages-Release gemäß AGENTS.md prüfen. Abnahme erst mit bestätigter Darstellung und vollständiger kostenloser Funktionsfreischaltung.

## Arbeitsprotokoll und Reihenfolge

08.12.2026: [Build 352](https://github.com/p1337/BikeXercise/actions/runs/48084406851), [353](https://github.com/p1337/BikeXercise/actions/runs/48085194161), [354](https://github.com/p1337/BikeXercise/actions/runs/48092515382) und [356](https://github.com/p1337/BikeXercise/actions/runs/48093691463) laut CI erfolgreich; 355 abgebrochen, nicht als Release gezählt. 356 enthält Fahrerprofil, Systemgewicht und Indoor-Haptikfolgekorrektur; Profil-, Physik- und Graph-Selftests erfolgreich, zahlreiche Volltests einschließlich FTMS-Codec übersprungen. [357](https://github.com/p1337/BikeXercise/actions/runs/48096694977) mit Rücklaufkorrektur läuft; keine zusätzliche Release-Auslösung. Geräteabnahmen nicht aus CI ableiten. Unabhängiger Store-Abruf weiterhin nicht bestätigt. Nur Dokumentation in diesem Commit.


08.12.2026 – [Commit 1bcb816](https://github.com/p1337/BikeXercise/commit/1bcb8163d23a99e2f4ada79da5bde28ed7b1960a), [Build 352](https://github.com/p1337/BikeXercise/actions/runs/48084406851): Swift-Syntax, Health-Import-Regeltest und Beta-Zustandstest laut CI bestanden; Signatur/Deployment bei dieser Prüfung noch nicht vollständig bestätigt. Währenddessen weitere isolierte Entwürfe mit 30/30 Aktivitäts-/Geschwindigkeits-Assertions und 49/49 Swift-Kanal-Assertions sowie 12/12 neuen synthetischen Profilmarker-Tests lokal bestanden. Diese Entwürfe sind nicht integriert. Keine Beta-Berechtigung aus einer auslesbaren UDID abgeleitet. Weiterer paralleler Commit 020a608 hat Änderungen an Watt-Einblendung und Webstore; [Build 353](https://github.com/p1337/BikeXercise/actions/runs/48085194161) in der Pipeline, kein weiterer Release durch diese Dokumentationsaktualisierung. Abnahmen T04 (Watt-HUD) und T02 (Store) ergänzt; keine Nutzerabnahme angenommen.

08.12.2026: Jüngste Anforderungen BX-001–009 erfasst. BX-001-Code auf cd36710, Build 335 bei Erfassung noch nicht bestätigt. BX-002–007 sowie BX-009 bleiben bis zur jeweiligen Abnahme offen. Priorität: Navigation/Feedback, Bibliothek/Health (Blocker isolieren), Physik/Trainer/Datenfelder und Profilbearbeitung. BX-008 bei jedem Release. Neue Nutzerwünsche nicht verlieren; bei externen Blockern unabhängige Aufgaben weiterbearbeiten.

---

# Historisches Backlog (unverändert erhalten; aktuelle Prioritäten siehe oben)

## MQTT TODO

This is poorly structured and currently mostly private to @geeksville

## Misc geeksville todo

https://github.com/protocolbuffers/protobuf/releases/download/v3.15.8/protoc-3.15.8-linux-x86_64.zip
	"initializeCommand": "sudo apt-get update; sudo apt-get install -y openjdk-11-jdk python3-distutils; wget https://github.com/protocolbuffers/protobuf/releases/download/v3.15.8/protoc-3.15.8-linux-x86_64.zip -O /tmp/protoc.zip; cd /tmp; unzip protoc.zip; chmod a+x bin/protoc; sudo cp bin/protoc /usr/local/bin",

	"postCreateCommand": "git submodule update --init"

## RAK board

* rak wireless board, add support
* release bin
* add readme link

## device TODO

* DONE: fix "No suitable channel found for decoding, hash was 0xb1!" (not a bug, was configured as ham)
* suppress sleep (so is_router can work correctly) when we have an active mqtt connection.

## Service TODO

* expose recent messages
* find internal eventbus idea (coroutine based?)
* DONE geoJSON
* don't let untrusted users see $SYS
* don't decrypt duplicate messages
* add crashlytics
* add common exception catching wrappers
* setup cloud logging https://docs.spring.io/spring-cloud-gcp/docs/1.2.7.RELEASE/reference/html/#stackdriver-logging
* Use an internal eventbus to launch coroutines anytime we see a new cleartext message (Use this to refactor
  ToJSONDaemon and DBMaintenanceDaemon)
* DONE fix kermit docker containers
* DONE use my custom mqtt server (and passwords) as mqtt.meshtastic.org
* DONE hub.meshtastic.org for the web service
* DONE stop running ezdevice process on kermit (document process first)
* DONE run meshtastic backend on kermit
* DONE test on esp32
* DONE announce ready for brave users
* figure out how to do riot bridge
* figure out how to do global channel ids
* take break for RAK board tasks
* increase DNS interval for lug.geeksville and mqtt.meshtastic.org (to decrease # of DNS queries clients need to make)
* DONE change to java 11
* DONE setup mqtt.meshtastic.org and
* DONE use https://kotlinlang.org/docs/jvm-spring-boot-restful.html#explore-the-project-build-file
* DONE make kubernetes container - https://cloud.google.com/community/tutorials/kotlin-springboot-container-engine
* have server deduplicate redundant messages before publishing as cleartext
* REJECTED use a free GKE autopilot cluster
* make MQTT to pushover daemon - or just use https://github.com/jpmens/mqttwarn
  and https://dan.langille.org/2018/04/15/using-mtqq-to-create-a-notification-network-mosquitto-mqttwarn-hare-and-hared/
* APRS to MQTT daemon
* change meshub password and remove from build (to prevent impersonation)
* add crashlytics (or similar) with remote log viewing
* thank ttgo, discourse and intellij
* Unify model.Channel with android code!
* Split APRS and pushover MQTT daemons into their own projects
* Change to use "bootBuildImage" to create docker images
  per https://www.baeldung.com/dockerizing-spring-boot-application

## APRS TODO

* add a real ham radio flag
* http://www.aprs-is.net/javAPRSSrvr/
* http://www.aprs-is.net/Connecting.aspx

## Python TODO

* add test case of preencrypting in the python tool (and sending through a node that lacks keys)

## Android TODO

* Have android app serve as a MQTT forwarder if needed (by sending ToRadio.wants_mqtt)
* Give place in android app for users to select which channel they are sending on (and which channels they are watching)

## Device TODO

* In MQTT:onPublish use the global channel ID to find the PSK/channel - not the (much weaker) channel hash
* DONE leave encrypted messages as forwarded (need fixes on both tx and rx sides)
* DONE have sim provide a fake wifi connection status saying connected
* DONE don't start MQTT if we don't have wifi connected
* DONE have plugin send uplinks to mesh
* have plugin send downlinks from mesh
* DONE don't decrypt messages before uplinking them to MQTT (move out of plugin)
* make a named "GlobalPub" secondary channel, enable uplink (only) for that channel. Short name on purpose.
* add python option for --mqtt-enable, create publicuplink channel
* optionally send positions on the PublicUplink channel
* DONE attempt reconnect to server if internet connectivity changes
* DONE don't bother contacting server if we don't have any uplink/downlink channels
* DONE test on ESP32
* DONE no need for python gateway to web initially: because both the simulator and ESP32 can talk wifi directly
* if simmesh_name is set in preferences, create the MQTTSimInterface using that as the global channel_id
* figure out how to use MQTT for simulator mesh network, use a special simmesh_name global channel_id? (because this
  would allow all nodes in simnet_xxx to subscribe only to those packets)
* figure out legality of hosting public mqtt servers with chat msgs
* mqtt.meshtastic.org should have VERY basic auth at launch (to prevent abuse)
* DONE do initial development inside of portduino
* DONE do as much possible on the device side (so we can eventually just have ESP32 talk directly to server)
* DONE add mqtt_server to radio prefs
* eventually add a MQTTPacket on the ToRadio & FromRadio links
* LATER: an android gateway would be useful
# Streckenschmiede – verbindlicher Arbeitsplan

Stand: 4. November 2026. Dieses Dokument ist die verbindliche Produkt- und Abnahmeliste. Ein Haken bedeutet nur dann „fertig“, wenn die zugehörigen Nachweise im Repository oder in einem verlinkten CI-Lauf vorhanden sind. Ein Build allein ersetzt keinen Test auf einem echten iPhone und mit echter Hardware.

## Status

- `[ ]` offen
- `[~]` begonnen, aber noch nicht vollständig abgenommen
- `[x]` umgesetzt und für den angegebenen Umfang nachgewiesen
- `[?]` benötigt eine Geräte-, Konto- oder Produktentscheidung

## Bereits nachgewiesen

- [x] Native iOS-Grund-App mit genau zwei Hauptmodi: **Outdoor** und **Indoor**.
- [x] Einfacher GPS-Track, Distanzberechnung und GPX-Export im Vordergrund.
- [x] GPX-Import und Darstellung einer importierten Strecke mit Start/Ziel in Apple MapKit.
- [x] Allgemeine BLE-Gerätesuche ohne Sensor-Dekodierung oder Trainersteuerung.
- [x] Vorhandene Werkbeleg-/LoRaLab-Signier- und OTA-Pipeline rekonstruiert; sie verwendet die drei bestehenden Secret-Namen und übernimmt Team und Bundle-ID aus dem vorhandenen Profil.
- [x] Fitmeter Bike anhand Herstellerseite, aktueller App-Store-Beschreibung und der bereitgestellten Referenzbilder als Mindestumfang ausgewertet.
- [x] Vorhandene ClickBridge-Arbeit in `origin/codex/clickbridge-ios` geprüft. Decoder, BLE-Lebenszyklus, Tests und Lizenzhinweise sollen wiederverwendet werden; die dort dokumentierte Hardwareabnahme ist weiterhin offen.

## P0 – verlässliche Fahrtaufzeichnung

- [~] `RideSessionEngine` ist als einzige Quelle für Tagesbeginn, Auto-Pause, Fortsetzen, Tagesabschluss, Zeiten, Metriken und Wiederherstellung eingeführt; Compiler- und echter Relaunch-Test stehen noch aus.
- [~] Background-Location-Modus und fortlaufende GPS-Updates während einer automatischen Tagesfahrt sind konfiguriert; Freigabestufe „Immer“, energieangepasste Genauigkeit und echte Sperrbildschirm-Abnahme bleiben offen.
- [~] Core Location hält Live-Position, Tempo und Kurs dauerhaft aktuell, verarbeitet Autorisierungswechsel und Fehler-Callback und speist nach Freigabe die automatische Tagesfahrt; echter Relaunch-Test mit erteilter, verweigerter und ausgeschalteter Standortfreigabe bleibt offen.
- [ ] Aufzeichnung bei gesperrtem Display und App im Hintergrund testen.
- [~] Laufende Tagesfahrt wird spätestens alle fünf Sekunden sowie bei Zustands-/App-Wechsel atomar zwischengespeichert; derselbe Kalendertag wird nach Relaunch automatisch fortgesetzt, ein älterer abgeschlossen. Echter Abbruch-/Telefonneustart-Test bleibt offen.
- [~] Alte, ungenaue, nicht monotone und über 126 km/h implizierende GPS-Punkte sowie Sprünge ab 300 m werden verworfen; Tunnel-/Empfangslücken und reale Grenzfälle bleiben zu testen.
- [~] GPS-Auto-Pause mit einstellbarer Geschwindigkeit und Verzögerung, Wiederanfahr-Hysterese sowie verbindlichem Vorrang der manuellen Pause ist implementiert und durch Zustandsmaschinentests belegt; echte Stop-and-go-, Hintergrund- und Tunnelabnahme fehlt.
- [~] Gesamtzeit, Fahrzeit sowie manuelle und automatische Pausenzeit werden getrennt geführt und im Cockpit angezeigt. Ein kompakter Fahrtknopf am rechten Kartenrand öffnet Pause/Fortsetzen, Stoppen und Speichern sowie bestätigtes Zurücksetzen von Route, Zeiten und Messwerten auf 0. Der manuelle Stopp bleibt für den aktuellen Tag über einen Relaunch erhalten und eine neue Fahrt beginnt ausdrücklich; echte Fahrtabnahme fehlt.
- [~] Erste GPS-Live-Werte: aktuelle, durchschnittliche und maximale Geschwindigkeit, Distanz, Zeit, Höhe sowie Auf-/Abstieg. Die auswählbare Live-Steigung nutzt mindestens 30 Meter Wegstrecke, eine lineare Höhenanpassung im begrenzten Fenster, Glättung, Genauigkeitsfilter und geschlossene Grenzen für GPS-Lücken beziehungsweise unplausible Werte; positive/negative Steigung, schlechte Höhenmessung, Sprung und Lücke sind referenzgetestet. Nach Pause oder Wiederherstellung wird bewusst über eine neue 30-Meter-Basis kalibriert. BLE-Herzfrequenz, Trittfrequenz, Leistung, Pedalbalance, Umgebungstemperatur und Sensorakku können im Cockpit gewählt werden; die vom FTMS-Trainer gemeldete Gesamtenergie ist ohne Schätzung als Kalorienfeld verfügbar. Outdoor-/HealthKit-Kalorien, vollständige Quellenpriorität, echte Steigungs-Vergleichsfahrt und Sensorabnahme bleiben offen.
- [~] Datenherkunft je Wert ist im Cockpit als kompaktes GPS-/Fahrt-/BLE-/FTMS-Kennzeichen sichtbar und über ein reines Quellenmodell getestet; VoiceOver nennt bei Sensorwerten zusätzlich den Gerätenamen. Apple-Watch- und Schätzquellen, freie Prioritätswahl sowie protokollierte Quellenwechsel bleiben offen.
- [~] Der Abroll-Durchmesser ist je Fahrradprofil von 250 bis 900 mm editierbar; der daraus berechnete Radumfang speist die BLE-CSC-Geschwindigkeit. Einheiten km/mi, kg/lb, °C/°F sowie echte Mess-/Sensorabnahme bleiben offen.

## P0 – modernes Fahrt-Cockpit und Karten

- [~] Die beiden Hauptmodi heißen **Outdoor** und **Indoor** und verwenden eigene Template-Vektoren: Baum mit perspektivischer Strecke sowie Fahrrad-Vorderteil am dreieckigen Hometrainer-Ständer. Asset-Compiler- und echte Umschalter-Abnahme fehlen.
- [~] Bildschirmfüllende schwarze/orange Karten-Cockpitansicht beginnt oben und legt Live-Werte kompakt über die Karte; Anpassbarkeit, vollständige Dynamic-Type- und Geräteabnahme bleiben offen.
- [~] Das Kartenbild bleibt ohne Layoutversatz bis hinter Status-/Top-Bereich bestehen; der vollbreite graue Balken ist entfernt und nur unter der Uhr liegt ein kleiner durchscheinender dunkler Material-Schleier ohne eigene Layoutfläche. Kompass links und kompakter Modus-Umschalter rechts teilen sich die höher gesetzte, vertikal zwischen Dynamic Island/Statusbereich und Datenfeldern ausgemittelte Zeile. Simulator-Screenshot sowie kleine-iPhone-Abnahme des neuen Uhr-Schleiers fehlen.
- [~] Automatische Tagesaufzeichnung ersetzt den großen manuellen Startbalken: Bei Standortfreigabe wird dieselbe lokale Fahrt begonnen oder atomar fortgesetzt, Auto-Pause trennt Stillstand und ein Tageswechsel rollt in eine neue GPX-Datei. Der kleine Fahrtknopf unter der optionalen Musiksteuerung bietet Pause/Fortsetzen, Stoppen/Speichern, ausdrücklichen Neustart und bestätigtes Zurücksetzen. Hintergrund-, Tageswechsel- und reale Stop-and-go-Abnahme fehlen.
- [~] Garmin-artige Datenfelder: In Einstellungen sind 1, 2, 4, 6 oder 8 Felder sowie Klein, Mittel oder Groß wählbar; 1 Feld schlägt Groß, 2/4 Mittel und 6/8 Klein vor, die Nutzerwahl bleibt danach frei. Jedes sichtbare Feld lässt sich im Outdoor-Hauptbild per Menü dauerhaft auf Tempo, Distanz, Ø/Maximum, Fahrt-/Gesamt-/Pausenzeit, Höhe, Auf-/Abstieg, Puls, Kadenz, Leistung, Pedalbalance, Umgebungstemperatur, Sensorakku oder vom Trainer gemeldete Kalorien umstellen. Ein Quellenkennzeichen unterscheidet GPS, Fahrtsitzung, BLE und FTMS, ohne eine weitere Zeile zu belegen. Mehrere benannte/speicherbare Cockpit-Layouts, Apple-Watch-/Schätzquellen, freie Quellenpriorität und echte Geräte-/Dynamic-Type-Abnahme fehlen.
- [~] Live-Karte mit aktueller Position, gefahrenem Track und geplanter GPX-Linie im Fahrtbild; Abweichung und echte Navigation fehlen noch.
- [~] Gespeicherte Kartenwahl liegt ausschließlich in **Einstellungen > Karte & Navigation**, damit kein Ebenenknopf die Fahrkarte verdeckt: Apple Standard, Satellit und Hybrid sowie interaktives Online-OpenStreetMap und CyclOSM mit sichtbarer Attribution sind implementiert. OpenCycleMap ist als getrennte Thunderforest-Option vorhanden, bleibt ohne gültigen Provider-Key ausgeblendet; reale Geräte-, Last- und Sperrtestfahrt fehlen.
- [~] Kartenorientierung mit Norden oben, Fahrtrichtung oben und separat abschaltbarer 3D-Perspektive ist vorhanden; die sichtbare Neigung ist von 0 bis 30 Grad einstellbar und erzeugt intern bis 60 Grad MapKit-Pitch. Der native Kompass liegt links, damit er nicht vom Modus-Umschalter verdeckt wird. Stillstand, Kompassglättung und reale Geräteabnahme fehlen.
- [~] Apple-Verkehr ist in Einstellungen zuschaltbar und wird nur für die nativen Apple-Kartenstile zugesagt; OSM/CyclOSM erhalten keine irreführende Apple-Verkehrskennzeichnung. Simulator- und echte Geräteabnahme fehlen.
- [~] Follow-Modus mit eindeutigem Fadenkreuz-Zentrieren-Knopf unten mittig; Verschieben/Pinch schaltet auf freie Karte, Zentrieren stellt den Vorausblick mit Position knapp oberhalb der unteren Kartenknöpfe wieder her. Reale Gestenabnahme steht aus.
- [~] Live-Karten-Zoom per Gesten und auf 84 Punkte beziehungsweise Faktor 1,5 vergrößerten Tasten: Minus unten links, Zentrieren unten mittig, Plus unten rechts; Standardbereich 250 m bis 10 km und Presets Nah/Fahrt/Voraus/Übersicht sind implementiert, reale Handschuhabnahme fehlt.
- [~] Puls, Kadenz, Leistung, Pedalbalance, BLE-Umgebungstemperatur und Sensorakku stehen im oberen Daten-Cockpit; die untere Sensorleiste entfällt für mehr freie Kartenfläche. Reale Geräte- und Dynamic-Type-Abnahme fehlt.
- [~] Dauerhaft gespeicherter Live-Karten-Zoom und optionaler Auto-Zoom: Ohne nahes Manöver erweitert das Tempo den Ausschnitt wie bisher; ab 1.000 m vor dem nächsten bestätigten Manöver wird er in vier getesteten Stufen bis höchstens 500 m enger. Ungültige Distanzen werden ignoriert, Auto-Zoom bleibt abschaltbar und der manuelle Standard-Zoom unverändert. Eine echte Navigationsfahrt zur Prüfung der Übergänge fehlt.
- [~] Fahrtrichtung/Vorausblick verankert den orangefarbenen Positionspfeil bei aktivem Follow-Modus horizontal mittig gegenüber dem früheren unteren-Drittel-Anker um 15 Prozent der Kartenhöhe weiter unten. Apple- und OSM-Karten verwenden denselben aus der echten Kartenhöhe berechneten Anker; die Sicherheitsgrenze setzt ihn knapp oberhalb der Kartenknöpfe. Auf kompakten Displays wandert er automatisch nach oben und hält mindestens 15 Punkte Abstand vor den 84-Punkte-Trefferflächen sowie zusätzlich reservierten Platz vor dem aktiven Manöverbanner. Datenfelder und weitere Overlays bleiben außerhalb dieser GPS-Schutzzone. Die 3D-Neigung wirkt auch im Stand. Glättung, Stillstands-, kleine-iPhone- und echte Fahrabnahme fehlen.
- [~] Minus, Zentrieren und Plus besitzen 84-Punkte-Trefferflächen, erscheinen als ruhige 58-Punkte-Kreise direkt unten links, mittig und rechts. Die dauerhafte Aktionsleiste und untere Tabbar entfallen; Route, Import, Export, Teilen und Kamera liegen in Einstellungen. Nur ein aktives Manöver darf oberhalb der Kartenknöpfe erscheinen. Kleine iPhones, Dynamic Type und Handschuhe müssen real geprüft werden.
- [~] Outdoor/Indoor und Einstellungen liegen in einem kompakten Umschalter rechts oben über der Karte. Symbol-, Simulator- und reale Geräteabnahme fehlen.
- [~] Einstellungen beginnen mit einer nativen Kategorienliste und getrennten Unterseiten für Fahrrad/Aufzeichnung, Cockpit, Karte/Navigation, Historie/Statistik, Strecken/Dateien, Musik und App-Informationen; die frühere lange Einzelseite entfällt. Simulator-, Dynamic-Type- und echte Geräteabnahme fehlen.
- [~] „An geplante Straße kleben“ ist standardmäßig aus und verändert eingeschaltet nur den sichtbaren Kartenpfeil innerhalb 50 m der aktiven Routengeometrie; Roh-GPS, Aufzeichnung und Abweichungsprüfung bleiben unverändert. Allgemeines Street-Matching ohne aktive Route benötigt einen regelkonformen Routing-/Map-Matching-Provider und bleibt offen.
- [~] Optionales Bildschirm-Wachhalten ist unter **Einstellungen > Cockpit > Display** implementiert und greift nur bei ausdrücklich aktiviertem Schalter, aktiver laufender oder pausierter Fahrt, sichtbarem Fahrtcockpit und Vordergrund-App. Bei Stopp, Verlassen des Fahrtcockpits, inaktiver App oder Hintergrund wird die iPhone-Auto-Sperre unverzüglich wieder freigegeben; eine reine Policy ist für alle Zustandskombinationen referenzgetestet. Echte iPhone-/Akku-Abnahme, Helligkeits-/OLED-schonender Nachtmodus und Live Activity/Lock-Screen-Status fehlen.
- [ ] Dunkle **Live Activity** mit eigener Streckenschmiede-Gestaltung für eine laufende Fahrt: Lock Screen, Dynamic Island kompakt/minimal/erweitert, Distanz, Fahrzeit, Tempo, Pause/Aufzeichnung und genau eine sichere Schnellaktion. Sie startet nur mit einer Fahrt, endet zuverlässig bei Stop/Relaunch und zeigt keine private Route auf dem frei einsehbaren Sperrbildschirm.

## P0 – Routenplaner und Zielnavigation

- [~] Zielwahl über Apple-Adress-/POI-Suche ab aktueller GPS-Position sowie per Langdruck-Kartenpunkt ist implementiert. Nach Routenauswahl und Kartenwahl zeigt eine getrennte letzte Startbestätigung Ziel, Distanz, Zeit, Anbieter und Karte; erst die ausdrückliche Bestätigung aktiviert oder ersetzt die Route, Abbrechen erhält eine bestehende Route. Der Zustandsautomat ist referenzgetestet; Favoriten, Kontakte nach ausdrücklicher Freigabe und echte iPhone-Bedienabnahme fehlen.
- [~] Bis zu zwölf Langdruck-Zwischenziele werden bei aktiver Route in Einfügereihenfolge im Routenplan gespeichert. Jeder neue Punkt berechnet die Apple- oder OSM/Valhalla-Fahrradabschnitte von der aktuellen GPS-Position über alle bisherigen und das neue Zwischenziel bis zum bisherigen Endziel neu; ältere V1-Routen übernehmen beim ersten Ergänzen ihre gespeicherten Zwischenzielmarker. In Einstellungen lassen sich Zwischenziele einzeln nach oben/unten sortieren oder bestätigt entfernen; erst erfolgreiche Neuberechnung und Persistenz ersetzen Route und nummerierte Marker. Reine Provider-/Persistenztests sind vorhanden, echte Mehrpunkt-Fahrabnahme fehlt.
- [~] Eine aktive Apple- oder OSM/Valhalla-Fahrradroute lässt sich direkt halten und ziehen; beim Loslassen entsteht am gezogenen Linienpunkt ein weiteres geordnetes Zwischenziel. Ziel- und Zwischenzielmarker sind ebenfalls verschiebbar. Ein neu gewähltes Ziel ersetzt alle alten Zielmarker, erhält aber alle Zwischenziele in ihrer Reihenfolge und unabhängige Wegpunkte. Erst erfolgreiche vollständige Neuberechnung mit gespeichertem Provider/Profil und atomare Speicherung ersetzen den sichtbaren Stand; GPX wird nicht still verändert. Referenztests für Zielaustausch und Markerbestand sind vorhanden, echte iPhone-Gesten-/Mehrpunktabnahme fehlt.
- [~] Profile **Radwege bevorzugt**, **Ausgewogen** und **Straße/schnell** steuern beim OSM/Valhalla-Provider Straßen-, Hügel- und Oberflächengewichtung. Auswahl, Request-Kodierung und Speicherung sind referenzgetestet; reale Streckenvergleiche auf dem iPhone fehlen.
- [~] Versionierte, atomar gespeicherte Fahrradprofile mit aktivem Rad, freiem Namen, 28 Typen und originalen Code-Schattenbildern: Rennrad, Gravel, Cyclocross, Triathlon, Bahn/Fixie, Hardtail/Fully/Enduro/Dirt/Fatbike, Trekking, City, Reise, Hybrid, Lastenrad, Falt-, BMX-, Liege-, Tandem-, Hand-, Cruiser- und Kinderrad sowie E-Rennrad, E-Gravel, E-MTB, E-City/Trekking, E-Lastenrad und Andere. UI-/Roundtrip-Selbsttest folgt im nächsten signierten Build; Gewicht, E-Bike-Konfiguration, Sensorzuordnung und Routingpräferenzen je Profil bleiben offen.
- [~] Die drei OSM-Profile bündeln zunächst Straßenanteil, Hügel und schlechte Oberflächen in geprüften Voreinstellungen. Getrennte Feinregler für diese Werte sowie Hauptstraßen, Fähren, Treppen und unbefestigte Wege fehlen.
- [~] Apple-MapKit-Fahrradrouting nutzt `.cycling`, Distanz, erwartete Zeit, Hinweise und verfügbare Alternativen; Regionsverfügbarkeit, echte Route und Fehlerfälle auf dem iPhone bleiben zu testen.
- [~] OSM-basiertes Valhalla-Routing ist als austauschbarer Provider mit `bicycle_type`, `use_roads`, `use_hills` und `avoid_bad_surfaces`, deutschen Manövern, Polyline6, Mehrpunktstrecken und kontrollierter Neuberechnung implementiert. Reine Codec-/Profiltests und eine manuelle Testserver-Anfrage sind erfolgreich; signierter iPhone-Build, reale Navigation und Last-/Fehlerabnahme fehlen.
- [~] Die Valhalla-HTTPS-Adresse ist konfigurierbar. Der voreingestellte FOSSGIS-Endpunkt ist sichtbar als begrenzter Testdienst ohne SLA gekennzeichnet, mit Clientkennung, Drosselung und einstündigem Speicher-Cache. Vor öffentlichem Produktivbetrieb muss ein eigener oder beauftragter Dienst gewählt und betrieben werden.
- [~] Von Apple oder bei Zweipunktanfragen von Valhalla gelieferte Alternativrouten werden gemeinsam auf der Karte dargestellt, über große nummerierte Routenpunkte oder die Detailzeile ausgewählt und mit Distanz, Fahrzeit sowie Hinweisen verglichen; Mehrpunktalternativen bleiben providerbedingt aus, Auf-/Abstieg und Untergrundhinweise fehlen.
- [~] Apple-Manöver, Entfernung zur nächsten Anweisung, Restdistanz und anteilige Restzeit werden kompakt über der Fahrtkarte angezeigt und durch Geometrietests belegt. Ein konservativer, separat getesteter Klassifizierer zeigt für häufige deutsche und englische Apple-Texte passende Symbole für Geradeaus, leicht/normal/scharf links/rechts, Wenden, Kreisverkehr, Einfädeln und Ankunft; unbekannter Text bleibt neutral. Weitere Lokalisierungen, Höhenprofil, Manöver-/Apple-Watch-Haptik und echte Fahrabnahme fehlen.
- [~] Querabstand zur Route wird laufend berechnet. Die sichtbare Warnung verlangt mehrere monotone GPS-Messungen und zehn anhaltende Sekunden außerhalb 60 Metern, bleibt durch eine 40-Meter-Hysterese stabil und kann weder durch eine einzelne Messung noch eine GPS-Lücke über 30 Sekunden ausgelöst werden. Ein zustandsbehafteter Vorwärtskorridor verhindert an synthetisch geprüften Kreuzungen/Schleifen Sprünge auf spätere Routenabschnitte, lässt GPS-Rauschen nicht rückwärts laufen und nimmt nach mehr als 30 Sekunden Messlücke global wieder auf. Optional folgt für Apple- und OSM/Valhalla-Fahrradrouten nach fünf weiteren Sekunden eine kontrollierte Neuberechnung ab Roh-GPS über alle noch nicht passierten Zwischenziele zum Ziel; Provider und Profil bleiben erhalten, laufende Anfragen werden nicht dupliziert, Fehler 60 Sekunden gedrosselt und die alte Route bleibt bis zu vollständig erfolgreicher Berechnung/Persistenz aktiv. GPX wird nie still ersetzt. Eine getrennt abschaltbare iPhone-Warnhaptik löst erst mit der bestätigten sichtbaren Abweichung aus und erinnert bei fortbestehender Warnung höchstens alle 30 Sekunden; nicht monotone Messungen, Rückkehr und erneute Abweichung sind referenzgetestet. Akustische Warnung, physische Haptikabnahme sowie echte Kreuzungs-, Abweichungs- und Mehrpunktfahrt fehlen.
- [~] iPhone-Sprachansagen sind getrennt aktivierbar und standardmäßig aus: Jedes MapKit-Manöver wird höchstens einmal bei 250 m und einmal unmittelbar davor bei 60 m gesprochen; eine bestätigte Routenabweichung genau einmal bis zur Rückkehr. Lautstärke und das nur vorübergehende Absenken anderer Audiowiedergabe sind getrennte Einstellungen. Referenztests decken Distanzschwellen, Rundung, Einmaligkeit, Manöverwechsel, Abweichung, nicht monotone Zeitstempel und Deaktivierung ab; echte iPhone-/Bluetooth-Audio-/Musikabnahme und Apple-Watch-Haptik fehlen.
- [ ] GPX-Route kann als Navigationsroute ohne Neuberechnung verfolgt oder auf das Wegenetz angepasst werden.
- [~] Die aktive Apple-, OSM/Valhalla- oder GPX-Route samt Provider-/Profilkennung und Manövern wird versioniert, begrenzt und atomar lokal gespeichert, nach App-Neustart wiederhergestellt und kann ausdrücklich beendet werden; eine benannte Routenbibliothek und der echte Relaunch-/Navigationstest auf dem iPhone fehlen.
- [ ] Für Offline-Karten nur einen Provider oder eigene Vektorkacheln verwenden, der Offline-/Prefetch ausdrücklich erlaubt; `tile.openstreetmap.org` nicht vorladen.
- [ ] MapLibre-Native-Prototyp mit explizit offline erlaubten PMTiles/MBTiles; Gebiet, Zoomspanne, Größe, Fortschritt, Stand, Attribution und Löschen anzeigen.
- [ ] Umschaltbaren OSM-Fahrradstil erst nach eindeutiger Provider-, Lizenz-, Offline- und Kostenentscheidung integrieren; „OpenBikeMap“ ist als Anbieterbezeichnung zu präzisieren.

## P0 – Apple Watch, HealthKit und Apple Fitness

- [?] Das aus der signierten IPA 2.7.0 (Build 89) ausgelesene Ad-hoc-Profil enthält keine HealthKit-Entitlements. Für Workout-/Fitness-Integration ist einmalig ein kompatibles Provisioning-Profil mit HealthKit-Capability erforderlich; das vorhandene Distribution-Zertifikat kann grundsätzlich weiterverwendet werden, sofern Apple-Profil und Bundle-ID passen.
- [ ] HealthKit-Capability, verständliche Zwecktexte und granulare Freigabeoberfläche ergänzen.
- [ ] watchOS-Begleit-App mit großen Live-Werten, Herzfrequenz, Start, Pause, Fortsetzen, Runde und Stop.
- [ ] Bei vorhandener Watch eine primäre `HKWorkoutSession` auf der Watch starten und zum iPhone spiegeln; ohne Watch eine iPhone-Workout-Session verwenden.
- [ ] Nie zwei Workouts für dieselbe Fahrt speichern; Session-Eigentümer und Wiederverbindung eindeutig behandeln.
- [ ] Outdoor- und Indoor-Radfahren korrekt unterscheiden.
- [ ] Workout und `HKWorkoutRoute` speichern, damit Strecke und Training in Apple Health/Fitness ankommen.
- [ ] Von HealthKit unterstützte Messreihen mit Zeitbezug speichern: aktive Energie, Fahrraddistanz, Herzfrequenz, Fahrradgeschwindigkeit, Trittfrequenz und Leistung.
- [ ] FTP lesen/anzeigen und nur dann schreiben, wenn Quelle und HealthKit-Regeln dies erlauben; keine erfundenen Werte.
- [ ] Gewicht, Alter und weitere notwendige Profildaten nur nach Freigabe lesen und ausschließlich für nachvollziehbare Berechnungen verwenden.
- [ ] Apple-Fitness-Integration über das gespeicherte HealthKit-Workout und die zulässigen Energie-/Trainingsdaten; keine direkte, nicht existierende „Fitness-API“ vortäuschen.
- [ ] Ringe nur mit echten Daten unterstützen: Outdoor/Indoor-Cycling-Workout mit Fahrtzeit, Fahrraddistanz, aktiver Energie und Route korrekt speichern. Apple Fitness entscheidet über Bewegungs-/Trainingsgutschrift; Streckenschmiede setzt oder manipuliert Ringe nicht direkt und erfindet keine Kalorien.
- [ ] HealthKit-Autorisierung, abgelehnte Einzelrechte, gesperrtes Gerät, Watch-Trennung und späteren Sync testen.

## P0 – Bluetooth- und Fahrradsensoren

- [~] `SensorHub` unterstützt mehrere gleichzeitige Verbindungen, Wiederverbindung und Core-Bluetooth-State-Restoration. Zeitlich frische Werte für Puls, Kadenz, Leistung und Umgebungstemperatur werden gemeinsam mit akzeptierten GPS-Punkten im atomaren Fahrtstand und anschließend in GPX gespeichert; schnelle Werte verfallen nach fünf Sekunden, Temperatur nach fünf Minuten. Eine globale bevorzugte Quelle je Messgröße ist persistent wählbar und fällt bei Trennung oder fehlendem Wert deterministisch auf den jüngsten verbundenen Sensor zurück. Dauerhafte Zuordnung pro Fahrrad, geordnete Ersatzprioritäten und echte Hardwareabnahme fehlen.
- [~] Heart Rate Service (`0x180D`): Puls, RR-Intervalle und Sensor-Kontaktstatus werden defensiv dekodiert; reale Brustgurt-/Watch-Abnahme fehlt.
- [~] Cycling Speed and Cadence Service (`0x1816`): Rad-/Kurbelumdrehungen, Geschwindigkeit und Trittfrequenz einschließlich Zeitüberlauf sind implementiert; der Umfang des aktiven Fahrradprofils wird übernommen und setzt den Revolutionszustand beim Wechsel sicher zurück. Distanzquelle und Hardwaretest fehlen.
- [~] Cycling Power Service (`0x1818`): Leistung, Balance und optionale Rad-/Kurbelwerte werden dekodiert; Drehmoment-/Extremkraftfelder, Quellenwahl und Hardwaretest fehlen.
- [~] Fitness Machine Service (`0x1826`): Indoor-Bike-Livewerte einschließlich Gesamtenergie, Energie pro Stunde/Minute, MET, verstrichener und verbleibender Zeit, Target-Features, unterstützte Widerstands-/Steigungs-/Leistungsbereiche, Status und Control Point sind implementiert. Reservierte Energie-/Zeitwerte werden verworfen; weitere FTMS-Messfelder und echte Hardwareabnahme fehlen.
- [~] Battery Service (`0x180F`) und Device Information Service (`0x180A`) werden gelesen und pro Gerät angezeigt; echte Geräteabnahme fehlt.
- [~] Environmental Sensing (`0x181A`): Temperature (`0x2A6E`) wird als vorzeichenbehafteter 0,01-°C-Wert defensiv dekodiert, pro Gerät angezeigt und als Cockpit-Feld angeboten; weitere Umgebungswerte und echte Hardwareabnahme fehlen.
- [ ] Location and Navigation Service (`0x1819`) nur nach Capability-Prüfung; keine Doppelzählung gegenüber GPS/Route.
- [~] Mehrere Sensoren desselben Typs werden parallel gehalten; pro Messgröße ist **Automatisch** oder genau eine bevorzugte entdeckte Quelle wählbar. Geordnete Mehrfachprioritäten, Zuordnung je Fahrrad und reale Mehrsensor-Abnahme fehlen.
- [~] Trennung der aktiven Quelle aktualisiert das sichtbare Quellengerät und fällt ohne künstlichen Nullwert auf den jüngsten verbundenen Sensor mit Messwert zurück; ohne Ersatz bleibt der Wert ehrlich leer. Eine ausdrückliche Quellenwechsel-Historie und reale Verlust-/Reconnect-Abnahme fehlen.
- [ ] Apple-Watch-Sensoren und direkt mit der Watch gekoppelte Fahrrad-Leistungs-/Kadenz-/Geschwindigkeitssensoren über die Workout-Session übernehmen.
- [ ] Reine ANT+-Geräte ehrlich als nicht nativ iPhone-kompatibel kennzeichnen; Unterstützung nur über BLE-Dualmodus oder einen konkret getesteten externen ANT+-BLE-Bridge-Adapter.
- [ ] Proprietäre Radar-, Licht-, Reifendruck-, E-Bike- und elektronische-Schaltsysteme über getrennte Adapter ergänzen, sobald öffentlich dokumentierte oder rechtlich nutzbare Protokolle und Testhardware vorliegen.
- [~] CI-Referenzvektoren prüfen Puls, RR, CSC, Leistung, Balance, positive/negative BLE-Umgebungstemperatur, FTMS-Livewerte, FTMS-Control-Point-Kommandos/-Antworten, Sicherheitsgrenzen und Batterie einschließlich gekürzter Pakete. Der Click-Kern ergänzt TrainerHUD-/synthetische Referenzvektoren, alle deklarierten Tasten, Fehlpakete, zwei getrennte Controller, Reconnect, Sitzung und die ausschließlich bestätigte 2–64-Gangwunsch-Grenze; physische Testmatrix fehlt.

## P0 – D100, Click V2 und Indoor-Training

- [~] Van Rysel D100 als FTMS-Trainer verbinden, Features und Werte auslesen; generischer FTMS-Pfad und explizite Trainerwahl sind implementiert, reale D100-Abnahme fehlt.
- [~] Exklusive FTMS-Steuerberechtigung wird angefordert, pro App nur einem gewählten Trainer zugeordnet und bei Status `0xFF`, fehlender Bestätigung oder Trennung verworfen; Wiedererlangen mit echter Hardware bleibt zu testen.
- [~] Widerstand, Ziel-Leistung/ERG und Steigung über Ziel-Inklination oder Indoor-Bike-Simulation werden nur bei gemeldeter Fähigkeit und innerhalb des Gerätebereichs gesendet; reale D100-Wirkung und Grenzwerte sind nicht abgenommen.
- [~] Ein Befehl gleichzeitig, fünf Sekunden Timeout, sichere Simulationsgrenze von −10 bis +15 Prozent und sichtbarer Not-Stopp sind implementiert; automatische Neutralstellung und reale Fehler-/Verbindungstests fehlen.
- [~] Der ClickBridge-Core aus `origin/codex/clickbridge-ios` ist mit MIT-Hinweisen übernommen: strikter Wire-Decoder, begrenzte Schreib-Whitelist, Sitzungsautomat und Gangwünsche bleiben von CoreBluetooth/FTMS getrennt. Der bestehende einzelne `SensorHub` erkennt Click-Werbung/Service, entdeckt GATT mit Frist, verlangt Notify und Indicate, sendet nur `RideOn`/Device-Info und verwirft Fehlpakete geschlossen; reale Hardwareabnahme fehlt.
- [~] Zwei feste Links-/Rechts-Zuordnungen werden automatisch aus belegten Herstellerdaten erkannt, in `UserDefaults` gespeichert und in der Indoor-Gerätezeile änderbar. Akku, Firmware/Hardware, getrennte Entprellung/lange Tastendrücke, sichtbare letzte Eingabe, begrenzte Schreibwarteschlange und maximal acht Reconnect-Versuche sind angebunden; zwei reale Click V2 und 60-Minuten-Abnahme fehlen.
- [~] Ein reines virtuelles Gangmodell unterstützt 2 bis 64 streng steigende Übersetzungen und übernimmt einen Gang erst nach passender `TrainerCore`-Bestätigung. Übersetzung in ein erlaubtes FTMS-Ziel, Einstellungen, Cockpit-Anzeige, Persistenz und echte D100-/Click-Abnahme fehlen.
- [ ] Linken Click über mindestens 60 Minuten auf den historisch dokumentierten firmwareabhängigen Ausfall testen.
- [~] Indoor-Cockpit zeigt Leistung, Kadenz, Herzfrequenz, vom FTMS-Trainer gemeldete Gesamtenergie und FTMS-Steuerung für Widerstand/ERG/Steigung; Gang, eigene sitzungsübergreifende Energie-/Zeitbilanz, Intervalle und anpassbare Felder fehlen.
- [~] Der Indoor-Bereich verlinkt eine lazy geladene Bibliothek aller lokal gespeicherten Fahrten. Jede Karte zeigt die defensiv gelesene und auf höchstens 2.000 Vorschaupunkte reduzierte GPX-Linie, Datum, Distanz, Fahrt-/Pausenzeit, Ø/Maximum, Auf-/Abstieg und Punktzahl. Mehrere gestoppte Fahrten desselben Tages bleiben durch Fahrt-ID und eindeutige GPX getrennt. Abgeschlossene Einträge werden erst nach Bestätigung transaktional aus Historie und GPX gelöscht; bei einem Fehler wird zurückgerollt, die laufende Fahrt bleibt geschützt. Namen, persistierte Sensorzusammenfassungen, Simulatorbild und echte Löschabnahme fehlen.
- [~] Strukturierte Workouts besitzen drei lokale Vorlagen mit Einrollen, Grundlage beziehungsweise Sweet-Spot-/VO₂-Intervallen, Erholung und Ausrollen. Die große Schrittansicht zeigt Restzeit/Fortschritt, FTP-Leistung, Kadenz und optional Puls und unterstützt Start, Pause, Fortsetzen, Überspringen sowie bestätigten Stopp. ERG-Ziele werden nur bei bereits erteilter FTMS-Kontrolle, gemeldeter Leistungsfähigkeit und innerhalb des Trainerbereichs gesendet; echte D100-Abnahme und frei fahren als eigener Schrittmodus fehlen.
- [~] Die Trainingsplan-Bibliothek bietet Grundlage 45, Sweet Spot 3 × 8 und VO₂max 4 × 4 mit stabilen IDs und validierten Zielgrenzen. Eigene Einheiten lassen sich mit geordneten Zeitabschnitten sowie optionalen FTP-, Kadenz- und Pulszielen anlegen, bearbeiten, duplizieren, löschen und atomar lokal speichern. Wiederherstellung einer laufenden Einheit, Distanzabschnitte, Kalender/Planfortschritt und Herzfrequenzzonen aus einem freigegebenen Profil fehlen.
- [ ] Indoor-„Geistfahrt“ gegen eine eigene gespeicherte Referenzfahrt: Fortschritt entlang derselben Distanz/Route, Zeitabstand, bisherige und aktuelle Leistung/Kadenz/Puls, persönliche Bestzeit und Datenschutz vollständig lokal; Trainerziele laufen weiterhin ausschließlich über `TrainerCore` und seine Sicherheitsgrenzen.

## P1 – Strecken, Historie, Statistik und Rekorde

- [ ] Persistente Streckenbibliothek mit Karten-Vorschau, Name, Distanz, erwarteter Zeit, Auf-/Abstieg und Auswahlstatus.
- [~] Erste versionierte, atomare und lokale Fahrten-Historie mit eindeutiger Fahrt-ID, Datum, Distanz, Gesamt-/Fahrt-/Pausenzeit, Durchschnitt, Maximum, Auf-/Abstieg, Punktzahl und einzeln teilbarer GPX. Mehrere gestoppte Fahrten desselben Tages bleiben getrennt. Die Indoor-Bibliothek erzeugt Karten-Vorschauen aus derselben GPX ohne zweite Historie und besitzt getestetes transaktionales Löschen; eigenes Foto, Höhenwert, Sensorzusammenfassung und echte Geräteabnahme fehlen noch.
- [~] Die Fahrtdetailansicht lädt dieselbe lokale GPX wie Historie und Indoor-Bibliothek, zeigt eine interaktive Karte sowie umschaltbare Zeit-/Distanzdiagramme für Höhenprofil, Geschwindigkeit, Herzfrequenz, Trittfrequenz und Leistung. Tracksegmentgrenzen werden nicht mit einer erfundenen Distanz verbunden, unplausible Sensor-/Geschwindigkeitswerte geschlossen verworfen und höchstens 1.800 repräsentative Diagrammpunkte gerendert; Referenztests prüfen Ableitung, Grenzen und Reduktion. Echte iPhone-, große-Datei-, Dynamic-Type- und VoiceOver-Abnahme fehlt.
- [~] Statistik nach Woche, Monat, Jahr und frei gewähltem inklusiven Datumsbereich fasst Fahrten, Distanz, Fahr-/Pausenzeit, gewichtetes Durchschnittstempo, Maximum sowie Auf-/Abstieg aus der lokalen Historie zusammen. Die Distanz wird bei kurzen Bereichen pro Tag und bei langen Bereichen pro Monat gruppiert; Referenztests prüfen exklusive Periodengrenzen, inklusive freie Endtage, gewichteten Schnitt und Zeitzonenstabilität. Echte iPhone-/Dynamic-Type-/VoiceOver-Abnahme und benannte Vergleichszeiträume fehlen.
- [~] Persönliche Rekorde für längste Distanz, längste Fahrzeit, schnellsten Schnitt, höchstes Tempo und meisten Aufstieg werden deterministisch aus gültigen lokalen Historieneinträgen abgeleitet. Indoor/Outdoor-, Fahrrad- und Sensorquellenfilter bleiben offen, bis diese Zuordnungen migrationsfähig im Fahrtenarchiv gespeichert werden.
- [ ] Manuelle Fahrten ergänzen und bestehende Fahrten korrigieren, ohne rohe Originaldaten zu verlieren.
- [ ] iCloud-/Datei-Backup mit Konfliktstrategie und lokalem Betrieb ohne Konto.

## P1 – Import, Export und Teilen

- [~] Streckenschmiede ist als `com.topografix.gpx`-Dokument-App registriert und verarbeitet GPX aus Dateiauswahl sowie „Öffnen mit“/Share Sheet aus WhatsApp, Dateien, Komoot und anderen Apps über denselben Parser. Compiler-, Simulator-, Signatur- und OTA-Pfad sind in Build 138 nachgewiesen; echter App-zu-App-Test steht aus.
- [~] Ein gemeinsamer, auf 50 MB und 250.000 Punkte begrenzter GPX-Kern importiert GPX 1.0/1.1 mit Namespaces, getrennten Tracksegmenten, Routen, Wegpunkten, Namen, Zeit, Höhe sowie bekannten Herzfrequenz-/Kadenz-/Temperatur-/Leistungs-/Geschwindigkeits-Extensions. Für Navigation gilt Track vor Route; ungültige Koordinaten werden nicht übernommen. Der Tagesexport schreibt GPX 1.1 atomar mit Zeit, belastbarer Höhe, vorhandener GPS-Geschwindigkeit und zeitlich frischen Puls-/Kadenz-/Leistungs-/Temperaturwerten. Referenztests prüfen beide Versionen, Metadaten, Extensions, Frische-/Plausibilitätsgrenzen, die GPS-Punkt-Zuordnung, XML-Escaping, ungültige Eingaben und Export/Import-Roundtrip; Erhalt unbekannter Extensions, unabhängige Beispielwerkzeuge, echte Sensoraufzeichnung und App-zu-App-Test fehlen.
- [~] Fahrtdetails exportieren die unveränderte lokale GPX zusätzlich als
  TCX, CSV und FIT. TCX erhält Tracksegmentgrenzen, Zeit, Position, Höhe, kumulierte
  Distanz, Puls, Kadenz, Geschwindigkeit und Leistung und schlägt bei
  fehlenden oder rückwärts laufenden Zeitstempeln geschlossen fehl. CSV
  verwendet stabile Spalten einschließlich Temperatur und lässt fehlende
  Messungen leer. Der gemeinsame begrenzte Datei-/Share-Sheet-Pfad importiert
  TCX-Activities/Courses samt Segmenten und bekannten Sensorfeldern sowie das
  dokumentierte CSV-Schema wieder in dasselbe GPX-Dokumentmodell. FIT schreibt
  eine Standard-Activity mit Datei-ID, Timerereignissen, einem Record je Punkt,
  einem Lap je Segment sowie Session-/Activity-Abschluss; Position, Distanz,
  Höhe, Tempo, Puls, Kadenz, Leistung und Temperatur werden nur bei vorhandenen
  Werten geschrieben. Der reine Kern ist einschließlich CSV-Roundtrip und
  FIT-Struktur/CRC referenzgetestet; die CI dekodiert die FIT-Referenz zusätzlich
  mit Garmins offiziellem JavaScript SDK. Der Import liest FIT-Activity-Records
  mit beiden Byte-Reihenfolgen, lokalen Neudefinitionen, komprimierten
  Zeitstempeln, Laps, CRC-Prüfung und bekannten Positions-/Zeit-/Höhen-/Tempo-/
  Puls-/Kadenz-/Leistungs-/Temperaturfeldern. Unbekannte Nachrichten und
  Developer-Felder werden größengetreu übersprungen. Reale Garmin-/Wahoo-/DJI-
  Dateien, unbekannte Fremdfeldbedeutungen und DJI-Mimo-/Drittanbieter-
  Austausch bleiben offen.
- [ ] Teilen als Datei und als datenschutzbewusste Karte/Bildzusammenfassung ohne Zwangskonto.
- [~] GPX besitzt einen internen Export/Import-Roundtrip. TCX-/CSV-/FIT-Export
  besitzt Segment-, Sensor-, Fehler-, XML- und atomare Dateischreibtests;
  TCX-Activity/Course, Namespace-Präfixe, Sensorfelder und CSV-Export/Import-
  Roundtrip sind referenzgetestet. FIT wird zusätzlich durch den offiziellen
  Garmin-Decoder auf Integrität, Nachrichten, Runden und Sensorwerte geprüft;
  der eigene FIT-Export/Import-Roundtrip prüft Segmente und Sensorwerte sowie
  geschlossene CRC-/Strukturfehler. Echter App-zu-App-Austausch fehlt.
- [x] Komoot-, Offlinekarten-, GPX-Dateihandler- und Standortfreigabegrenzen in `Streckenschmiede/ROUTES_MAPS_INTEGRATIONS.md` dokumentiert.
- [~] Komoot-Austausch bleibt ausschließlich offizieller GPX-Import/-Export über iOS-Dateien/Share Sheet; der gemeinsame GPX-Kern und Tagesexport sind implementiert. Echter Komoot-App-zu-App-Test fehlt; Kontosync bleibt einer offiziell vereinbarten Partner-API vorbehalten.

## P1 – optionale Musiksteuerung

- [~] Musiksteuerung ist standardmäßig aus und ausschließlich in **Einstellungen > Musik** aktivierbar. Im Outdoor-Cockpit erscheint ein kleiner Doppelnotenknopf am rechten Bildschirmrand und kann deshalb kein Datenfeld überdecken. Antippen öffnet dort eine vertikal zentrierte, bündig verankerte und auf ungefähr 15 Prozent der Bildschirmbreite begrenzte Symbolleiste; Quelle/Playlist öffnet ein wegwischbares Blatt von unten, danach bleibt der seitliche Player verfügbar. Compiler-, Simulator- und echte Gerätabnahme stehen aus.
- [~] Apple-Music-/Mediathek-Playlists werden nach ausdrücklicher Medienfreigabe im unteren Blatt gelesen, alphabetisch angezeigt und über den System-Musikplayer gestartet. Zuletzt gewählte Playlist, leere/Cloud-nicht-verfügbare Titel und echte Gerätabnahme fehlen noch.
- [ ] Spotify App Remote als getrennten Adapter ergänzen. Voraussetzung sind eine registrierte Spotify-Developer-App, Client-ID, Redirect-URI, Spotify-App auf dem Gerät und ausdrückliche Autorisierung; keine Zugangsdaten im Repository.
- [ ] Amazon Music erst integrieren, wenn Amazon den Zugriff auf die derzeit geschlossene Beta freigibt, die App zertifiziert ist und eine belastbare iOS-Schnittstelle bereitsteht; keine undokumentierte Fernsteuerung.
- [~] Eigener lokaler Player für MP3/AAC/M4A/ALAC/WAV/AIFF aus einem vom Nutzer gewählten Dateien-/iCloud-Drive-Ordner: Ausschließlich lesend verwendetes Security-Scoped Bookmark, koordinierter rekursiver Bibliotheksindex mit 5.000-Titel-Grenze, Wiedergabeliste, Titelauswahl, Fortschritt, Unterbrechungs-/Kopfhörerbehandlung, Background Audio, Sperrbildschirm-/Headset-Befehle und nachvollziehbarer Rechteentzug sind implementiert. Reale iCloud-On-Demand-, Hintergrund-, Bluetooth-/Headset-, Sperrbildschirm- und Navigationsansagen-Abnahme fehlt.
- [ ] Musiklautstärke und Navigationsansagen gegeneinander testen; Anweisungen dürfen Musik nur nach einer ausdrücklichen Einstellung absenken oder unterbrechen.

## P1 – Gruppenfahrt und freiwillige Live-Position

- [ ] Zeitlich begrenzte Fahrtgruppe per Einladungslink/QR, ausdrücklicher Beitritt und jederzeitiger Widerruf.
- [ ] Verschlüsselte Live-Positionen mit Zeit, Genauigkeit und optional Akku/ETA; veraltete oder ungenaue Werte sichtbar kennzeichnen.
- [ ] Automatische Löschung nach der Tour, Teilnehmer blockieren/entfernen und keine stille Standortfreigabe.
- [ ] Keine Auslese privater Google-Maps- oder Apple-„Wo ist?“-Positionen; nur eigene, dokumentierte Freigabe verwenden.
- [ ] Eigene Streckenschmiede-Gruppenfahrt als belastbaren Weg umsetzen: zeitlich begrenzte Einladung/QR oder Link, ausdrückliche Freigabe jedes Teilnehmers, verschlüsselte Übertragung, Ablaufzeit, Blockieren und sofortiges Beenden.
- [ ] Google-Maps-Orte und Routen nur über offizielle Maps-URLs öffnen/übergeben. Die Google-Maps-Standortfreigabe bietet derzeit keinen dokumentierten Drittanbieter-Livestream für Freunde; Freigabelinks dürfen höchstens ausdrücklich im Browser/Google Maps geöffnet, nicht automatisiert ausgelesen oder gescrapt werden.
- [ ] Apple „Wo ist?“ nicht als Personenquelle versprechen: Das öffentliche Find-My-Entwicklerprogramm dient MFi-Zubehör, nicht dem Auslesen der Standorte von Freunden/Familie. Eine spätere Apple-Integration nur nach einer ausdrücklich dokumentierten Personenfreigabe-API.
- [?] Infrastrukturentscheidung für die eigene Gruppenfahrt: Der vorhandene Kotlin/MQTT-Meshtastic-Dienst besitzt keine geeigneten Konten-, Gruppen-, Ablauf- oder Ende-zu-Ende-Rechte und wird nicht zweckentfremdet. Bevorzugter OTA-kompatibler Kandidat ist ein kleiner TLS-/WebSocket-Dienst mit kurzlebigem Gruppenraum, verschlüsselten Positionspaketen, 24-Stunden-TTL, Widerruf und Rate-Limit. CloudKit benötigt voraussichtlich eine neue iCloud-Berechtigung im Provisioning-Profil; Game Center ist auf Multiplayer-Spiele ausgelegt und kein Hintergrund-Standortdienst.
- [ ] **Niedrige Priorität:** CloudKit als wartungsarme Apple-only-Gruppeninfrastruktur prototypisch prüfen. Das aus der öffentlich signierten IPA 2.7.0 (Build 89) ausgelesene eingebettete Profil enthält weder iCloud-/Ubiquity- noch Game-Center-Entitlements. Vor Codeänderungen sind daher ein kompatibles Profil, Container-Besitz, Hintergrundverhalten, Freigabe-ACL, Ablauf/Löschung und die Auswirkung auf die bestehende OTA-Signierung nachzuweisen; bis dahin bleibt der unabhängige Gruppenraum der primäre Weg.
- [?] Game Center nur als optionale Einladung und Gamification einer echten Gruppen-Challenge prüfen, nicht als alleinigen Standorttransport. Eine aktive `GKMatch`-Sitzung kann Livepakete tragen, garantiert aber keine dauerhafte Hintergrundposition oder robuste Wiederaufnahme; ein Hybrid benötigt weiterhin den sicheren Gruppenraum.

## P2 – optionale Wetter- und Zusatzkarten

- [~] Gespeicherte Marker per Langdruck auf Apple- und OSM-Karte bieten **Als Ziel**, **Als Zwischenziel** oder **Als Wegpunkt**. Eine validierte, auf 500 Einträge begrenzte und atomare lokale V1-Datei erhält Ziel-, Zwischenziel- und unabhängige Wegpunkt-Marker über Relaunchs; Ziel öffnet den vorhandenen Apple-Routenvergleich am Kartenpunkt. Bis zu zwölf Zwischenziele bleiben geordnet im aktiven Routenplan, werden beim Ergänzen vollständig neu geroutet und lassen sich in Einstellungen nach oben/unten sortieren oder bestätigt einzeln entfernen. Marker werden dabei passend nummeriert; Ziel und unabhängige Wegpunkte bleiben erhalten. Navigation beenden verlangt eine Bestätigung, entfernt Ziel- und Zwischenzielmarker atomar und erhält unabhängige Wegpunkte; ein Selbsttest belegt diese Trennung. Unabhängige Wegpunkte lassen sich in Einstellungen auflisten, auf 1–80 Zeichen validiert umbenennen und nach Bestätigung atomar löschen, ohne aktive Route oder routengebundene Marker zu verändern. iCloud-/Datei-Backup fehlt.
- [?] DWD-Wetter und Regenradar als optionale, niedrige Priorität für eine mögliche Pro-Stufe prüfen. Vor Umsetzung sind ausschließlich offizielle DWD-Daten, Lizenz/Attribution, Aktualisierungsrate, Kachel-/Downloadregeln, Kosten, Offline-Grenzen und Datenschutz festzulegen.

## P2 – Kamera und Medien

- [x] Erstes Kameramodell festgelegt: DJI Osmo Action 5 Pro. Offizielle Fähigkeiten für Timecode, GPS Bluetooth Remote Controller, Mimo und FIT-Import dokumentiert.
- [x] Unabhängiges Synchronisierungskonzept mit Start-/End-QR, optionalen Checkpoints, Timecode-/Metadaten-Fallback und Driftkorrektur in `Streckenschmiede/CAMERA_SYNC.md` festgelegt.
- [x] `CameraSyncPayload` v1 besitzt eine kanonische Feldreihenfolge, einen
  festen SHA-256-Prüfvektor, strikt validierten JSON-Roundtrip und lehnt
  manipulierte Prüfsummen, unbekannte Versionen, unvollständige oder ungültige
  Koordinaten ab. Der Datenschutzmodus lässt Koordinaten und Genauigkeit
  vollständig weg; der Referenztest läuft vor jedem signierten Build.
- [~] Vollbild-QR-Generator mit Fahrt-ID, UTC, monotoner Fahrtzeit,
  SHA-256-Prüfsumme und optionaler GPS-Position implementiert. Der
  Aufnahmebildschirm blendet Systemleisten aus, zählt drei Sekunden vor,
  garantiert per getestetem Zeitmodell mindestens fünf Sekunden QR-Belichtung,
  hält das Display wach und erhöht die Helligkeit nur nach aktivierter Option;
  ursprüngliche Helligkeit und Sperrverhalten werden bei Schließen/App-Wechsel
  wiederhergestellt. Der Zeitanker entsteht erst am Beginn der QR-Belichtung;
  Wiederholungen erhalten eine neue Sequenz und können deshalb keinen
  Countdown- oder Altcode-Offset einführen. Simulator-, echte Action-5-Pro- und Vision-
  Wiedererkennungstests stehen aus.
- [~] Der reine `CameraSyncAlignment`-Kern berechnet aus mindestens zwei
  monotonen Ankern die lineare Zuordnung `rideTime = a × videoPTS + b`,
  meldet Drift in ppm und schließt bei mehreren Ankern einzelne zeitliche
  Ausreißer über einen begrenzten Konsens-Fit aus. Gemischte Fahrt-IDs,
  doppelte Videopositionen, nicht monotone Fahrtzeiten, zu kurze Spannen und
  fehlender Konsens schlagen geschlossen fehl; hohe Drift oder hohe
  Restfehler verlangen eine manuelle Prüfung. Videoimport, Vision-Erkennung,
  automatische Ankeranalyse und gespeicherte manuelle Feinjustierung sind
  vorhanden; reale Action-5-Pro-Langzeitclips fehlen.
- [~] Action-5-Pro-Video über den iOS-Dateiauswahldialog öffnen und mit AVFoundation prüfen: Dauer, orientierte Auflösung, nominelle Bildrate, Codec, Dateigröße, Aufnahmedatum und vorhandene Timecode-Tracks werden ohne Kopie/Änderung des Originals validiert und angezeigt. Mehr als 60 fps oder fehlender Timecode verweisen sichtbar auf Start-/End-QR; reine Policytests decken Timecode, fehlenden Timecode, 120 fps und ungültige Metadaten ab. Ein bestätigter `RideVideoLink` speichert inzwischen eine widerrufbare Dateien-/iCloud-Leseberechtigung; Fotos-Auswahl, echte Action-5-Pro-/OTG-Dateien und Geräteabnahme fehlen.
- [~] QR-Codes werden mit Apple Vision aus höchstens 240 begrenzten
  Videoframes erkannt: Anfang und Ende werden im Halbsekundentakt, lange
  Mittelteile adaptiv in Stichproben geprüft. Ausschließlich strikt validierte
  Streckenschmiede-Nutzdaten werden übernommen, wiederholte Frames desselben
  Codes auf den frühesten PTS dedupliziert, Codes verschiedener Fahrten
  sichtbar getrennt und mindestens zwei plausible Anker direkt mit dem
  robusten Offset-/Driftkern ausgewertet. Der reine Scanplan-/Deduplizierungs-
  und Alignmenttest ist vorhanden; echte Action-5-Pro-Clips, Licht-/Winkel-
  und lange Checkpoint-Abnahme fehlen.
- [~] `RideVideoLink` speichert Fahrt-ID, widerrufbare Medienreferenz,
  begrenzte Metadaten, Anker, Offset, Drift, Restfehler und Qualitätsstufe
  versioniert und atomar. Mehrere Fahrt-IDs, unbekannte lokale Fahrten und
  unplausible Anker werden nicht verknüpft. Fahrtdetails zeigen die Links und
  lösen sie nach Bestätigung, ohne das Original zu löschen. Die verknüpfte
  Wiedergabe stellt das Bookmark wieder her, bildet Video-PTS mit Offset/Drift
  auf Fahrtzeit ab und führt Kartenpunkt, Tempo, Höhe, Puls, Trittfrequenz,
  Leistung und Temperatur mit. Eine getrennte manuelle Offsetkorrektur lässt
  sich in 0,1-Sekunden-Schritten bis ±30 Sekunden sofort vorprüfen,
  ausdrücklich speichern und zurücksetzen, ohne QR-Alignment oder
  Originalvideo zu verändern. GPS-Lücken über 15 Sekunden sowie Videozeit
  vor/nach der Fahrt werden sichtbar und nicht interpoliert. Echte
  Action-5-Pro-/iCloud-Wiedergabe, optische Synchronität und
  Berechtigungswiederherstellung müssen auf dem iPhone geprüft werden.
- [~] FIT-Export für DJI Mimo schreibt Fahrtzeit, Position, Distanz, Höhe,
  Geschwindigkeit, Puls, Kadenz, Leistung und Temperatur, soweit vorhanden,
  in eine standardkonforme Cycling-Activity; interne Struktur-/CRC-Tests und
  die unabhängige Dekodierung mit dem offiziellen Garmin FIT JavaScript SDK
  sind Release-Gates. Echter Import in DJI Mimo mit Action-5-Pro-Workflow fehlt.
- [ ] DJI GPS Bluetooth Remote Controller als offiziell unterstützten externen Start-/Stop-/GNSS-Weg dokumentieren und mit echter Hardware testen.
- [ ] Geräte-API und Lizenz-/Netzwerkanforderungen weiter prüfen; keine geratenen Bluetooth-/WLAN-Kommandos senden. Direkte Streckenschmiede-Steuerung bleibt optional.
- [ ] Aufnahme starten/stoppen, Status, Akku und Speicher aus Streckenschmiede nur anzeigen/steuern, wenn das Gerät dies über eine belastbar nutzbare Schnittstelle erlaubt.
- [ ] Timecode-Grenzen testen: über 60 fps und Pre-Rec benötigen den optischen QR-Fallback.
- [~] Kamerazeit und Fahrtzeit synchronisieren; gespeicherter Offset/Drift und
  GPX-/Sensor-Timeline treiben inzwischen die verknüpfte Wiedergabe. Eine
  begrenzte, rücksetzbare und atomar gespeicherte manuelle Feinjustierung ist
  vorhanden; mehrere segmentierte Clips und reale Action-5-Pro-Abnahme fehlen.
- [ ] Kameraausfall darf Fahrt, Navigation und Sensoraufzeichnung niemals beenden.
- [ ] Optionalen Cockpit-Feldtyp **Kamera** für eine rückwärts gerichtete Videoquelle über einen getrennten `CameraPreviewAdapter` entwickeln. Das Feld erscheint nur bei einer dokumentierten, autorisierten und hardwaregeprüften Quelle, muss Latenz/Verbindungsabbruch sichtbar machen und darf die GPS-Schutzzone nie überdecken; keine undokumentierte DJI-BLE-/WLAN-Auslese.

## P2 – RLV / Real-Life-Video

- [x] RLV-Formatlandschaft, portablen MP4+GPX-Korridor sowie Tacx-RLV/PGMF-Blöcke und Lizenzgrenzen in `Streckenschmiede/RLV_COMPATIBILITY.md` dokumentiert.
- [ ] Portable RLV-Paare importieren: gleichnamiges MP4/AVI plus GPX mit Zeit und Höhe; H.264/H.265 zuerst.
- [ ] Video-/GPX-Offset sowie Drift mit denselben QR-/Timecode-Ankern wie Action 5 Pro bestimmen.
- [ ] Tacx `.rlv`/`.pgmf` defensiv lesen, MIT-Hinweise erhalten und mit eigenen/lizenzierten Referenzdateien gegen Incyclist sowie GoldenCheetah prüfen.
- [ ] Steigungen ausschließlich über `TrainerCore`, FTMS-Fähigkeiten, Wertebereiche und Not-Stopp anwenden.
- [ ] Tacx-Export erst nach Roundtrip-Nachweis; fremde RLV-Videos nie ungefragt kopieren oder verteilen.

## Qualität, Datenschutz und Veröffentlichung

- [~] CI-Selbsttests decken Sitzungszustände, getrennte Zeiten, GPS-Sprungfilter, atomare Relaunch-Wiederherstellung samt Sensorwerten, BLE-/FTMS-Sensorfrische und -Plausibilität, Sensor-zu-GPS-Zuordnung und GPX-Roundtrip, robuste GPS-Steigung mit Mindestweg, positiver/negativer Neigung, Genauigkeits-/Plausibilitätsgrenze und GPS-Lücke, dauerhafte Vordergrund-Liveposition versus Hintergrund-Aufzeichnung, Auto-Pause einschließlich manuellem Vorrang, die ausschließlich für eine aktive Vordergrundfahrt erlaubte Display-Wachhaltepolicy, Fahrradprofil-Roundtrip/Radumfang, Fahrtenhistorie einschließlich sicherem GPX-Löschen, Fahrtdetailreihen mit Tracksegment-, Zeit-, Distanz-, Sensorgrenz- und Reduktionsfällen, Zeitraumstatistik mit Grenzen, Buckets, gewichteten Summen und Rekorden, TCX-/CSV-Export und -Import mit Segment-, Namespace-, Sensor-, Roundtrip-, Fehler- und Dateischreibfällen, FIT-Export mit Struktur, CRC, Segment-Runden, Sensorwerten, geschlossenen Fehlerfällen und unabhängiger Dekodierung durch Garmins offizielles FIT JavaScript SDK sowie FIT-Import mit Export/Import-Roundtrip, Segment-, Sensor-, CRC- und Strukturfehlerfällen, Cockpit-Feldzahl/-Typografie und Quellenklassen, lokale Musikdateifilterung, Traversal-Abwehr, Deduplizierung, natürliche Sortierung und Bibliotheksgrenze, Routenfortschritt/Restwerte/Manöver/Querabstand einschließlich deutscher/englischer Manöversymbole und neutralem Fallback, getrennte Kartenwahl und ausdrückliche Routenstartbestätigung, zustandsbehafteten monotonen Fortschritt an einer sich selbst kreuzenden Route samt GPS-Lücken-Wiederaufnahme, zeitlich entprellte Abweichung mit Hysterese, GPS-Lücke und nicht monotonem Zeitstempel, kontrollierte Neuberechnungsverzögerung/-drosselung samt geschlossenem Providerverhalten und Erhalt noch offener Zwischenziele, begrenzte Abweichungshaptik und Sprachansagen mit Distanzschwellen/Einmaligkeit/Deaktivierung, geordnete Mehrfach-Zwischenziele einschließlich Altformat-Migration, Obergrenze, Sortieren und Einzellöschen, atomaren Roundtrip und Validierung der aktiven Route einschließlich Provider-/Profilkennung, OSM/Valhalla-Profile, Fahrradtyp-Zuordnung, Polyline6, Alternativen, Manöver, Endpunktvalidierung und beschädigte Antworten, validierte und atomar persistierte Kartenmarker einschließlich Neunummerierung und Erhalt fremder Marker, ausschließlich sichere vollständig aufgelöste HTTPS-Kachel-URLs, BLE-/FTMS-Paketparser einschließlich Gesamtenergie, Energieraten, MET und Zeitfeldern samt reservierter Ungültigwerte, den defensiven Click-V2-Protokoll-/Sitzungs-/Gangwunsch-Kern sowie Kamera-Sync-Nutzdaten einschließlich Manipulations-/Datenschutzfällen, die garantierte QR-Vorlauf-/Belichtungsdauer, die Zeitanker-Erzeugung exakt am Belichtungsbeginn und robusten Offset-/Drift-Fit mit Ausreißer-, Konsens- und Fehlordnungsfällen ab; reale Sensoraufzeichnung sowie FIT-Drittanbieter-/DJI-Mimo- und OSM-Routingtest auf dem iPhone fehlen.
- [~] Der Apple-Build startet den Outdoor-Hauptreiter auf einem iPhone-Simulator mit gesetzter Testposition, erzeugt einen echten Screenshot und veröffentlicht ihn als Build-Artefakt sowie `ui-outdoor.png` zur visuellen Prüfung. Automatisierte Screenshots für Indoor, Einstellungen, Routenplaner, Navigation und Wiederherstellung fehlen.
- [~] Ein gebündeltes ausführliches Changelog ist in Einstellungen sichtbar und nennt Funktionsstände, signierte Referenzstände und offene Hardware-/HealthKit-Grenzen. Automatische Prüfung des eingebetteten Ressourcenstands und eine eigene Changelog-Ansicht im Simulator-Screenshot fehlen.
- [x] Der signierte Release-Job besitzt nach den belegten Timeouts von Build 111 und 141 eine 90-Minuten-Grenze, verwendet für Geräte-Compile und Archiv denselben Derived-Data-Pfad und behandelt nur die zusätzlichen Diagnose-Uploads fehlertolerant. Build 141 bestand Fahrtdetail-Referenztest, Simulator und unsigned Geräte-Compile, wurde jedoch nach 60 Minuten im noch laufenden signierten Archiv korrekt abgebrochen und veröffentlichte nichts. Build 137 bestand einschließlich robuster GPS-Steigung, kontrollierter Neuberechnungsverzögerung/-drosselung mit Erhalt offener Zwischenziele, entprellter und auf 30 Sekunden begrenzter Abweichungshaptik, begrenzter iPhone-Sprachführung, deutscher/englischer Manöversymbolklassifizierung mit neutralem Fallback, zustandsbehaftetem Kreuzungs-/Schleifenfortschritt, geordneter Mehrfach-Zwischenziele, Wegpunktverwaltung, Kartenmarker-, Routenabbruch-, Kamera-Alignment-, Click-Kern- und SensorHub-Tests, Simulator samt Screenshot, unsigned Geräte-Compile, Apple-Signierung, IPA-Export sowie OTA-/Pages-Deployment vollständig; der Signaturpfad bleibt bei einem Fehler zwingend geschlossen.
- [ ] Reale iPhone-Testfahrten: mindestens 30 und 120 Minuten, Display an/aus, Hintergrund, Telefonat, Bluetooth-Abbruch, GPS-Lücke und Akkumessung.
- [ ] Reale Watch-Testfahrt mit gespiegelter Session und anschließendem Health-/Fitness-Nachweis.
- [ ] Barrierefreiheit, VoiceOver, Kontrast, Dynamic Type und Bedienung mit Handschuhen prüfen.
- [ ] Standort- und Gesundheitsdaten standardmäßig lokal; kein Tracker, keine Werbung, kein Zwangskonto.
- [ ] OSM-Attribution und Providerbedingungen in Karte, App und Dokumentation einhalten.
- [x] Signierter Geräte-Build für den aktuellen Referenzstand 2.13.2 (Build 113) mit Apple-Code-Signatur, eingebettetem gültigem Profil und arm64 in CI-Lauf 113 geprüft; das ersetzt keine echte Installation oder Fahrt.
- [x] OTA-Manifest, IPA-URL, HTTPS-Abruf, Hash und dynamischer Installationslink für 2.13.2 (Build 113) nach Deployment erneut geprüft. Die öffentliche IPA ist 4.376.638 Byte groß; Bundle `de.p1337.LoRaLab`, Version/Build und SHA-256 `a7273597b6c17d3377736253fbb401ffbcd0786bb1c0010092e0f8d325b7451e` stimmen zwischen Paket, Manifest und `release.json` überein.
- [x] Aktueller signierter Referenzstand 2.26.0 (Build 137): CI-Lauf 137 bestand Syntax, alle Selbsttests einschließlich robuster GPS-Steigung, kontrollierter Neuberechnung, entprellter/gedrosselter Abweichungshaptik, begrenzter Sprachführung, zustandsbehaftetem Kreuzungs-/Schleifenfortschritt, GPS-Lücken-Wiederaufnahme und geordneter Mehrfach-Zwischenziele, Simulator, Geräte-Compile, Archiv, Apple-Code-Signatur, Export und Pages. Der erneute öffentliche Abruf bestätigte 4.566.233 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, ausführbare App, Changelog, Manifest/Installationslink und SHA-256 `633ae3ada92e560a26b337bcb32af3a9f6ff8f72a0e42f04fcb984f433787a2b`; reale iPhone-/Steigungs-/Haptik-/Audio-, Kreuzungs-/Mehrpunktnavigation-, Click-/D100- und Kamera-Hardwareabnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.28.0 (Build 140): CI-Lauf 140 bestand Syntax, alle Selbsttests einschließlich lokaler Audioformat-/Pfad-/Deduplizierungs-/Sortier-/Grenzfälle, Simulatorstart, Geräte-Compile, Background-Audio-Info.plist, Archiv, Apple-Code-Signatur, Export und Pages. Der erneute öffentliche Abruf bestätigte 4.641.737 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `9fc51c43b30cb4789bc57425fbb886c25d3e15fef904eb9e49ed6895639514b2`; reale iCloud-/Dateien-, Hintergrund-, Sperrbildschirm-, Bluetooth-/Headset- und Navigationsansagen-Abnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.29.0 (Build 142): CI-Lauf 142 bestand Syntax, sämtliche Referenztests einschließlich Fahrtdetail-Tracksegmenten, Zeit/Distanz, Sensorgrenzen und Reduktion, Simulatorstart, unsigned Geräte-Compile, Archiv, Apple-Code-Signatur, Export und Pages. Der erneute öffentliche Abruf bestätigte 4.674.499 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog mit Dateien-/iCloud-MP3-Player, Manifest/Installationslink und SHA-256 `dd1c44856554bf22ce97402e88f0c5640149aa0167d868a694f2776dda8f0005`; echte iPhone-Diagramm- sowie iCloud-/Dateien-, Hintergrund-, Sperrbildschirm-, Bluetooth-/Headset- und Navigationsansagen-Abnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.30.0 (Build 143): CI-Lauf 143 bestand Swift-Syntax, sämtliche Referenztests einschließlich Zeitraumgrenzen, inklusive freie Endtage, Tages-/Monats-Buckets, gewichtete Summen und persönliche Rekorde, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.713.930 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Background-Modi, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `398bf9b4d5577cc75d2f077b8b355f65e6c1d001d8ffd4b710a3a6935cfcf990`; echte iPhone-Statistik-/Dynamic-Type-/VoiceOver- sowie iCloud-/Dateien-/Headset-Abnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.31.0 (Build 146): CI-Lauf 146 bestand Swift-Syntax, sämtliche Referenztests einschließlich TCX-/CSV-Segment-, Sensor-, Fehler-, XML- und atomaren Schreibfällen, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.728.633 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Background-Modi, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `c632a3cf1a9503b3655fe46de9e95ff3e53c9c8d5af69d500218aa0a88f45cc9`; echter TCX-/CSV-Drittanbieter-, iCloud-/Dateien-/Headset- und iPhone-Test bleibt offen.
- [x] Aktueller signierter Referenzstand 2.32.0 (Build 148): CI-Lauf 148 bestand Swift-Syntax, sämtliche Referenztests einschließlich TCX-Activity/Course, Namespace-Präfixen, Segmenten, bekannten Sensorwerten, CSV-Export/Import-Roundtrip und geschlossenen Fehlerfällen, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.744.069 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, GPX-/TCX-/CSV-Dokumenttypen, Background-Modi, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `749a4a6099c585b0a3168ef0f9545f4594a33def40e5e870bb578f8ece2c5bb4`; echter TCX-/CSV-Drittanbieter-, iCloud-/Dateien-/Headset- und iPhone-Test bleibt offen.
- [x] Aktueller signierter Referenzstand 2.33.0 (Build 150): CI-Lauf 150 bestand Swift-Syntax, sämtliche Referenztests einschließlich FIT-Header/-Länge, beider CRCs, Standardnachrichten, Segment-Runden, Sensorwerten und geschlossenen Fehlerfällen sowie die unabhängige Integritäts-/Inhaltsdekodierung durch Garmins offizielles FIT JavaScript SDK 21.217.0, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.753.116 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Background-Modi, eingebettetes Profil, Mach-O, CodeResources, Changelog mit FIT-Export, Manifest/Installationslink und SHA-256 `1aca3a1ad82474311a33f13616066450c40ace41ae49e295a42f2e71154de7b4`; echter DJI-Mimo-/FIT-Drittanbieter-, iCloud-/Dateien-/Headset- und iPhone-Test bleibt offen.
- [x] Aktueller signierter Referenzstand 2.34.0 (Build 152): CI-Lauf 152 bestand Swift-Syntax, sämtliche Referenztests einschließlich des durch Garmins offizielles SDK validierten FIT-Referenzexports, FIT-Export/Import-Roundtrip, Segment-/Sensorerhalt und geschlossenen CRC-/Strukturfehlerfällen, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.761.833 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, registrierten FIT-Dokumenttyp, Background-Modi, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `91d39da1e44b75670d064ed733aeaa63bd3949ac2dfda0201c2afcbd486bc1db`; echter Garmin-/Wahoo-/DJI-FIT-, iCloud-/Dateien-/Headset- und iPhone-Test bleibt offen.
- [x] Aktueller signierter Referenzstand 2.35.0 (Build 153): CI-Lauf 153 bestand Swift-Syntax, sämtliche Referenztests einschließlich stabiler Indoor-Vorlagen, FTP-Zielskalierung, Plan-/Schrittvalidierung, großer Intervall-Zeitsprünge, Pause/Fortsetzung, Überspringen, manuellem Stopp und regulärem Abschluss, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.801.124 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Background-Modi, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `98a5f7a15e8235e8ed94767ff23aa23034a1ce29a08c929c5fc54a6c1ca90206`; echte iPhone-, D100-/ERG-, iCloud-/Dateien-/Headset-Abnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.37.0 (Build 155): CI-Lauf 155 bestand Swift-Syntax, sämtliche Referenztests einschließlich positionsrichtigem Einfügen gezogener Routenpunkte, eindeutigem Zielaustausch mit Erhalt aller Zwischenziele und unabhängiger Wegpunkte, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.858.702 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/Installationslink und SHA-256 `0d972f76be2afe2d57456efb59f6c1320f2a96dd1e631b1c9dd66f940b0eb77d`; echte iPhone-Ziehgesten-/Mehrpunktnavigation-/Dynamic-Type-Abnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.38.0 (Build 156): CI-Lauf 156 bestand Swift-Syntax, sämtliche Referenztests einschließlich der geschlossenen Display-Wachhaltepolicy, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.862.749 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog, Manifest/dynamischen Installationslink und SHA-256 `1c923a5873c058ec6ae72b529c9334e8e3c71a282ef39998b47c7dd0b082d948`; echte iPhone-/Akkulaufzeit-/OLED-Abnahme des Wachhaltens bleibt offen.
- [x] Aktueller signierter Referenzstand 2.39.0 (Build 157): CI-Lauf 157 bestand Swift-Syntax, sämtliche Referenztests einschließlich der geschwindigkeits- und manöverabhängigen Auto-Zoom-Policy mit vier Annäherungsstufen und ungültigen Distanzen, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.863.889 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink und SHA-256 `161fa13b1d6321fa784e9d9787f864e4dd120887c10897790fa68bf709583cc1`; die echten iPhone-Navigationsübergänge und die Kartenruhe bleiben offen.
- [x] Aktueller signierter Referenzstand 2.40.0 (Build 159): CI-Lauf 159 bestand Swift-Syntax, sämtliche Referenztests einschließlich des OSM/Valhalla-Providers mit drei Fahrradprofilen, Fahrradtyp-Zuordnung, Mehrpunktgrenzen, Polyline6, Alternativen, deutschen Manövern, Provider-/Profilpersistenz, HTTPS-Endpunktvalidierung und beschädigten Antworten, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.919.125 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink und SHA-256 `57b5557558f5c2225b4ff342df1eae5c3d39ba072e14f0fadb2f1483319d8bc9`; reale OSM-Navigation auf dem iPhone und ein belastbarer Produktions-Routingdienst bleiben offen.
- [x] Aktueller signierter Referenzstand 2.41.0 (Build 160): CI-Lauf 160 bestand Swift-Syntax, sämtliche Referenztests einschließlich der Kamera-Videoprüfpolicy für Timecode, fehlenden Timecode, 120 fps und ungültige Metadaten, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.947.942 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, CodeResources, Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink und SHA-256 `7b79a941b39c082d0c8350cc08c98589eda783b4e79402f6900fdf9941b0f6b3`; echte Action-5-Pro-Datei-/Fotos-/OTG-, Vision-QR- und Fahrtverknüpfungsabnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.42.0 (Build 161): CI-Lauf 161 bestand Swift-Syntax, sämtliche Referenztests einschließlich des begrenzten Kamera-QR-Scanplans mit Randabdeckung, 240-Frame-Obergrenze, Deduplizierung und Alignmentübergabe, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 4.989.429 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink und SHA-256 `dab156d1fc8b2785af5e4678d9da15c80c6b3ff622d5fe16355f0f58482046d6`; echte Action-5-Pro-Datei-, Licht-/Winkel-, Fotos-/OTG- und Fahrtverknüpfungsabnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.43.0 (Build 162): CI-Lauf 162 bestand Swift-Syntax, sämtliche Referenztests einschließlich `RideVideoLink`-Roundtrip, Ersatz, getrennten Fahrten, Entfernen und beschädigten Daten, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 5.030.413 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink und SHA-256 `1cc1c79511336317ef1d686b440c40047e696fcf111d05ea2f9f5c10ad3408c3`; echte Action-5-Pro-/iCloud-Datei-, Berechtigungswiederherstellungs- und zeitgekoppelte Wiedergabeabnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.44.0 (Build 163): CI-Lauf 163 bestand Swift-Syntax, sämtliche Referenztests einschließlich zeitgekoppelter Action-Video-Offset-/Drift-Abbildung, GPX-/Sensorinterpolation, sichtbarer GPS-Lücken und Rand-/Fehlerfällen, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 5.065.857 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, eingebettetes Profil, Mach-O, Changelog, Drittanbieterhinweise, Manifest/dynamischen Installationslink und SHA-256 `4c31793b250c12a605a3c2d21640b98db2809fd697eb19ddf1427729fa0c08d2`; echte Action-5-Pro-/iCloud-Datei-, Berechtigungswiederherstellungs- und optische Wiedergabeabnahme bleibt offen.
- [x] Aktueller signierter Referenzstand 2.45.0 (Build 164): CI-Lauf 164 bestand Swift-Syntax, sämtliche Referenztests einschließlich Sensorfrische/-plausibilität, Zuordnung zum GPS-Punkt, atomarer Relaunch-Wiederherstellung und GPX-Sensor-Roundtrip, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 5.071.520 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Manifest/dynamischen Installationslink und SHA-256 `9d522cb375ae7a974de7feeed6ad06c4652288f2c92551f5342f7e1aec82cb21`; echte Brustgurt-/Kadenz-/Leistungs-/Temperatur-/FTMS-Aufzeichnung auf dem iPhone bleibt offen.
- [x] Aktueller signierter Referenzstand 2.46.0 (Build 166): CI-Lauf 166 bestand Swift-Syntax, sämtliche Referenztests einschließlich begrenzter manueller Action-Video-Offsetkorrektur, wirksamem Offset und Store-Roundtrip, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 5.082.863 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Manifest/dynamischen Installationslink und SHA-256 `c075febb2012a74bd84d6b2a1760c1ae873d0057820a8ff69a988510ddc076b1`; echte Action-5-Pro-/iCloud-Wiedergabe, Berechtigungswiederherstellung und optische Synchronität auf dem iPhone bleiben offen.
- [x] Aktueller signierter Referenzstand 2.47.0 (Build 167): CI-Lauf 167 bestand Swift-Syntax, sämtliche Referenztests einschließlich der getrennten Kartenwahl und ausdrücklichen Routenstartbestätigung mit Abbruch-/Entwurfsfällen, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 5.088.560 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Manifest/dynamischen Installationslink und SHA-256 `66643338aece612a5d2911202e731f9f64403c41aea9fba9c8570dfd447857c7`; echte iPhone-Bedienung und Navigationsfahrt bleiben offen.
- [x] Aktueller signierter Referenzstand 2.48.0 (Build 168): CI-Lauf 168 bestand Swift-Syntax, sämtliche Referenztests einschließlich vollständiger FTMS-Energie-/MET-/Zeitdekodierung, reservierter Ungültigwerte und des neuen Kalorien-Cockpitfelds, Simulatorstart samt Screenshot, unsigned Geräte-Compile, Profil-/Identitätsprüfung, Archiv, Apple-Code-Signatur, IPA-Export und Pages. Der erneute öffentliche Abruf bestätigte 5.090.424 Byte, Bundle `de.p1337.LoRaLab`, Version/Build, Manifest/dynamischen Installationslink und SHA-256 `6350175ba48beb1658b039cbeb1cba1afb6285ab2ef1f4f42864697c6bf7279f`; reale D100-Ausgabe, Trainer-Neustart sowie Outdoor-/HealthKit-Kalorien bleiben offen.
- [ ] Keine Erfolgsmeldung für Gesamtumfang vor echter Geräte-, Sensor-, HealthKit-, Signatur- und OTA-Abnahme.

## Technische Primärquellen

- Fitmeter-Mindestumfang: <https://fitmeter.net/bike/> und <https://apps.apple.com/de/app/fitmeter-bike-fahrrad-tacho/id1088672024>
- Apple Workout/Watch-Spiegelung: <https://developer.apple.com/documentation/healthkit/building-a-multidevice-workout-app>
- HealthKit-Workout-Route: <https://developer.apple.com/documentation/healthkit/creating-a-workout-route>
- HealthKit-Fahrradwerte: <https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier>
- Apple MapKit Fahrradrouting: <https://developer.apple.com/documentation/mapkit/mkdirectionstransporttype/cycling>
- Valhalla-Routingprofile: <https://valhalla.github.io/valhalla/api/route/api-reference/>
- Bluetooth-SIG Assigned Numbers: <https://www.bluetooth.com/specifications/assigned-numbers/>
- Bluetooth Fitness Machine Service 1.0.1: <https://www.bluetooth.com/specifications/specs/fitness-machine-service-1-0-1/>
- OSM-Kachelrichtlinie: <https://operations.osmfoundation.org/policies/tiles/>
