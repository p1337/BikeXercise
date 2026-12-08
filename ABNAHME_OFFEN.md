# BikeXercise – offene Geräte- und Freigabeabnahmen

Stand 08.12.2026. Nur ausdrücklich vom Tester bestätigte IDs mit tatsächlicher Buildnummer als bestanden markieren. Keine Nutzerabnahmen aus CI oder Download ableiten. Rückmeldung: Test-ID, OK/Fehler, Build, Gerät und Fehlerbeschreibung. Auf sichere Testumgebung achten. Bei Hardwaretests zunächst niedrige Lasten.

## Build 343 – CI-signiert und Pages-Job erfolgreich
[CI](https://github.com/p1337/BikeXercise/actions/runs/48042561418) · [Store](https://p1337.github.io/BikeXercise/). Direktabruf nicht unabhängig bestätigt; vor Test installierten Build prüfen. Bestandsabnahmen auf tatsächlich installiertem Build 343 oder bei unverändertem Funktionsumfang Build 342.

- [ ] BX-001/T01: Indoor-Demo, Hoch-/Querformat und kleines Display: Zoom, Tempo, links/rechts/geradeaus/wenden schnell nacheinander. Keine Überlagerung, eigener Marker sichtbar, orange Eingabe/grüne Ausführung und einmaliges Haptikfeedback. Vollständiges Pause-/Wattfeedback noch offen.
- [ ] BX-001/T02: Click V2 und D100 verbinden, D-Pad, Z/A/Y/B, trennen und erneut verbinden. Korrekte Tastenbelegung, keine Doppelauslösung; neue Watt-Tasten noch offen.
- [ ] BX-002/T01: Feste Zielroute bei hohem Demotempo, Kreuzungen, Umfahrung und Wende. Keine spontanen Doppelwenden, kein Rückwärtssprung oder ungewollte Neuberechnung. Neue Sackgassenkorrektur noch nicht integriert.
- [ ] BX-003/T02: Lokale Fahrten derselben und verschiedener Strecken, Gruppierung, Einzelansicht, Neustart. Keine verlorenen Fahrten oder fälschliche Zusammenfassung von Hin- und Rückrichtung.
- [ ] BX-003/T03: Realer Trainer, Start/Pause/Weiter/Stop; anschließend Demo separat, Bibliothek und Neustart. Reales Training gespeichert, keine künstlichen GPS-Strecken, Demo nicht als echtes Training.
- [ ] BX-004/T02: Apple Health mit bekannten Radfahrten (mit/ohne GPS) einmal verbinden. Import, App-Neustart und wiederholtes Öffnen prüfen. Persistente UUID-Deduplizierung, fehlende Route kenntlich machen, Daten bei abgelehnter Freigabe nicht löschen.
- [ ] BX-004/T03: Nach einmaliger Health-Freigabe in einer anderen App eine neue Radfahrt erzeugen. BikeXercise wieder öffnen, ohne Sync-Knopf. Neue Fahrt erscheint genau einmal, frühere Fahrten bleiben; nach erneutem Start weiter vorhanden. Kein Exporttest.
- [ ] BX-008/T01: Auf freigegebenem Installationsweg auf Build 342 aktualisieren; vorhandene Profile, Videos und Fahrten erhalten; native App-Name BikeXercise.
- [ ] BX-008/T02: DJI Action 5 Pro verbinden, 16:9, Rotation, Vollbild, Mini-Karte, Aufnahme, WLAN-Verlust/Wiederverbindung und Hintergrund. Bild/Marker sichtbar, Video korrekt zugeordnet, keine Hänger.
- [ ] BX-009/T01: Bestehendes Profil, Foto hinzufügen/ersetzen/entfernen, Name/Typ/Setup/Radumfang ändern, Abbruch, Neustart. UUID und Sensoren erhalten; richtige Messhilfe.
- [ ] BX-009/T02: Sensor-/Trainerzuordnung ändern, Profil wechseln, CSC-Strecke und Umfang prüfen. Keine ungewollte Aktivierung oder Verlust anderer Profile.
- [ ] BX-010/T01: Safari-Store als neue Homescreen-Verknüpfung hinzufügen; Store und native App unterscheidbar, Download weiterhin nutzbar.
- [ ] HIST/T01: Reale 30-/120-minütige Fahrt, Sperrbildschirm, GPS-Lücke, Neustart, Tageswechsel, Stop-and-go und manuelle Pause. Rechte verweigern/erteilen. Keine Datenverluste, korrekte Zeiten.
- [ ] HIST/T02: Outdoor/Indoor, Hoch-/Querformat, große Schrift/VoiceOver, 1/2/4/6/8 Datenfelder, Zoom, Kompass, 3D und Zentrierung. Layout gespeichert, keine Überlagerung.
- [ ] HIST/T03: Apple/OSM/CyclOSM, Zielsuche, alternative Strecke, Zwischenziele, Start bestätigen/abbrechen, Abweichung, GPS-Lücke und Sprachansagen. Kein unbestätigter Austausch; Attribution sichtbar.
- [ ] HIST/T04: Brustgurt, CSC, Leistung, Temperatur, mehrere Sensoren desselben Typs, bevorzugte Quelle trennen/wiederverbinden. Frische reale Werte, korrekter Fallback, keine erfundenen Nullen.
- [ ] HIST/T05: **Gesperrt für Last-/Stopptests** bis FTMS-Stopppriorisierung integriert und CI bestätigt ist. D100/FTMS und Click V2 danach unter sicheren Bedingungen verbinden; sichere niedrige Lasten, ERG/Steigung, Verbindungsverlust/Not-Stopp, virtuelle Gänge. Keine unzulässigen Kommandos; bestätigte Gangwechsel. Bluetooth-Stopp ersetzt keinen manuellen sicheren Stopp.
- [ ] HIST/T06: Lokale Workout-Vorlage mit/ohne D100, Start/Pause/Weiter/Überspringen/Stop. Korrekte Intervalle und bestätigte unterstützte FTMS-Ziele.
- [ ] HIST/T07: Historie mehrerer Fahrten, GPX/TCX/CSV/FIT, Karte, Zeit-/Distanzdiagramme, Perioden, Rekorde. Echte Werte, keine erfundenen Segmente, stabile Exporte.
- [ ] HIST/T08: Lokale/iCloud-Audiodateien, Rechteentzug, Bluetooth, Hintergrund und Navigationsansage. Nur autorisierte Dateien; Musik/Unterbrechung nachvollziehbar.
- [ ] HIST/T09: Kamera/GPS-Bluetooth-Remote falls vorhanden, Aufnahme/Stop, GNSS, Abbrüche, Videozuordnung. Echte Daten, Wiederverbindung; noch nicht fertige Remote-Integration nicht als bestanden markieren.

## Neu ab Build 343 – CI/Deployment bestätigt, tatsächliche Installation vorausgesetzt
- [ ] BX-004/T04: Einmal verbinden, App geöffnet lassen, neue Health-Radfahrt und verspätet verfügbare GPS-Route synchronisieren. Neue Fahrt und Route erscheinen ohne Sync-Knopf; mehrfach öffnen, keine Duplikate. Relaunch mit gespeichertem Anchor und abgebrochenem/fehlgeschlagenem Import testen. Lokal archivierte Daten bei Löschung in Health erhalten. Hintergrundzustellung bei suspendierter App ist hier NICHT implementiert.

## Neu ab Build 344 – CI/Deployment bestätigt, tatsächliche Installation vorausgesetzt
- [ ] BX-004/T07: Build 344 installieren, echte Fahrt stoppen/speichern, App sofort neu öffnen, dann nächste Fahrt beginnen. Abschlusszeit und GPX müssen erhalten bleiben, keine Wiederaufnahme des alten abgeschlossenen Tracks, kein neuer Track bei fehlgeschlagener Archivierung. Speicherfehler nur in kontrollierter Testumgebung automatisiert prüfen; keine echten Fahrten absichtlich gefährden.

## Neu ab Build 345 – CI/Deployment bestätigt, tatsächliche Installation vorausgesetzt
- [ ] BX-018 Aufzeichnung/T01: Manuell/automatisch, GPS ohne Start, ausdrücklicher Start, Pause/Weiter/Stop, Relaunch/Tageswechsel. Keine ungewollte Aufnahme oder Datenverluste, Live-Karte bleibt.

## Neu ab Build 346 – CI/Deployment bestätigt, tatsächliche Installation vorausgesetzt
- [ ] BX-016/T01: Erstinstallation, Abbruch/Fehler, erneuter Besuch, neuer Build, Update, unbekannte/ausdrücklich bestätigte Version, Dark Mode, iOS/Safari/desktop. Keine erfundene Installationserkennung; bestehende URL und Daten erhalten. Nicht unterstützte Zustände bleiben offen.
- [ ] BX-005/T02: Teilabnahme der wattbasierten Beschleunigung/des Ausrollens: D100 bzw. Demo, niedriges Tempo, konstante Watt, 0 W, Pause; plausibles Tempo ohne erfundene reale Messwerte. Vollständiger BX-005/T01 bleibt offen.

## Neu ab Build 347 – CI/Deployment bestätigt, tatsächliche Installation vorausgesetzt
- [ ] BX-019/T02: Display-Wachhalten im aktiven Cockpit, Hintergrund, Hoch-/Querformat, Fahrtende, deaktivierte Einstellung. Keine systemweite dauerhafte Wachhaltung.

## Neu ab Build 351 – CI/Deployment bestätigt, tatsächliche Installation vorausgesetzt

[CI 351](https://github.com/p1337/BikeXercise/actions/runs/48081205320). Unabhängiger Downloadabruf bleibt unbestätigt.

- [ ] BX-002/T03: Freie Indoor-Fahrt abseits der Straße ohne Leistungssensor starten; GPS/Graph abwarten, zulässige Straße in Kartenansicht und Richtung prüfen. Fahrer steht auf bestätigter befahrbarer Kante, kein Distanzgewinn durch Versatz und keine Fahrt durch Gebäude, gesperrte Wege oder bei fehlender Abdeckung.
- [ ] BX-002/T04: Freie Fahrt an Gebäuden, 3D und flache Darstellung, auf Straße setzen, Karte/Minimap vergleichen. Streckenkoordinaten auf der vorgesehenen Straße, Marker sichtbar, keine künstliche Strecke; Ziel-/GPX-Fahrten unverändert. Für sichtbare 3D-Zeichnung über dem Gelände gilt T07.
- [ ] BX-005/T03: Reklamation fehlender Gas-Knöpfe: jeweils Freie Fahrt, GPX und Video ohne Sensor starten; Hase/Schildkröte sichtbar, +/-25 W, 0 W, Ausrollen; mit Sensor frische echte Watt prüfen, Demo nicht als echtes Training speichern. BX-005/T02 bleibt offen.
- [ ] BX-019/T01: GPS-Distanzfilter-Folgekorrektur ab Build 348, im CI von 351 bestätigt. Stillstand 9,9/10/10,1 s, Drift/Tunnel/schlechte Genauigkeit, Wiederanfahren, manuelle Pause, temporäre/dauerhafte Deaktivierung und Reaktivierung. Autopause nach belastbaren 10 s; keine künstliche Strecke. Auch bei stationärem Gerät Fix-Zustellung und Rückkehr zum normalen Filter nach Stopp prüfen.

## Neu ab Build 352/353 – CI/Deployment erfolgreich; tatsächliche Installation vorausgesetzt
- [ ] BX-005/T04: Build 353 oder später. Freie Fahrt/GPX/Video, Demo ±25 W über Hase/Schildkröte, Wischen, Controller und VoiceOver. Zentrale große Watt-Einblendung 750 ms, Fade 250 ms, schnelle Wiederholung verlängert Timer; kein Layoutsprung, keine doppelte Haptik und keine Änderung echter gemessener Watt.
- [ ] BX-016/T02: Build 353 oder später. Safari: unbekannter Status, Installationsbutton antippen, schnelle Mehrfachtaps, Abbruch, Rückkehr aus iOS und 30-s-Ablauf prüfen. Nur zeitlich begrenzte Übergabeaktivität, keine behauptete fertige Installation; echte OTA-URL und Aktualisierung ohne Datenverlust erhalten.
- [ ] BX-004/T08: Build 352 oder später; Health-Fahrt mit Messwerten und später verfügbarer Route, Berechtigungsänderung und direkte Nachfahrt während automatischem Refresh. Keine vorhandenen Messwerte/GPS-Daten verlieren, fehlende Werte nicht erfinden.

## Neu ab Build 356 – CI-signiert und Pages-Job erfolgreich; tatsächliche Installation vorausgesetzt
- [ ] BX-022/T01: Einstellungen → Fahrrad/Aufzeichnung → Fahrerprofil; Name, Gewicht, Größe, optionale Trainingswerte und Gepäck mit Dezimaltrennzeichen eingeben, speichern, Ansicht verlassen, neu öffnen. Ungültige Werte ablehnen; Fahrradprofile unverändert. Indoor mit vollständig bekanntem Fahrradgewicht in freier Fahrt, GPX und Video starten; Summe Fahrer+Rad+Gepäck prüfen. Bekannte Abweichung bei fehlendem Radgewicht separat T02.
- [ ] BX-001/T03: iPhone/Click V2, freier und geführter Indoor-Modus. Steuerbutton jeweils einmal antippen, auch Zoom-/Watt-Grenze; einmaliges Eingabefeedback, ausgeführte Kehrtwende zusätzlich deutliches Manöverfeedback, keine periodischen Vibrationen. Alle nicht bestätigten Teile von T01/T02 bleiben offen.
- [ ] BX-002/T05: Build 356 oder später; 3D-Karte in Nähe von Gebäuden/Steigung, Route wechseln und zoomen. Native Linie bleibt soweit MapKit möglich sichtbar, bei 3D-Verdeckung flache Ansicht prüfen; keine Fassadenlinie. T04 bleibt offen.

## Neu ab Build 357 – CI-signiert und Pages-Job erfolgreich; tatsächliche Installation vorausgesetzt
- [ ] BX-002/T06: Build 357 oder später; gleiche Strecke wie gemeldetes Video bei etwa 200 W, bereits passierte OSM-Kreuzungen, Richtungswechsel, Kameraschwenk und manuelle Kehrtwende. Keine rückwärtige Kreuzung oder Rücklaufspitze; echte Wenden weiter möglich. T01/T02 bleiben offen.

## Neu ab Build 358 – CI-signiert und Pages-Job erfolgreich; tatsächliche Installation vorausgesetzt
- [ ] BX-022/T02: [Build 358](https://github.com/p1337/BikeXercise/actions/runs/48108118651) erfolgreich; Korrigierte Massenauflösung: Fahrergewicht vorhanden, Radgewicht fehlt → 10 kg ausdrücklich als Rad-Annahme plus Fahrer/Gepäck. Tatsächliches Radgewicht bei Profilwechsel nutzen; bei ungültiger/fehlender Fahrermasse gekennzeichnetes Modellgewicht. Kein Überschreiben des Profils; Geräteabnahme erst nach veröffentlichtem Build.
## Build 361 – 3D-Streckenlinie zur iPhone-Abnahme bereit
[Installation](https://p1337.github.io/BikeXercise/) · [CI, Signatur und Veröffentlichung](https://github.com/p1337/BikeXercise/actions/runs/48123476704). Direktabruf der signierten IPA bestätigt: 2.50.361, Build 361.

- [ ] BX-002/T07: In Build 361 die bekannte Stelle am Viadukt oder Gebäude in der 3D-Indoor-Fahrt prüfen (erst freie, dann bei Gelegenheit geführte Fahrt). Gefahrene und vorausliegende Linie bleiben beim Zoomen und Schwenken an der Karte, nur eine Linie; Pfeil folgt der unteren Route ohne Sprung. Flache Ansicht als Vergleich, danach zu 3D zurück und die Route wechseln: keine doppelte oder alte Linie. Bei Bedarf kurz App-Hintergrund/Rückkehr prüfen. Pfeil-Verdeckung hinter dem Überbau ist eine eigene Beobachtung, keine Voraussetzung für das Linien-OK. Perspektivartefakte sind möglich; die Route wurde nicht geändert. Rückmeldung: T07 OK oder Fehler mit Build und Situation. Bis zu ausdrücklicher Nutzerabnahme offen.

## Build 362 – GPX-Höhenlücken zur iPhone-Abnahme bereit

[CI](https://github.com/p1337/BikeXercise/actions/runs/48126508841) · [Installation](https://p1337.github.io/BikeXercise/). Signaturprüfung und Pages erfolgreich; veröffentlichtes Manifest, IPA und SHA-256 unabhängig geprüft. Kein realer iPhone-Test.

- [ ] BX-006/T03: GPX mit bekannten Höhenabschnitten (5 %), explizit fehlender Höhe zwischen zwei gültigen Messpunkten mit 60 m Abstand, danach wieder gültige Höhe; Indoor-Demo ohne aktive Trainerlast. Anzeige im gültigen Abschnitt plausibel, in Lücke „Höhe fehlt“, keine Interpolation über die Lücke. Anschließend neue freie Route ohne Höhendaten wählen; alte Werte dürfen nicht übernommen werden. Kein FTMS-Lasttest.

## Noch nicht als neue Funktion testbereit
- [ ] BX-006/T02: **Build 365 (Code 743663f): Workout-Ownership, quantisierte bestätigte ERG-Ziele und terminaler Stopp im SensorHub integriert; Syntax/FTMS-CI-Selftest bestanden, signiertes Archiv noch offen.** Reale Last-/Stopptests bleiben gesperrt: Bluetooth-Radioverlust, Initial-Authorization an Trainer/Verbindung und D100-Physikgrenzen noch offen. Nach freigegebenem Build zusätzlich Pause/Fortsetzen und ERG→freier Abschnitt: passiver Weiterlauf, kein automatisches Wiederanfahren, Warnung bei unbestätigtem Stopp sichtbar. Synthetische Sequenzen mit ACK/Indikation in beiden Reihenfolgen bestanden, keine Hardwareabnahme.  Stop-Priorisierung: **Build 363: Subscription-Gate, Swift-Syntax, FTMS-Selftest, signierte IPA und Pages-Deployment erfolgreich. Öffentliches OTA-Manifest und IPA mit SHA-256 abgeglichen; Recovery/Workout und Hardwareabnahme offen. Keine Lastfreigabe.**  Build 359 CI einschließlich signiertem Archiv, IPA-Export, Signatur-/OTA-Prüfung und Pages-Job erfolgreich; Direktabruf nicht separat bestätigt. Folgekorrekturen noch offen. Build 364: Recovery-Selftest, Signatur, Pages und öffentlicher OTA-/IPA-Abruf bestätigt; Hardware noch offen: nach Timeout manuell sicher anhalten, „Manuell angehalten – neu verbinden“ tippen, neue Indikation abwarten, erst dann manuellen Stopp bestätigen; Profil und Sensorzuordnung müssen unverändert bleiben. Zusätzlich Wiederverbindung nach Timeout bei vorher laufendem Trainer (ohne Löschen der Sensorzuordnung), aktive Control-Point-Indikationen, Abschluss/Abbruch/Pause während Lastbefehl und tatsächliche ERG-Bestätigung prüfen. Control Point vor bestätigter Subscription darf nicht steuerbar sein; fehlende Indicate-Eigenschaft, fehlgeschlagene/deaktivierte Indikation, veralteter Callback eines anderen Control Points und frische Verbindung separat prüfen. Zunächst simulierte BLE-Callbacks (Write-ACK/Indikation in beiden Reihenfolgen, Stop während Zielbefehl, verspätete Antwort, Timeout, Wiederverbindung, explizite manuelle Bestätigung). Zusatzfälle: laufender ERG-Befehl → Workout endet (automatisch oder manuell) → Ansicht verlassen → ACK/Indikation → exakt einmal Ende/Pause, keine neuen Lastbefehle. Timeout erhält manuelle Stoppwarnung ohne Auto-Resume. A mit unbestätigtem Stopp → B wählen: die Warnung bleibt an A gebunden; Wiederverbindung löscht keine Sensorzuordnung. Erst nach CI und geeigneter sicherer Testumgebung reale niedrige Lasten; manueller sicherer Stopp jederzeit möglich. Keine automatische Laststeuerung; manuelle Steigung auf D100 bis zum Modelllimit-Fix nicht am Gerät testen; HIST/T05 bleibt gesperrt.
- [ ] BX-002/T02: Graphbestätigte Sackgasse auf geführter Zielroute, fehlende/verspätete Antwort, erneute Annäherung, importierte GPX-Spitzkehre. Genau eine kontrollierte Notwende, Ziel bleibt, kein Netzfehler-bedingter U-Turn.
- [ ] BX-003/T01: Gemischte lokale/Health-Fahrtenliste mit Karte, Video, mehreren Clips/fehlender Datei, GPX/Real Video. Direkte Auswahl, stabile deduplizierte IDs, keine erfundenen Karten.
- [ ] BX-004/T01: Freigegebene echte Fahrt automatisch exportieren; 69,9/70,0/70,1 km/h, Demo/Auto/Test, nicht abgeschlossene Fahrt, verweigerte Rechte, GPS-Lücke und Retry. Nur zulässige echte abgeschlossene Fahrt einmal übertragen.
- [ ] BX-004/T05: Hintergrundzustellung nach geeigneter Signatur, neue externe Radfahrt bei suspendierter App, späteres Öffnen, Offline/geschützte Daten, wiederholte Observer-Zustellung. Keine Duplikate; keine garantierte Echtzeit behaupten.
- [ ] BX-004/T06: Echte Fahrt nach Abschluss/Tageswechsel/Wiederherstellung ohne Knopf exportieren; App schließen und neu öffnen; Workout-/Route-Teilfehler einzeln wiederholen, fehlende Schreibrechte. Kein Rückimport-Duplikat; unbekannte Altdaten nicht automatisch als Cycling deklarieren.
- [ ] BX-005/T01: D100, 0/100/250 W, 0/+5/-5 %, Ausrollen, Pause und fehlende Messwerte. Echte Watt treiben plausible Geschwindigkeit, keine erfundenen Werte.
- [ ] BX-006/T01: D100, verrauschte Höhen, +8→-5 %, fehlende Höhe, Pause/Stop/Verlust. Geglättete Last in Gerätelimits, bestätigte Befehle, sichere Beendigung.
- [ ] BX-007/T01: Datenfelder Demo/Trainer, fehlende Messwerte, Minimap, schmale Displays. Echte/Demo-Watt getrennt, Marker sichtbar, Einheiten korrekt.
- [ ] BX-014/T01: Datenschutzlink in App und Web, Ablehnung/Widerruf der Berechtigungen, Offline-Review-Demo. Korrekte Information, kein unberechtigter Zugriff.
- [ ] BX-015/T01: Zwei registrierte Geräte, Erststart Demo, grüner Berechtigungshinweis und 0,00 €, ein Tap, Relaunch/Offline/Update, zurück in Demo. Daten bleiben; Produktionskonfiguration ohne Beta-Flag negativ testen; keine Käufe oder Umsatzereignisse.
- [ ] BX-017/T01: Nach gemeinsamer Distributionsfreigabe Einladung annehmen, Wiederverwendung/Weiterleitung/Widerruf, Installation/Update und kostenlose Beta. Keine manuelle UDID-Erfassung; keine unberechtigte Freischaltung.
- [ ] BX-018 Schutz/T01: Nach Freigabe Privatheit und Zugriff prüfen, öffentlicher Store nur freigegebene Dateien; Lizenzpflichten, URL, Signatur, Installation/Update und Kostenlimit. Keine Secrets oder personenbezogene Daten.
- [ ] BX-020/T01: Gespeicherte Zeitreferenz, gleiche Route schneller/langsamer, Pause, Kreuzung/Schleife, Gegenrichtung, GPS-Lücke und Ende, Indoor/D100/Video. Korrekte Vorzeichen, Ghost nur bei Vergleichbarkeit, keine Auswirkung auf Navigation oder Trainer.
- [ ] BX-021/T01: Alte Fahrten, gleiche/entgegengesetzte Strecke, wiederholter Health-Import, Indoor-Training mit/ohne Route, mehrere Videos, Offline/Relaunch, manuell zusammenführen/trennen und nachträgliche Werte. Originale, IDs und Zähler korrekt; keine künstliche Indoor-GPS-Geometrie.
- [ ] BX-021/T02: Erst nach Provider-/Kosten-/Datenschutzfreigabe historisches Wetter, Ort/Zeit/Zeitzone, Fehlversuche, Offline und nachträgliche Ergänzung. Belegte Datenquelle, keine unzulässige Übermittlung.
