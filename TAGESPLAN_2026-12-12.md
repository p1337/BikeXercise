# BikeXercise – Arbeitsplan 12.12.2026 bis 16:00 MEZ

## Auftrag und geprüfter Ausgangsstand

Robert hat heute ausdrücklich die Fortsetzung aller noch offenen beauftragten Arbeiten und einen fertigen Stand bis 16:00 Uhr verlangt. Zusätzlich hat er Free/Pro mit drei Tagen Pro zum Einstieg, Pro-Kennzeichnung und Zugriffsschutz sowie automatische GPS-Routenberechnung beauftragt. Dieser Plan beschreibt den Arbeits- und Lieferpfad; eine Geräteabnahme oder uneingeschränkte universelle Trainerkompatibilität folgt daraus nicht.

Ausgangsbranch `streckenschmiede-ios`, Kopf `2857e4b96d3e2b45b5e543f5723dc2098099772f`; letzter veröffentlichter Code `997b5a35bb37f7640260b1ef1a842ecf6f3a3852`, Version 2.50.452. Seit diesem Release nur Dokumentation. 31 vorhandene eindeutige Hauptaufträge und 72 offene Einzelabnahmen vor der heutigen Aufnahme. Neue GPS-Anforderung erhält BX-032; Free/Pro präzisiert BX-012/BX-015. Keine Altaufgabe oder Abnahme wird entfernt.

Der bisherige Stundenplan endete am 11.12.; letzter aufgezeichneter Lauf endete um 23:40:20 MEZ. Heute Morgen wurde dieselbe Automation erneut aktiviert: 08:00, danach stündlich bis 16:00 MEZ, letzter Termin nur Abschluss/Status. Keine zweite Entwicklungsautomation. Tatsächliche Start-/Endzeiten können vom Termin abweichen; ein Termin ist kein Nachweis geleisteter Arbeit.

## Arbeitspakete und Zeitreserve

| Fenster (MEZ) | Ergebnisziel | Abhängigkeit / Nachweis |
|---|---|---|
| 07:35–08:15 | Bestand und echte Softwarelücken prüfen, Anforderungen erfassen, drei unabhängige Arbeitsbereiche beginnen | aktuelle Quellen, eindeutige IDs, Intake-Commit |
| 08:15–10:30 | Free/Pro-Kern samt 72-h-Zustand und Laufzeitprüfung, GPS-Start und automatische Routenberechnung, nachgewiesene Trainerfehler korrigieren | parallele Dateizuständigkeiten, gezielte Tests, anschließende gemeinsame Integration |
| 10:30–12:30 | Native Kompilierung/Release prüfen; unabhängige offene P0/P1-Funktionen nach tatsächlichem Codebedarf abarbeiten | keine redundanten Builds, keine bloßen Testzählungen statt Funktion |
| 12:30–14:30 | Nächste noch ausführbare Lücken, Preisstudie, Funktionsmatrix und komplette Regression des integrierten Umfangs | Testergebnisse und heutige Rückmeldungen bestimmen Reihenfolge |
| 14:30–15:00 | Keine neue große Funktion beginnen; finalen Stand integrieren und Release anstoßen | Zeit für regulär ca. 20–25 Minuten native CI plus Korrekturreserve |
| 15:00–16:00 | Buildfehler korrigieren, Signatur/Manifest/IPA/Version/Download prüfen, konkrete Übergabe | letzter tatsächlich erfolgreicher Stand, offene externe Blocker und Geräteprüfungen |

Früher fertige Pakete werden früher integriert. Falls ein Punkt länger dauert oder blockiert ist, werden unabhängig ausführbare Aufgaben bearbeitet. Der Plan wird anhand von Befunden aktualisiert; keine erfundene Prozentfertigstellung.

## Zuständigkeiten im ersten direkten Lauf

Der direkte Chat führt das erste Integrationspaket. Stündliche Läufe lesen diese Zuständigkeit vor Änderungen und bearbeiten bis zur dokumentierten Übergabe ausschließlich unabhängige Dateien bzw. konkrete Prüfungen. Keine konkurrierenden Releases.

| Bereich | Zuständigkeit | Dateien / Grenzen |
|---|---|---|
| Free/Pro-Kern, Trial und kleine Pro-Komponenten | Agent click_review; Root integriert Aufrufer | `BetaAccess.swift` und neue eigenständige Access-/Pro-Dateien; noch keine konkurrierende Änderung an IndoorWorldView oder SensorHub |
| GPS/automatische Route | Agent build_status | `IndoorWorldView.swift` ausschließlich Standort-/Routenfunktionen und deren Lifecycle; `CurrentPositionPicker.swift`, zugehöriger neuer Policy-Test |
| Trainer-Grenzen und tatsächliche Restfehler | Agent trainer_review nach konkretem Befund | `SensorHub.swift` und TrainerControlPanel nach Abstimmung; keine spekulativen Protokolländerungen |
| Gemeinsame Pro-Integration, Workflow, Dokumentation, Preisstudie | Root | Einstiegspfade/Trainingssteuerung nach Abgleich der Agentenänderungen; Veröffentlichung gebündelt |

