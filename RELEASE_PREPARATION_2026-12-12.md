# BikeXercise – konkretes Releasepaket, 12.12.2026

Dieser Arbeitsstand bereitet die öffentliche Veröffentlichung vor. Die bestehende signierte iPhone-Beta wird regulär weitergebaut. Ein öffentliches App-Store-Angebot, echte Preise, Verträge und eine Einreichung sind damit noch nicht aktiviert.

## 1. Lieferstand und Zeitplan

- Ausgangspunkt: zuletzt unabhängig geprüfte Version 2.50.452.
- Build 454: Free/Pro-Testzeitraum, automatischer GPS-Start und D100-Grenzen; normale Tests, signiertes Archiv und Veröffentlichung erfolgreich. Öffentliche Installationsseite, Manifest und vollständige IPA am 12.12.2026 unabhängig abgerufen: Version 2.50.454, Build 454, 5.137.650 Bytes, SHA-256 `c200d8588356b89ecc4654239040d27a8bd405c96f98348fe852bb9af0014dac`. Native CI: https://github.com/p1337/BikeXercise/actions/runs/48945141794. Diese Zwischenversion enthält noch nicht die folgenden vollständigen Pakete.
- Build 455, Commit `379832b3c0c3725dd0d9099b7cc9cf304698a082`: Health-Export, Ghosts, erweiterte Bibliothek, sichere Streckenkopie, Pro-Sperre der vollständigen Demo-Nachfahrt, dauerhaftes Trainer-Recovery und Privacy-Manifest. Xcode 26.3 korrekt ausgewählt; frühe native Prüfung scheitert an zwei zu komplexen Swift-Ausdrücken in LibraryWorldMap und SelectedRideReplayView. Beide werden in klar typisierte Teilstücke aufgeteilt; keine Veröffentlichung oder nachfolgende Testausführung für 455 behauptet. CI: https://github.com/p1337/BikeXercise/actions/runs/48947012658.
- Folgendes Paket: verifizierter StoreKit-Anschluss ohne aktive Produkte, Wirkungsgrad/Massenkorrektur, Indoor-Höhenprofil, historisches Wetter mit freiwilligem Abruf und Profilspeicherschutz.
- Build 456 / Code `788dd67d335e1ad27dc8461568c4fc12d0bc2220` enthält dieses Folgepaket. Beide tatsächlichen iOS-Kompilierungen mit/ohne HealthKit sowie die vorausgehenden Tests sind erfolgreich; Abbruch durch einen zu komplexen Ausdruck im Varianten-Selftest. Die identische Testgeometrie ist aufgeteilt; keine Veröffentlichung von 456. CI: https://github.com/p1337/BikeXercise/actions/runs/48948965475.
- Direkter Apple-Watch-Livepuls: vollständige separate Watch-App und iPhone-Verbraucher geschrieben, einschließlich realer Messzeit, Session-/Reconnectprüfung und Beenden/Verwerfen ohne zweites Workout. Native Prüfung im nächsten gemeinsamen Lauf; noch keine Watch-Signierung oder Geräteübertragung. Die reguläre iPhone-IPA bettet diese unsigned Watch-App nicht ein. Konkrete Voraussetzungen: [Watch-Übergabe](Streckenschmiede/Watch/README.md).
- 14:30 MEZ: keine neue große Funktion beginnen; integriert testen und konkrete Fehler beheben.
- Spätestens 15:00 MEZ: finalen Tageskandidaten zur nativen Prüfung geben, Reserve für Korrektur behalten.
- Bis 16:00 MEZ: letzten tatsächlich erfolgreichen Stand mit Signatur, Manifest, IPA-Prüfsumme, erreichbarer Version und offenen realen Abnahmen übergeben. Ausstehende externe Entscheidungen bleiben sichtbar.

Der vollständige Tagesauftrag steht im [Tagesplan](TAGESPLAN_2026-12-12.md). Alle 32 Hauptaufträge und 77 offenen Abnahmen bleiben erhalten; ein grüner Build ersetzt keine Geräteabnahme.

## 2. Freigabematrix der App

| Funktion | Free | Pro einschließlich gültigem Test |
|---|---|---|
| Outdoor-Grundfunktionen, eigene Fahrten/Profile und Datenexport | verfügbar | verfügbar |
| Allgemeine freie Indoor-Demo | verfügbar, dauerhaft simuliert | verfügbar; mit verbundenem Trainer reale Fahrt |
| Vollständige Indoor-Karten-/GPX-Nachfahrt | Pro-Hinweis, eigene Datei/Vorschau bleibt erreichbar | verfügbar |
| Vollständige Indoor-Real-Video-Nachfahrt | Pro-Hinweis | verfügbar |
| Echte Indoor-Sensorfahrt und Trainersteuerung | gesperrt | nach Fähigkeiten/Verbindung verfügbar |
| Stop, Geräteverwaltung und Sicherheitsstatus | erreichbar | erreichbar |

