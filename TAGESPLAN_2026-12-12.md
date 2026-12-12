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