**Stand der Zuständigkeit:** Erstes Paket im direkten Chat aktiv. Nächster Abgleich spätestens 10:30 MEZ oder bei früherem Release. Kein Anspruch auf alleinige Bearbeitung nach dem dokumentierten Abschluss dieses Pakets.

## Vollständiger Aufgabenbestand und heutige Behandlung

| IDs | Umfang | Behandlung / möglicher Abschlussnachweis |
|---|---|---|
| BX-006, BX-027, BX-030, BX-031 | Trainerlast, Click, Vergessen, kompatible FTMS-Modi | konkrete Adapter-/UI-Fehler prüfen und korrigieren; D100 und linker Click brauchen echte Gerätebestätigung |
| BX-012, BX-015 | Free/Pro, 72 Stunden, Beta-Zugang, Preisvergleich | heutiger ausdrücklicher Umsetzungsauftrag; keine echten Käufe oder verbindlichen Preise aktivieren |
| BX-032 | Standort und automatische Routenberechnung | neue konkrete Implementierung und Regression; keine erfundenen Ziele oder ungewollter Fahrtstart |
| BX-001, BX-002, BX-024, BX-025, BX-026 | Bedienung, Wege, Kamera, Höhen/Physik, Kreisel | tatsächliche Lücken gegenüber vorhandenem Code bestimmen; gemeldete Fehler vor neuer Funktion |
| BX-003, BX-021 | Bibliothek, Strecken/Varianten, Trainingshistorie | bereits integrierten Stand prüfen; echte verbleibende End-to-End-Lücken verfolgen, Originaldaten erhalten |
| BX-004, BX-028, BX-029 | Health-Import/Export, Puls/SpO2 | nur vorhandene freigegebene APIs und Entitlements; reale Datenfreigabe/Geräte bleiben erforderlich |
| BX-018, BX-019 | Outdoor-Aufzeichnung, AutoPause, Display | vorhandene produktive Pfade gezielt prüfen und konkrete Fehler korrigieren |
| BX-020 | Original-/Bestzeit-Ghost | vorhandenen Kern und fehlende Integration prüfen; keine erfundenen Vergleichsfahrten |
| BX-022, BX-009, BX-005 | Fahrer-/Radprofil und Physik | Persistenz/Geometrie/Lastabhängigkeiten prüfen; bestätigte Teilabnahmen erhalten |
| BX-007 | Indoor-Datenfelder | integrierten Stand erhalten, relevante Darstellung mit Pro/Demo-Wechsel prüfen |
| BX-008, BX-010, BX-016 | Branding, Store, native App | bisherige Downloadadresse und Daten erhalten; Free/Pro-Texte mit tatsächlichem Stand abgleichen |
| BX-013, BX-014 | Lizenzinventar und App-Store-Vorbereitung | unabhängige vorbereitende Punkte bearbeiten; keine ungeprüfte rechtliche Freigabe oder Einreichung |
| BX-017, BX-023 | Beta-Verteilung, private Quellen/separater Store | ausdrücklich vereinbarte gemeinsame Zugangs-/Verteilungsentscheidung bleibt erforderlich; Entwicklung dadurch nicht global blockieren |
| BX-011 | Schutzrechte/Zukunftsforschung | bleibt gemäß ursprünglichem Wunsch bis wirtschaftlichem Anlass zurückgestellt; keine Kosten oder Veröffentlichung vertraulicher Konzepte |

## Neue verbindliche Free/Pro-Matrix

- Free: eigene Daten, bestehender Datenexport und Outdoor-Grundfunktionen bleiben erreichbar. Indoor-Karte kann im Demo-Modus ausprobiert werden; ein verbundener Trainer darf diese Grenze nicht aufheben.
- Pro einschließlich gültiger 72-Stunden-Testphase und nachgewiesen berechtigter kostenloser Beta: echte Indoor-Fahrt mit Sensoren/Trainer, Karten-Nachfahrt und deren Trainingslast. Weitere bereits beauftragte Pro-Umfänge werden mit derselben zentralen Berechtigung verknüpft; keine beliebigen neuen Paywalls für eigene Daten.
- Gesperrte Funktion bleibt erkennbar: abgeschwächt grün, kleines `PRO`, kurzer Hinweis „Diese Funktion ist nur für Pro.“ Aktive Funktionen bleiben normal bedienbar. Kennzeichnung ergänzt Text und Accessibility.
- Berechtigung an allen Einstiegspfaden und bei Modus-/Verbindungs-/Berechtigungswechsel prüfen. Ablauf beendet reale Steuerung über vorhandene sichere Stop-/Recoverypfade; keine stillschweigende Fake-Sensormessung und kein unkontrollierter Lastsprung.
- Reguläre einmalige 72 Stunden und unbegrenzte ausdrücklich berechtigte Beta bleiben getrennt. Keine lokale Checkbox als Kaufnachweis. Ein rein lokaler Testzeitraum kann gegen Uhr-/Installationsmanipulation gehärtet werden, ist aber ohne verifizierte Store-/Serveridentität kein Beweis „einmal pro Person“. Diese Grenze im Ergebnis offen dokumentieren.
- Preisstudie liefert Daten, Annahmen, Deckungsbeitragsrechnungen und Testvorschlag. Sie schaltet keine Abbuchung frei.

## Abnahmekriterien und Abschluss