Gesperrte Einstiege sind gedimmt grün und tragen PRO mit kurzem Hinweis. Es wird keine nachträgliche Bezahlschranke für Zugriff auf eigene Daten erzeugt. Eine Bluetooth-Verbindung vergibt keine Berechtigung. Der Controller prüft Pro auch während einer laufenden Sitzung. Nicht steuerbare/proprietäre Trainer werden nicht als universell unterstützt beworben.

Die Ad-hoc-Version startet einmalig 72 Stunden Pro; berechtigte kostenlose Beta bleibt separat. Ein späterer öffentlicher Test benötigt den konfigurierten verifizierten kostenlosen Store-Beleg. Store-Produkte bleiben derzeit leer/deaktiviert. Das geprüfte Geschäftsmodell und seine Preisvarianten sind eine Entscheidungsvorlage, kein eingerichteter Preis.

## 3. Entwurf für App-Store-Metadaten

Vor Verwendung sind tatsächliche Funktionen des freigegebenen Builds, Anbieterangaben, Markenfrage, Store-Angebote und Screenshots abzugleichen. Die folgenden Texte sind vorbereitete Entwürfe.

**Name:** BikeXercise – vor Verkauf den konkreten italienischen Namensfund klären.

**Untertitel:** Deine Strecken. Dein Training.

**Vorgesehene Hauptkategorie:** Gesundheit und Fitness; endgültige Einordnung im tatsächlichen App-Store-Connect-Datensatz.

**Kurztext:** Zeichne deine Radtouren auf, behalte deine Fahrten im Blick und fahre eigene Strecken mit Pro auch indoor nach.

**Beschreibung:**

BikeXercise verbindet deine Radtouren mit deinem Indoor-Training. Speichere eigene Fahrten, importiere Strecken und finde sie in einer gemeinsamen Bibliothek wieder. Deine Originaldateien bleiben erhalten.

Unterwegs helfen dir Karten, Fahrradprofile und die konfigurierbare Aufzeichnung. In der Bibliothek siehst du deine Strecken, einzelne Fahrten und zugehörige Trainings. Du kannst zusammengehörige Strecken ordnen oder bewusst wieder trennen. Für das Teilen lässt sich eine eigene Streckenkopie ohne persönliche Messreihen und Fahrtzeiten erstellen.

Mit Pro fährst du eigene Kartenstrecken und unterstützte Videoaufzeichnungen indoor nach. Kompatible Bluetooth-Trainer und Sensoren liefern die Messwerte; die verfügbare Laststeuerung hängt von den tatsächlichen Gerätefähigkeiten ab. Original- und Bestzeit-Ghosts helfen beim Vergleich, wenn vollständige vergleichbare Zeit- und Streckendaten vorhanden sind.

Die kostenlose Version behält Outdoor-Grundfunktionen, eigene Daten und eine freie Indoor-Demo. Die Pro-Funktionen und ihre Freischaltung werden vor dem Kauf verständlich angezeigt. Persönliche Fahrten werden durch den Ablauf einer Testphase nicht gelöscht.

Apple Health ist freiwillig: Nach deiner Freigabe können Radfahrten importiert und geeignete ausdrücklich gestartete Outdoor-Radfahrten mit echten Messwerten gespeichert werden. Welche Daten du freigibst, entscheidest du in iOS. Demo-Fahrten werden nicht als echte Trainingsdaten exportiert.

**Keywords-Entwurf:** Fahrrad,Gravel,GPX,Indoor,Rollentrainer,Radtour,Training,Karte,Sensor,Strecken

**Plattform des aktuellen Pakets:** iPhone ab iOS 17. Eine Apple-TV-Version wird hier nicht als vorhanden beworben.

## 4. Konkrete Review-Notizen vorbereiten

Kein eigener App-Login erforderlich. Für Käufe wird das reguläre Apple-Verfahren verwendet. Im Review dürfen nur tatsächlich eingerichtete Produkte genannt werden; solange die Liste leer ist, gibt es keine kaufbare Pro-Version.

Review-Schritte am finalen Build: App öffnen, Free-/Pro-Status prüfen, freie Indoor-Demo öffnen, optional GPS erlauben oder einen Startort bewusst wählen, Outdoor-Aufzeichnung und Bibliothek prüfen. Für eine vollständige Indoor-Nachfahrt müssen der dafür eingerichtete Testzugang und eine geprüfte Teststrecke erreichbar sein. Eine passende Testdatei und echte Screenshots erst aus dem verifizierten Releasepaket auswählen; keine persönlichen Routen oder Health-Daten hochladen.

Zubehörbeschreibung: Bluetooth FTMS mit dynamischer Fähigkeitsprüfung; gegebenenfalls eingeschränkte oder reine Sensorfunktion statt behaupteter Vollsteuerung. D100 und linker Zwift Click sind eigene Geräteabnahmen. Die simulierte Demo benötigt keinen angeschlossenen Trainer. Bekannte Gerätebegrenzungen und die tatsächlichen Verbindungs-/Stop-Schritte gehören in die endgültigen Review-Notizen.

Health: Import und Export sind getrennt freiwillig. Export setzt tatsächliche Herkunft, vollständig gültige Geschwindigkeitsnachweise und Schreibfreigaben voraus. Beispiele für Review ausschließlich mit eigenen synthetischen Testdateien außerhalb realer Health-Schreibpfade; keine falschen Health-Daten erzeugen.