Gezielte automatisierte Regressionen müssen echte Produktionspfade oder deren unverändert verwendete Policy abdecken. Native iOS-Kompilierung, Signatur und erreichbarer Download werden vor „veröffentlicht“ geprüft. Reale Trainerwirkung, iPhone-GPS-/UI-Bedienung und Health-Berechtigungen benötigen Robert bzw. entsprechende Hardware. Vollständige offene Liste: [ABNAHME_OFFEN.md](ABNAHME_OFFEN.md). Keine Abnahme wird durch Zeitdruck, CI oder Schweigen geschlossen.

## Aufnahme der nächsten vollständigen Funktionspakete – vor Implementierung

Robert hat während des heutigen Laufs nochmals ausdrücklich verlangt, alle neuen Änderungen und die bisherige TODO abzuarbeiten und den Release zu planen. Die Quellprüfung findet drei große noch fehlende produktive Verbindungen, die nicht als bloße Geräteabnahme bezeichnet werden dürfen. Diese Arbeit wird parallel zur Prüfung des ersten Pakets begonnen; zuerst benutzbare End-to-End-Funktionen, keine weiteren isolierten Entwürfe ohne Verbraucher.

### BX-003/BX-021 – Bibliothek, Varianten und Streckenübersicht

Bestehender Auftrag enthält ausdrücklich manuelles Zusammenführen/Trennen, spätere Zuordnung, konservative Variantenbündelung und optionale Weltkarte. Aktuell fehlen transaktionale Mehrfachzuordnung und ihre Oberfläche, dauerhafte Konsolidierung vorhandener automatischer Gruppen und die gemeinsame Karte. Geplant: nichtdestruktive Gruppenverwaltung mit gespeicherter manueller Herkunft; bewusst getrennte Fahrten bleiben bei späterer automatischer Indexierung getrennt. Danach konservative richtungs-/abdeckungsbezogene Variantenprüfung und begrenzte lokale Weltkartendarstellung mit Auswahl konkreter Fahrten. Originaldateien, Einzel-IDs, Video- und Trainingsbezüge bleiben erhalten. Separate datensparsame GPX-Streckenkopie aus erlaubten Koordinaten/Höhen/Segmentgrenzen; Originalexport bleibt getrennt.

Zuständigkeit Agent trainer_review: UnifiedRideLibrary.swift, UnifiedRideStore.swift nur Mitgliedschafts-/Bibliotheksbereiche, neue Bibliotheks-/Karten-/Exportdateien und gezielte Tests. Keine Änderung an Health-Checkpointtabellen oder IndoorWorld. Vor Änderungen dieselben Abfragen für alte Mitgliedschaften, absichtliche Trennung, Rollback/Neustart, Umleitung/Gegenrichtung/Parallelweg und unveränderte Originale testen. Vorhandene BX-003/BX-021-Abnahmen bleiben offen.

### BX-020 – sichtbarer Original- und Bestzeit-Ghost

Der atomare Snapshot der konkret ausgewählten historischen Fahrt ist bereits integriert; produktiver Ghost-Kern, Referenzauswahl und Karten-/Abstandsverbraucher fehlen. Geplant: aus tatsächlichen Zeit-/Distanzreihen der ausgewählten Originalfahrt und gültiger vergleichbarer Bestfahrt eine Referenz erstellen. Gleiche Richtung, vollständige Start-/Zielabdeckung und gleiche Vergleichszeitbasis verlangen; Gegenrichtung, kürzere Variante, fehlende Zeiten, Segmentlücken und unklare Pausen nicht als Bestzeit nutzen. Original und Bestzeit gleichzeitig unterscheiden; identische Referenz als „Original · Bestzeit“ zusammenfassen. Kein aus Gesamtdauer erfundenes Bewegungsprofil. Gemeinsamer Zustandskern für Pause, Fortsetzen, Neustart und Referenzende; sichtbare Marker und Live-Differenzen in tatsächlich angeschlossenen Nachfahransichten. Fehlende Referenzen verständlich anzeigen, Nachfahrt bleibt möglich.

Zuständigkeit Agent build_status: neue Ghost-Policy/Referenz-/Darstellungsdateien und Tests; IndoorWorldView erst nach Roots Freigabe der Pro-Integration. Outdoor-Aufrufstelle im großen Hauptview mit Root abstimmen; keine konkurrierende Änderung an RideTracker/Health. Bestehende BX-020/T01 bleibt maßgeblich; neu publizierten echten Umfang und offene Unterfälle genau nennen.

### BX-004 – tatsächlicher automatischer Health-Export

Vorhandene Reconciliation-, SQLite-Checkpoint- und Coordinator-Kerne haben bislang keinen produktiven Health-Schreibadapter/Caller. Geplant: echte HealthKit-Adapter für vorhandene eindeutige Exportkennung, verifizierbare Workout-/Route-Reconciliation und idempotente Wiederholung; positiv gespeicherte Herkunft einer tatsächlich als Outdoor-Radfahrt gestarteten Sitzung plus vorhandener vollständiger Rohgeschwindigkeitsnachweis, strikt unter 70 km/h. Unklare Alt-/Demo-/Auto-/Testfahrten nicht nachträglich als echte Radfahrt klassifizieren. Bestehende Fahrten/Checkpoints und importierte Health-Originale erhalten. Schreibautorisierung über iOS und verständliche Einstellung; keine Schreibfreigabe aus leerer Leseliste ableiten. Fehlgeschlagene Workout-/Routenstufen getrennt fortsetzen. Scheduler bei Abschluss und im Vordergrund; keine garantierte Hintergrundzustellung ohne tatsächlich passendes signiertes Entitlement. NSHealthUpdateUsageDescription ergänzen. Keine Änderung am Signierungsprofil.

Zuständigkeit Agent click_review nach Abschluss des Pro-Reviews: HealthExport-Adapter/Scheduler und eigene neue Tests; Herkunfts-/Finalisierungsanschluss mit Root abstimmen. UnifiedRideStore-Mitgliedschaftscode bleibt beim Bibliotheksagenten. Vor Veröffentlichung echte native Health-API-Kompilierung und gezielte Reconciliation-/Deduplizierungstests; reale Health-Schreibfreigabe und Sichtkontrolle auf Roberts iPhone bleiben erforderlich. BX-004/T01/T06/T07 und vorhandene weitere Fälle bleiben offen.

### BX-014 – unabhängige Release-Vorbereitung

Root inventarisiert tatsächlich genutzte Required-Reason-APIs und ergänzt ein entsprechend begrenztes Privacy-Manifest samt Bundleprüfung. Kein ungeprüfter No-Collection-/Datenschutznachweis. Öffentliche Datenschutzerklärung, verifizierter Verantwortlicher/Kontakt, StoreKit-Produkte, verifizierter Store-Trial, App-Store-Verteilung und Einreichung bleiben konkrete separate Voraussetzungen des kommerziellen Releases. Der heutige bestehende Ad-hoc-Kanal wird unverändert für die Geräteprüfung verwendet.

Diese Pakete sind vor Beginn dokumentiert. Bei Konflikten mit dem ersten Paket oder laufender CI zuerst den letzten gemeinsamen Head abgleichen. Nicht abgenommene Funktionen bleiben offen, auch wenn Code und Build fertig sind.


### BX-006 – persistente Trainer-Recovery, bestätigte Lücke

Quellprüfung: Die laufende Stop-Sperre und ursprüngliche Trainer-ID liegen bisher ausschließlich im RAM. Nach Prozessneustart fehlt damit der Nachweis eines noch unbestätigten Stopps. Root ergänzt ein kleines atomares, synchron geschriebenes Journal vor tatsächlichen Start-/Lastbefehlen und beim Übergang in manuelle Recovery. Bei Neustart wird ausschließlich die Sperre des ursprünglichen Trainers wiederhergestellt, niemals Steuerung/Last oder ein automatischer Wiederanlauf. Löschen nur nach passendem bestätigtem Stop oder ausdrücklich bestätigtem manuellen Stop am selben wiederverbundenen Gerät; Vergessen, Pause, Profilwechsel und Trennung löschen sie nicht. Speicherfehler blockieren neue Start-/Lastbefehle, aber keinen Stop. Tests im unveränderten produktiven Adapter plus isolierter Dateipersistenz: Neustart in Start-/Ziel-/Stopphase, Fremdgerät, beschädigte Datei, Speicherfehler, verspätete ACKs, Vergessen und erlaubter neuer expliziter Start. Bestehende Geräteabnahmen bleiben erforderlich.

**Erstes Paket publiziert:** Code e6a206bb42750e05fb778570a695f03a087239c8; native Prüfung Build 453 läuft. Die drei End-to-End-Agenten bearbeiten nun Bibliothek, Ghosts und Health gemäß obiger Zuständigkeit; Root hält Workflow, persistente Trainer-Recovery und Privacy-Ressource. Keine konkurrierenden Releases durch stündliche Läufe.


### BX-014 – tatsächliche SDK-Lücke und deren Umsetzung

Die nativen Logs von Build 453 belegen Xcode 16.4 / Build 16F6. Aktuelle Apple-Einreichungen verlangen mindestens Xcode 26 mit iOS-26-SDK; das bestehende iOS-17-Deploymentziel erfüllt die heutige Untergrenze. Der primäre GitHub-Runner-Katalog für `macos-15-intel` führt Xcode 26.3 als bereits installiert. Das nächste integrierte Paket wählt deshalb ausschließlich für seinen CI-Job `DEVELOPER_DIR=/Applications/Xcode_26.3.app/Contents/Developer`, prüft Toolchain/SDK tatsächlich und behält Swift-Sprachmodus 5 sowie alle bestehenden Bundle-/Signierungs-/Profil- und Ad-hoc-Einstellungen. Kein App-Store-Upload. Native Quellen, Regressionen und signiertes Archiv müssen mit dieser Toolchain bestehen; ein bloßer Katalogeintrag ist kein Buildnachweis.

Quellen: https://developer.apple.com/support/upcoming-requirements/ und https://github.com/actions/runner-images/blob/main/images/macos/macos-15-Readme.md, am 12.12.2026 geprüft. Die für April 2027 angekündigten Anforderungen bleiben zusätzlich als späterer Termin im App-Store-Check erhalten.


### BX-012 – echter StoreKit-Anschluss vor kommerzieller Konfiguration