## 5. Datenflüsse für Datenschutztext und Store-Labels

| Funktion | Tatsächlicher Datenweg | Noch benötigte Freigabe/Prüfung |
|---|---|---|
| Fahrten, Profile, Videoverknüpfungen | lokale App-Dateien/Datenbank; explizite Datei-/Share-Aktionen durch den Nutzer | Aufbewahrung/Löschung, Systembackups und ausgewählte Exportziele zutreffend beschreiben |
| Health-Import und -Export | Apple Health auf dem Gerät, nur nach Freigabe; kein eigener Gesundheitsdaten-Server | vorhandene Berechtigungen, tatsächliche exportierte Typen und Schutz aller gespeicherten Kopien am finalen Build prüfen |
| Apple-Karten, Suche und Routen | native Apple-Dienste, abhängig von der ausgewählten Funktion | aktuelle Apple-Bedingungen und Datenfluss korrekt zuordnen |
| OSM-/Valhalla-/Overpass-/Kacheldienste | Orts-/Routenausschnitte bzw. Kachelpositionen an den gewählten Dienst | konkrete Anbieter und kommerzielle Nutzung prüfen; öffentlicher Test-Endpunkt hat keine zugesagte Produktverfügbarkeit |
| Historisches Wetter | nach Freigabe globaler Stationskatalog und Station-ID/Jahr; Auswertung der Fahrtdaten lokal | Anbieter, IP-/Netzmetadaten, Attribution, Stationen-/Modellqualität und Cache erklären |
| Actioncam | lokale Bluetooth-/WLAN-Verbindung, ausgewählte Videos lokal | Aufnahmehinweise, Netzwerkfreigabe und tatsächliche Gerätegrenzen prüfen |
| Pro-Kauf | Apple StoreKit mit verifizierten Belegen; aktuell kein aktiver Produktkatalog | reale Produkte, Preise, Wiederherstellung, Testablauf und Erstattungen in Sandbox/TestFlight prüfen |

Keine pauschale Aussage „Es werden keinerlei Daten übertragen“. Eine lokale Datenhaltung verhindert nicht die Netzübertragung einer ausdrücklich gestarteten Karten-/Routinganfrage. Aus dem Required-Reason-Manifest allein ergeben sich keine vollständigen Store-Datenschutzlabels.

## 6. Noch benötigte Entscheidungen vor öffentlichem Verkauf

1. Offizieller Anbieter/Rechteinhaber und veröffentlichbare Support-/Datenschutzkontakte. Diese Angaben werden nicht aus Arbeitsverhältnis oder Chatprofil geraten.
2. Konkreter Name nach Klärung des identischen italienischen Registertreffers; siehe [IP_AND_LICENSES.md](IP_AND_LICENSES.md).
3. Endgültiges Geschäftsmodell und Preis, anschließend reale Produkte im passenden Apple-Konto. Keine Zahlung durch diesen Entwicklungsauftrag.
4. Produktionsgeeignete Karten-/Routinganbieter und gegebenenfalls Kostenfreigabe. Bestehende Testdienste nicht mit unbegrenzter kommerzieller Infrastruktur verwechseln.
   Konkrete technische Datenflüsse und Primärbedingungen stehen in [NETWORK_PROVIDERS_RELEASE.md](NETWORK_PROVIDERS_RELEASE.md). CyclOSM wird ohne geklärte kommerzielle Hostfreigabe durch den vorhandenen OSM-Standardanbieter ersetzt; sichtbare Attribution wird berichtigt. Apple-Suchdaten-/Route-Cache-Herkunft und Dauer müssen vor öffentlicher Freigabe zusätzlich geklärt sein.
5. Gemeinsame Entscheidung für öffentliche Distribution/TestFlight und die dafür nötigen Apple-Einstellungen. Bestehende Profile/Zertifikate bleiben im aktuellen Tagesbuild erhalten.
6. Tatsächliche Geräteabnahmen, vollständige Datenschutzerklärung mit öffentlicher HTTPS-URL, Supportseite, Metadaten/Altersfragebogen/DSA-/Steuerangaben soweit im Konto erforderlich und danach ausdrückliche Einreichungsfreigabe.

## 7. Abschlussbelege

Zur Übergabe gehören exakter Commit, native CI-URL, Version/Build, überprüfte Signatur/Entitlements, tatsächliches Privacy-Manifest im Export, IPA-Größe/Prüfsumme, verifizierter Download und ein kompaktes Paket realer Gerätetests. Offene Punkte stehen weiterhin vollständig in [TODO.md](TODO.md) und [ABNAHME_OFFEN.md](ABNAHME_OFFEN.md).

Primärgrundlagen: [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/), [Apple SDK-Anforderungen](https://developer.apple.com/support/upcoming-requirements/), [Meteostat-Lizenz](https://meteostat.net/docs/license). Quellbefunde und tatsächlich ausgeführte Registerabfragen sind in den verlinkten Projektdokumenten bezeichnet.