Nach dem gemeinsamen Health-/Ghost-/Bibliotheks-Snapshot folgt ein vorbereiteter StoreKit-2-Anschluss: ausschließlich verifizierte aktuelle Transaktionen einer expliziten Produkt-Allowlist, Kauf-Wiederherstellung, Widerruf/Erstattung/Ablauf und Transaktionsaktualisierungen. Keine lokale Paid-Checkbox. Produktkennungen und Verkauf bleiben ohne tatsächliche Store-Einrichtung deaktiviert; Preise werden nur aus realen Store-Produkten gelesen. Bestehende Ad-hoc-72-Stunden-Testphase und berechtigte kostenlose Beta bleiben im Testkanal erhalten. Für den späteren öffentlichen Nicht-Abo-Test ist Apples dafür vorgesehenes kostenloses Non-Consumable zu berücksichtigen; eine lokale Startzeit darf nicht als verifizierter Store-Trial ausgegeben werden. Keine echte Zahlung, kein Vertrag, keine App-Store-Einreichung durch diesen Codeauftrag. Agent click_review prüft zunächst den Anschluss und die Primärdokumentation, Integration erst nach Roots Dateifreigabe. Gezielte Tests: unbekannte/unverifizierte Produkte, Widerruf/Ablauf/Upgrade, Wiederherstellung, fehlende Konfiguration und unveränderter Testkanal.

Das erste umfassende integrierte Paket erhält `[full-validation]`: Die neue positive Outdoor-Herkunft verändert Session-/Archivmodelle, und die SDK-Umstellung betrifft sämtliche nativen Pfade. Daher läuft für dieses Paket zusätzlich die bisher nur manuell ausgelöste Gesamtregression samt Simulator-/Unsigned-Diagnose. Normale kleine Folgekorrekturen behalten die normalen Gates; ein erfolgreicher Lauf ersetzt keine physische Abnahme.

## Integrationsstand 12.12.2026, 08:25 MEZ

Build 453 bestand die native App-Kompilierung, scheiterte anschließend am tatsächlichen FTMS-Adaptertest: Nach bereits bestätigt beendetem Training löste die erneute Pro-Ablaufprüfung einen überflüssigen weiteren Stop aus. Kein neuer Start wurde gesendet. Die konkrete Guard-Korrektur ist in f09084d enthalten; Build 454 hat inzwischen alle normalen automatisierten Tests bestanden und befindet sich in der anschließenden Paket-/Signierungsstrecke. Veröffentlichung erst nach Signatur/IPA/Pages-Nachweis melden.

Der stündliche Lauf um 08:00 hat außerdem erkannt, dass eine vollständige GPX-/Video-Nachfahrt im Free-Modus noch über Demo gestartet werden konnte. Das Gesamtpaket schließt diesen Pfad mit einer gemeinsamen Policy: Free darf nur die allgemeine freie Indoor-Demo starten; vollständige importierte Karten-/Videonachfahrt verlangt Pro. Start, Fortsetzen und jeder Bewegungstakt prüfen den frischen Zugriffszustand; Ablauf beendet auch eine bereits simulierte Vollnachfahrt. Stop und Zugriff auf eigene Dateien bleiben erreichbar. Matrix- und Ablaufregressionen sind aufgenommen.

Health-Export, Ghosts, Bibliothek einschließlich Gruppenverwaltung/Weltkarte/datensparsamer Streckenkopie, persistentes Trainer-Recovery und Privacy-Ressource wurden nun zur gemeinsamen nativen Prüfung übergeben. Neue Produktions- und Testdateien werden in einem unveränderlichen Commit gesichert. Swift ist im lokalen Linux-Arbeitsplatz nicht installiert; Syntax-/Schema-/Extraktionschecks werden ausdrücklich nicht als ausgeführte native Swift-Tests bezeichnet. StoreKit-Dateien in paralleler Vorbereitung gehören erst zum folgenden Paket; kein halbfertiger Adapter im aktuellen Snapshot.

Kostenfreie Marken-Vorrecherche: DPMA-/USPTO-Abfragen ohne Treffer, WIPO mit einem identischen italienischen Treffer `BIKEXERCISE`, Nr. 0000942161, Klassen 25/28/41, angezeigter Status Registered. Aktueller nationaler Rechtsstand/Verlängerung und Schutzumfang bleiben ungeklärt; keine Namensfreigabe. Vollständige Details und Asset-Herkunft in IP_AND_LICENSES.md. Keine Anmeldung, Zahlung oder öffentliche Store-Einreichung.

Die 32 Hauptaufträge und 77 offenen Abnahmen bleiben erhalten. Echte Hardware-/Health-/GPS-/UI-Nachweise und gesondert gehaltene Vertriebsentscheidungen werden nicht durch Code oder CI ersetzt. Nach Snapshot arbeiten unabhängige Folgepakete weiter: verifizierter StoreKit-Anschluss sowie belastbare Provider-/Umsetzungsprüfung für historische Wetteranreicherung BX-021.


### BX-021 – historische Wetteranreicherung, konkret geprüfter Folgeauftrag

Das 67-Dateien-Gesamtpaket ist als 379832b3c0c3725dd0d9099b7cc9cf304698a082 veröffentlicht; Build 455 ist für die vollständige native Prüfung vorgemerkt. Unabhängig davon beginnt Agent trainer_review die zuvor offene Wetterfunktion. Geprüfte Primärdokumentation: Meteostat redistribuierte Datensätze unter CC BY 4.0 einschließlich kommerzieller Nutzung, schlüssellose gzip-CSV pro Station/Jahr, UTC und bekannte Einheiten, Quellenkennung pro Feld. Die frühere indexierte BY-NC-FAQ ist kein Beleg gegen die aktuell direkt gelesene Dataset-Lizenz. Keine RapidAPI-Anmeldung, kein bezahlter Provider oder Vertrag wird eingerichtet.

Umsetzung: eigener freiwilliger Wetterabruf in den Details einer konkreten Fahrt; erst reale GPX-Zeit-/Geometrieprüfung, dann verständliche Freigabe. Globalen Stationskatalog lokal auswerten, nur Station-ID und Jahr abrufen. Keine Nutzerkoordinaten, vollständige Route, genaue Fahrtzeit, Fahrt-ID oder Gesundheits-/Sensorwerte im Request. Bis zu drei tatsächliche zeitgestempelte Streckenproben für lange Fahrten; keine erfundene historische Zuordnung bei fehlenden Zeiten. Nur tatsächlich enthaltene vergangene Stunden verwenden, Feld-Provenienz und Stationentfernung anzeigen; Modelldaten ausdrücklich kennzeichnen, fehlende Werte nicht mit Null ersetzen. Stationendaten können zeitverzögert, weit entfernt oder unvollständig sein.

Die tatsächliche öffentliche Beispielstation 10637/Jahr2024 wurde bereits ohne Nutzerkoordinaten mit HTTP200 dekodiert. Das neue globale stations.db ist ca.67,6MB; stattdessen wird der offiziell verlinkte JSON-gzip-Katalog (ca.1,04MB komprimiert/21,8MB entpackt) begrenzt geladen. Veraltete Inventory-Enddaten dürfen keine neue Fahrt ausschließen. Jede Netzantwort, Entpackung und CSV-/JSON-Verarbeitung erhält Größen-/Zeilen-/Zeitgrenzen, Abbruch und klare Fehlerbehandlung. Bereits geladene Daten lokal und atomar nach Originalrevision speichern; offline lesbar, bewusster Retry, keine ungefragte Übertragung beim Öffnen. Quellen- und Lizenzhinweise in der tatsächlichen Wetteransicht erhalten.

Dateizuständigkeit trainer_review: neue Weather-Dateien und fokussierte Tests, kleiner Einstieg in UnifiedRideLibrary.swift. Keine Änderungen an StoreKit/ProAccessStore/Main (Agent click_review), IndoorWorld/Ghost oder Signierung/Workflow (Root). System-zlib nur nach tatsächlicher nativer Kompilierung, keine neue Drittanbieterbibliothek. Tests: UTC/DST/Jahresgrenze, fehlende Stunden/Quellen, Modellmarker, ungültige Zahlen, gzip-Limit/Abbruch, Cache-/Revisionsschutz, kein Request vor Zustimmung, Request-Positivliste und fehlender historischer Zeitbezug. Reale Gerätefreigabe bleibt als Abnahme offen.

Primärquellen, am12.12.2026 direkt gelesen: https://meteostat.net/docs/license, https://meteostat.net/docs/data/timeseries/hourly, https://meteostat.net/docs/formats. Die heutige öffentliche Store-Einreichung wird dadurch weiterhin nicht freigegeben.

### BX-005/BX-007/BX-022 – überprüfte Restlücken und lokaler Profilschutz

Der konkrete Abgleich mit den bereits beauftragten Funktionen findet einen noch nicht konfigurierbaren Wirkungsgrad, eine widersprüchliche Massensummengrenze (gültige Einzelwerte konnten auf 90kg Ersatzmasse fallen) und das fehlende Indoor-Höhenprofil. Agent build_status bearbeitet diese tatsächlich offenen Softwareteile in IndoorWorldView, IndoorPowerPhysics, BikeProfile.totalMass sowie gezielten Tests. Messwerte und Originaldaten bleiben unverändert; dieselbe validierte Modellkonfiguration speist Physik/Demo/Trainerlast, ohne die gerätespezifischen Steuergrenzen aufzuheben. Die reine Höhenanzeige verwendet bestehende GPX-/DEM-Beobachtungen ohne neue Netzabfragen oder Eingriff in die Physik. Die älteren Kamera-/Kreiselprobleme werden anhand ihrer aktuellen produktiven Pfade geprüft, nicht allein anhand historischer offener Texte neu implementiert.

**Neuer belegter Speicherbefund vor Korrektur:** Health-übernommene persönliche Profilwerte und ihre Herkunft werden im bestehenden `RiderProfileStore` unter ApplicationSupport/Streckenschmiede/rider-profile-v1.json gespeichert. Anders als der bereits geschützte UnifiedRideStore-Ordner hat dieser Speicherpfad bisher keinen ausdrücklichen Backup-Ausschluss. Root ergänzt ausschließlich im RiderProfileStore einen Ausschluss dieser Datei von iCloud-Backups und den passenden iOS-Dateischutz, bei Schreiben sowie beim Laden bestehender Profile. Pfad, Identität, Werte und vorhandene Nutzerdateien bleiben erhalten; keine nachträgliche Löschung aus fremden Backups wird behauptet. Gezielte reale Dateitests auf dem nativen Runner prüfen Bytes/Reload/Resource-Flags nach atomarem Ersetzen, keine rein textbasierte Erfolgsaussage. BikeProfile.totalMass bleibt beim Agenten; Profil-Storeabschnitt bei Root.

Primärgrundlage: Apple App Review 5.1.3(ii), https://developer.apple.com/app-store/review/guidelines/; tatsächliche Quelldateien und unterschiedliche vorhandene Speicherverzeichnisse am12.12.2026 geprüft. Die öffentliche Datenschutzerklärung/Anbieterangaben bleiben davon getrennt erforderlich.

## Integrationsstand 08:46 MEZ – tatsächlich geprüfter Zwischenrelease und gezielte Folgekorrekturen

Build 454 / 2.50.454 ist nativ erfolgreich, signiert und öffentlich unabhängig geprüft: Installationsseite und versionierter Manifest-Link passen; IPA 5.137.650 Bytes, SHA-256 `c200d8588356b89ecc4654239040d27a8bd405c96f98348fe852bb9af0014dac`, interne Bundle-ID/Version/Build stimmen. CI https://github.com/p1337/BikeXercise/actions/runs/48945141794. Dies ist der erste Pro/GPS/Trainer-Zwischenstand, keine Abnahme des späteren Gesamtumfangs.

Build 455 / Commit `379832b3c0c3725dd0d9099b7cc9cf304698a082` hat Xcode 26.3 korrekt verwendet und zwei Compiler-Zeitüberschreitungen in LibraryWorldMap und SelectedRideReplayView ergeben. Die Ausdrücke werden ohne Funktionsänderung in klar typisierte Schritte aufgeteilt; folgender gemeinsamer Build muss native Kompilierung und vollständige Regression wirklich ausführen. Kein unveränderter Wiederholungsbuild und keine Veröffentlichung von 455.

Bestätigte Live-GPS-Lücke BX-001/BX-002: Ein verspäteter älterer Fix konnte bisher die sichtbare Liveposition zurücksetzen, obwohl NavigationCore ihn bereits ablehnt. Agent build_status korrigiert nur die monotone Auswahl der Liveanzeige; vollständige Aufzeichnungs-/Health-Batches bleiben erhalten. Separat ist BX-028 direkter Apple-Watch-Livepuls tatsächlich noch nicht umgesetzt: Der vorhandene Health-Leseweg ist keine Watch-Workout-Verbindung. Agent click_review klärt das passende watchOS-Target und die bestehende Signing-Grenze; kein Profil-/Zertifikatswechsel und keine Behauptung vorhandener Liveunterstützung.

Root integriert jetzt StoreKit, Wetter, Wirkungsgrad/Masse, Höhen-HUD, Profilschutz, Compiler- und GPS-Korrekturen in einem unveränderlichen Snapshot. Die Dateizuständigkeiten bleiben im direkten Chat; stündliche Läufe dürfen keinen konkurrierenden Release auslösen. Alle Hauptaufträge und bisherigen Abnahmen bleiben erhalten.

### BX-028 – vollständige Watch-Livepuls-Vorbereitung ohne Umstellung der iPhone-Verteilung

Die belegte Softwarelücke wird innerhalb des bestehenden Pulsauftrags bearbeitet. Gewählter Umfang: eigene watchOS-10+-Companion-App mit ausdrücklich durch den Nutzer gestarteter „Puls übertragen“-Workout-Session; echte Herzfrequenz und originales Messintervall über Apples iOS-17+-Workout-Mirroring. Eigene Session-/Nachrichtenidentität, Frischeprüfung, Wiederverbindung und Zurückweisen alter Rückrufe; keine Übernahme fremder Workouts, keine Datierung beim Empfang, keine Garantie von Livewerten im Hintergrund. Beenden/Verwerfen auf der Watch beendet die Messung. Die Watch schreibt in diesem Modus kein zusätzliches Workout; der bestehende iPhone-Fahrt-/Exportpfad bleibt Eigentümer und exportiert Watch-/Health-Pulswerte nicht erneut als eigene BLE-Messungen.

Agent click_review erstellt den eigenständigen Watch-Quellstand, ein separat nativ ohne Signierung prüfbares Projekt, den iPhone-Verbraucher und gezielte Transport-/Frischetests. Root integriert iPhone-Aufrufer nach dem laufenden Snapshot und ergänzt die separate native Watch-Prüfung. Das bestehende Standardprojekt bettet kein unsigniertes Watch-Bundle ein. Neue Bundle-/Profilanforderungen werden konkret dokumentiert; kein Apple-Kontozugriff, Profil-/Zertifikatswechsel, bezahlte Aktion oder behaupteter installierbarer Watch-Release ohne tatsächlich passendes Profil. Abnahme BX-028 bleibt offen, bis native Kompilierung, Signierung und reale Uhr/iPhone-Übertragung getrennt belegt sind.

### BX-013/BX-014 – bestätigte Kartenanbieter- und Attributionlücken

Der tatsächliche CyclOSM-Renderer ruft den Host tile-cyclosm.openstreetmap.fr auf. Die Betreiberbedingungen von OpenStreetMap France verlangen kostenlose, nicht gewinnorientierte mobile Anwendungen; CyclOSM verweist für denselben Dienst zugleich auf OSMF-Fair-Use. Diese widersprüchliche Freigabe ist keine belastbare kommerzielle Anbieterzusage für das Free/Pro-Produkt. Root hat die aktuellen Primärseiten selbst geöffnet: https://www.openstreetmap.fr/usage/ , https://www.cyclosm.org/ und https://www.openstreetmap.fr/fonds-de-carte/ . Ohne bestätigte passende Betreiberfreigabe soll das Produkt diese Quelle nicht mehr neu anfordern. Ein zentraler requested/effective-Resolver verwendet bei einer alten CyclOSM-Auswahl die vorhandene OSM-Standardkarte, zeigt den tatsächlich verwendeten Anbieter und erhält die gespeicherte Präferenz für eine spätere geklärte Konfiguration. Die Beschränkung gilt für den Produktkanal, nicht nur für individuell zahlende Nutzer.

Unabhängig davon fehlen im tatsächlichen kombinierten Attribution-Link getrennte funktionierende OSM- und Kartenanbieterziele für CyclOSM/Thunderforest. Die kleinste Korrektur zeigt die Quelle der wirklich gerenderten Karte mit getrenntem OSM-Copyright-Link sowie gegebenenfalls dem Providerlink; https://www.thunderforest.com/terms/ ist dazu geprüft. Agent trainer_review bearbeitet GPXMap/RideMapLayer, die bereits vorhandenen Kartenpicker/Starttexte und einen kleinen reinen Resolver-Test. Main nur Karten-Einstellungen, Watch-Agent nur App-Initializer; keine konkurrierende Änderung. Keine kostenpflichtige Anmeldung, keine neuen Providerverträge, keine Änderung an GPS-/Fahrt-/Trainerdaten. Native Prüfung im nächsten gemeinsamen Snapshot.

Weitere konkrete Lizenzbefunde – insbesondere Apple-Routingdaten auf Rasterkarten – werden mit tatsächlichen Quellen-/Aufrufern belegt und gesondert beurteilt, bevor dafür Funktionen geändert werden. Der Anbieterbericht dient der tatsächlichen öffentlichen Releaseentscheidung und Datenschutzvorbereitung.

### BX-013/BX-014 – konkret belegte Apple-Routengeometrie und begrenzte Korrektur

Apple Attachment 6 §2.4 und der tatsächliche Pfad MKDirections → RideRoutePlan → LiveRideMap → ersetzende Rasterkacheln sind unabhängig geprüft. Agent build_status schließt zuerst genau diesen bekannten Geometriepfad: bestätigte aktuelle/erkennbare Legacy-Apple-Routen verlangen eine Apple-Basiskarte; eigene GPS-/Health-/GPX-/Ghost-Geometrie und reine OSM-Geometrie bleiben davon getrennt. Der zentrale Providerresolver, der tatsächliche Renderer und die Routenbestätigung müssen dieselbe wirksame Karte zeigen. Eine gespeicherte Präferenz wird dadurch nicht überschrieben; ein späterer Einstellungswechsel umgeht den Renderkontext nicht. Gezielte Tests prüfen Apple+Raster, eigene GPX+Raster, vorhandene Apple-Stile und unveränderte Provider-Attribution.

Die Untersuchung hat zusätzlich fehlende Herkunft bei Apple-Suchnamen/-Koordinaten in Valhalla-Plänen und gespeicherten Markern sowie unbegrenzte aktive Route-Caches gefunden. Diese Punkte sind dadurch nicht erledigt. Ihre Herkunfts-/Sitzungsspeicherung wird getrennt vorbereitet; keine automatische Löschung, Umetikettierung unbekannter Altbestände oder pauschale Exportsperre für tatsächliche eigene Fahrtdateien. Es wurde kein aktiver Export der berechneten Apple-Polylinie in die Fahrtenbibliothek gefunden. Kostenpflichtige Trainings-/Physikfunktionen werden nicht mit einem Entgelt allein für Apple-Maps-Zugang gleichgesetzt. Primärquelle: https://developer.apple.com/support/terms/apple-developer-program-license-agreement/#A6 .

**Build 456:** Beide echten iOS-Kompilierungen mit/ohne HealthKit unter Xcode 26.3 / iOS-SDK 26.2 erfolgreich. Unter anderem produktive FTMS-/Click-/Recovery-, Pro-/Store-/GPS-/Health-/Profil-/Physik-/Höhenprofiltests bestanden. Abbruch beim Kompilieren eines überladenen Geometrieausdrucks im LibraryRouteVariantSelfTest; kein produktiver Compilerfehler und keine Veröffentlichung. Vier explizite Schleifen erhalten exakt dieselben 201 Punkte und unveränderte Erwartungen. Diese gezielte Korrektur geht mit Watch-Basis und Providerkorrektur in den nächsten vollständigen Prüflauf; spätere Tests aus 456 werden nicht als gelaufen ausgegeben.
