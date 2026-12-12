# BikeXercise – Schutzrechte, Herkunft und Lizenzstatus

Stand: 12.12.2026. Kostenfreie Dokumentation, keine Schutzrechtsanmeldung und kein Rechtsgutachten.

## Beweissicherung (bestehende öffentliche Entwicklung)

| Gegenstand | Dokumentierter Git-Nachweis |
|---|---|
| Ursprünglicher nativer iOS-Prototyp | [04.11.2026, ca2a102](https://github.com/p1337/BikeXercise/commit/ca2a10291393d88afc99eeb9d93f9a31c79a57a2) |
| Erste OTA-Webstore-Datei | [04.11.2026, 20f6880](https://github.com/p1337/BikeXercise/commit/20f6880ac292b3f8924ffc7b8866877e6e53a20b) |
| BikeXercise-Name und Straßen-X-SVG | [06.12.2026, 6c259fd](https://github.com/p1337/BikeXercise/commit/6c259fd7daeb46b047c827b67717210a75ab60af) |
| Signierter Build 311 und Store-Reparatur | [CI-Deployment](https://github.com/p1337/BikeXercise/actions/runs/47689281291) |
| Aktueller dokumentierter Quellstand | [08f5997](https://github.com/p1337/BikeXercise/commit/08f59971ffbe653a8c0464bc84117b97eabfb01d) |

Diese Git-Nachweise sind Indizien für den dokumentierten Entwicklungsstand; Commit-Zeitstempel allein beweisen weder tatsächliche Erstveröffentlichung noch Urheberschaft oder Priorität. Originaldateien, eigenständige menschliche Entwurfsentscheidungen, Bearbeitungen, Testprotokolle und tatsächliche Veröffentlichungsnachweise zusätzlich lokal und vertraulich aufbewahren. Keine vertraulichen Erfindungsdetails neu in dieses öffentliche Repository einstellen.

08.12.2026: Ergänzung BX-019 – eigener GPS-Evidenzfilter, bestehender Aufzeichnungscontroller und synthetische Tests; keine zusätzliche Drittanbieterbibliothek, Lizenz oder vertrauliche Zukunftsforschung eingebracht. Bestehende Lizenzhinweise bleiben unverändert.

08.12.2026: BX-004/BX-015 – eigene Swift-Regelkerne für Datenerhalt und lokale kostenlose Beta-Zustände, synthetische Tests; keine neue Drittanbieterabhängigkeit, keine Lizenzänderung oder vertrauliche Zukunftsforschung.

## Bestehende Rechte und Grenzen

- Urheberrecht entsteht für schutzfähige menschliche schöpferische Leistungen ohne Registrierung. Ideen und Funktionsprinzipien sind dadurch nicht monopolisiert. Bei KI-Unterstützung ist der menschliche schöpferische Beitrag zu dokumentieren. Keine pauschale Behauptung exklusiver Rechte am gesamten KI-/Drittcode.
- Ein nicht eingetragenes EU-Design kann bei Neuheit, Eigenart und qualifizierter Offenbarung in der EU drei Jahre gegen Nachahmung schützen. Diese Voraussetzungen und das tatsächliche Offenbarungsdatum sind nicht abschließend nachgewiesen. Eine etwaige zwölfmonatige Schonfrist für eine Designanmeldung nicht mit der dreijährigen Schutzdauer verwechseln.
- BikeXercise und BXRCS sind Projektkennzeichen. Etwaiger Benutzungsmarken-/Werktitelschutz hängt von den gesetzlichen Voraussetzungen ab. US-Rechte aus Benutzung sind insbesondere örtlich und sachlich begrenzt. Keine Registrierung behaupten, kein ® ohne tatsächliche Registrierung. Kostenfreie Vorrecherche nach identischen und ähnlichen Kennzeichen bleibt offen; ™ allein schafft kein Schutzrecht.
- Neue patentfähige Konzepte vertraulich behandeln. Veröffentlichung kann Neuheit und Fristen beeinträchtigen; BX-011 bleibt finanziell und durch ausdrückliche Freigabe zurückgestellt.

## Lizenzbestand und kommerzielle Freigabe

Die [LICENSE](LICENSE) des Repositorys enthält GNU GPL v3. Sie wird nicht entfernt oder geändert. Ob und in welchem Umfang sie auf separat entstandene iOS-Dateien anwendbar ist, ist durch Herkunft, Lizenzhinweise, Abhängigkeiten und Rechtekette zu klären. Die vorhandenen [Drittanbieterhinweise](Streckenschmiede/THIRD_PARTY_NOTICES.md) nennen u. a. ClickBridge und TrainerHUD (MIT), Garmin FIT SDK als CI-Prüfwerkzeug und DJI-Protokollreferenzen. Diese Hinweise erhalten; keine endgültige Lizenzfreigabe aus der bloßen Existenz einer Notice ableiten.

**11.12.2026 – Click-/FTMS-Folgekorrektur:** Die bisherigen TrainerHUD-Hinweise wurden um den primären Korrekturbeleg für FF05-Lebenszeichen (Commit `450c17a022b97e83a1066a343598e317ae33eafb`) ergänzt. Eigenständige Parser-/Statuskorrektur und Regressionen; keine neue Laufzeitbibliothek, kein übernommener Authentifizierungsclient oder Firmwarebestandteil. Die zwiftboard-Recherche zum zeitlich begrenzten linken Unlock blieb lesend; keine Zwift-Anmeldung, Tokenverwendung oder Serveranfrage durch diesen Patch.

Vor proprietärer Lizenzierung, kommerzieller App-Store-Freigabe oder Einschränkung von Weitergaberechten: vollständige Komponenten- und Asset-Liste, Herkunft und Lizenz je Komponente, tatsächliche Rechteinhaber, GPL-Pflichten (einschließlich Corresponding Source und weiterer Vertriebsbedingungen), Drittanbieterbedingungen und Verträglichkeit mit Apple-Vertrieb prüfen. Eine Lizenzänderung wirkt nicht rückwirkend auf bereits eingeräumte Rechte. Kommerzieller Vertrieb an sich ist unter GPL nicht verboten.

## Ergänzung 12.12.2026: tatsächlich ausgeführte Vorrecherche

Die kostenlosen Live-Abfragen wurden am 12.12.2026 im direkten Entwicklungslauf ausgeführt. Es handelt sich um eng begrenzte Registerabfragen, nicht um eine rechtliche Freigabe des Namens. Nicht eingetragene Kennzeichen, ähnliche Schreibweisen, Logoähnlichkeit, Waren-/Dienstleistungsähnlichkeit und aktuelle tatsächliche Benutzung sind damit nicht abschließend geprüft.

| Register | Tatsächliche Abfrage und Umfang | Beobachtetes Ergebnis |
|---|---|---|
| [DPMAregister](https://register.dpma.de/DPMAregister/marke/basis) | Markenbezeichnung `bike?xercis?`, DE/EM/IR einbezogen, keine Klassen-/Statusbeschränkung; Platzhalter entsprechend der eingeblendeten Registerhilfe | „Die Datenbankabfrage lieferte keine Treffer.“ |
| [USPTO Trademark Search](https://tmsearch.uspto.gov/search/search-results) | Wordmark `BikeXercise`, Live und Dead, kein Klassenfilter | Nach abgeschlossenem Laden „No results found“. |
| [EUIPO/TMview](https://www.tmdn.org/tmview/welcome) | Live-Abfrage konnte nicht begonnen werden | Browsernavigation mit `net::ERR_HTTP2_PROTOCOL_ERROR` fehlgeschlagen; kein Trefferergebnis und keine Aussage über den Bestand. |
| [WIPO Global Brand Database](https://branddb.wipo.int/en/similarname/brand/IT502000900812490) | Brand name `BikeXercise`, Strategie „Embedded“, keine weiteren Filter; Suchchip und abgeschlossene Ergebniszahl geprüft | Ein Treffer: `BIKEXERCISE`, UIBM Italien, Anmeldung 2000900812490 vom 05.01.2000, Registrierung 0000942161 vom 28.10.2004, in WIPO angezeigter Status „Registered“, Klassen 25, 28, 41. |
| [UIBM, nationales italienisches Register](https://www.uibm.gov.it/bancadati/Advanced_search/type_url?type=tm) | Kombinierte Markensuche ausschließlich nach Denominazione/Descrizione `BIKEXERCISE`, ohne Klassen-/Statusfilter; einen Ergebnisdatensatz und dessen Aktenansicht geöffnet | Ein Treffer, Antrag `302000900812490` / `TV2000C000009`, Anmeldung 05.01.2000, Registrierung `0000942161` vom 28.10.2004. Angezeigter Verfahrensstatus `Registrata`, Typ `Primo Deposito`. Klassen 25 Bekleidung, 28 Sportausrüstung, 41 Körperübungen mit/ohne Geräte. Keine Verlängerung oder aktuelle Schutzfrist in dieser Ansicht nachgewiesen. |

**Konkreter Prüfbedarf vor Verkauf unter diesem Namen:** Der italienische Treffer nennt in WIPO MARONGIU NAZZARENO als Inhaber. Die nationale UIBM-Aktenansicht bestätigt nun die ursprüngliche Registrierung und enger bezeichnete Klassen: Bekleidung, Sportausrüstung sowie Körperübungen mit/ohne Geräte. `Registrata` ist der angezeigte Verfahrensstatus; er wird hier ausdrücklich nicht als Beweis fortbestehenden Schutzes im Dezember 2026 gewertet. Aktuelle Verlängerungen, Benutzung sowie sachlicher/territorialer Schutzumfang bleiben zu klären. Der WIPO-Datensatz selbst enthält einen Vollständigkeits-/Richtigkeitsvorbehalt; das nationale Register veröffentlicht Daten zum jeweils ausgewiesenen Aktualisierungsstand. Ein identischer Registername ist ein konkreter Kollisionshinweis, keine automatisch feststehende Verletzung. Keine pauschale Aussage „Name frei“; bestehende Entwicklung und beauftragte Beta-Prüfung laufen weiter.

DPMA weist ausdrücklich darauf hin, dass eine Recherche nach identischen Bestandteilen keine vollständige Ähnlichkeitsrecherche ersetzt und weitere Register zu prüfen sind: [DPMA-Recherchehinweise](https://www.dpma.de/recherchieren/schutzrechte-recherchieren/marken-recherchieren). Weder die negativen Einzelabfragen noch ein Git-Commit begründen eine Registrierung oder Exklusivität. BX-013 bleibt für Ähnlichkeit, reale Benutzung und Rechtekette offen; die ausdrücklich zurückgestellte Anmeldung BX-011 wird nicht aktiviert.

## Ergänzung 12.12.2026: Komponenten- und Asset-Nachweise

Das [Asset-Inventar](Streckenschmiede/ASSET_INVENTORY_2026-12-12.csv) erfasst sämtliche sechs aktuell eingecheckten PNG-/SVG-App-Assets mit Größe, SHA-256, Git-Blob, erstem nachvollziehbarem Git-Commit und letztem Inhaltscommit. Die vollständige Branchhistorie wurde vor Ermittlung der Erstcommits nachgeladen; eine Shallow-Grenze wird nicht als Entstehungsnachweis verwendet. Diese Daten sichern den vorhandenen Bestand. Rechte an Bildvorlagen, menschliche Entwurfsbeiträge und etwaige externe Ursprungslizenzen bleiben gesondert nachzuweisen.

| Bestandteil | Im Projekt nachgewiesene Herkunft / Verwendung | Weiterhin zu beachten |
|---|---|---|
| Eigener Swift-Appcode einschließlich heutiger Health-, Ghost-, Bibliotheks- und Trainerkorrekturen | Bestehendes Repository und konkrete Git-Diffs; keine neue Laufzeitbibliothek für die heutigen Pakete | Bestehende Repository-Lizenz und menschliche Beiträge bleiben relevant. |
| ClickBridge / TrainerHUD | Bestehende Dateien und MIT-Hinweise einschließlich referenzierter Revisionen in THIRD_PARTY_NOTICES | Vollständige MIT-Texte unverändert erhalten. |
| Garmin FIT JavaScript SDK | Version 21.217.0 nur für unabhängige CI-Dekodierung | Keine App-Laufzeitabhängigkeit; SDK-Lizenz für den tatsächlichen CI-Einsatz beachten. |
| DJI-Interoperabilität | Bereits dokumentierte Protokollreferenzen; kein mitgeliefertes Firmware-/App-Paket | Referenzhinweise und tatsächliche Gerätegrenzen erhalten. |
| Apple Frameworks und System-SQLite | Native Plattform-APIs; XcodeGen erfasst die bestehenden Sources | Apple-Vertriebsbedingungen sowie tatsächlich gebündelte Bestandteile separat prüfen. |
| Apple Maps, OSM-/Routing-/Höhendienste | Externe Karten-/Netzdaten, keine eigene Rechtebehauptung | Attribution, Providerbedingungen, kommerzielle Nutzung und Datenschutz anhand tatsächlicher Endpunkte prüfen. |
| PNG-/SVG-Assets | Sechs Dateien mit überprüfbaren Hashes im verlinkten Inventar | Git-Herkunft ist kein vollständiger Nutzungsrechte-Nachweis. |

Die GPL-Datei wurde nicht geändert. Es wurde keine ausschließende proprietäre Lizenz, rechtliche Freigabe oder Schutzrechtsregistrierung erzeugt. Die abschließende kommerzielle Rechtekette bleibt ein konkret offener Releasepunkt.

### Kostenfreie Maßnahmen jetzt

- Diese datierte Herkunftsdokumentation und bestehende unveränderte Git-Historie sichern.
- Lizenz- und Urheberhinweise erhalten, keine unzutreffenden Exklusivrechte oder Registrierungen behaupten.
- Namens- und Designveröffentlichungen, menschliche Beiträge, Asset-Herkunft und Rechtekette dokumentieren.
- Kostenfreie Registerrecherche und Lizenzinventar als Aufgaben führen. Keine kostenpflichtigen Bestellungen.

### Offizielle Quellen

- [§ 69a UrhG](https://www.gesetze-im-internet.de/urhg/__69a.html)
- [§ 4 MarkenG](https://www.gesetze-im-internet.de/markeng/__4.html), [§ 5 MarkenG](https://www.gesetze-im-internet.de/markeng/__5.html)
- [EUIPO: nicht eingetragene EU-Designs](https://www.euipo.europa.eu/de/help-centre/design/faq-unregistered-community-designs)
- [USPTO: What is a trademark?](https://www.uspto.gov/trademarks/basics/what-trademark)
- [US Copyright Office: AI report, Teil 2](https://copyright.gov/newsnet/2025/1060.html)
- [DPMA: kostenfreie Markenrecherche](https://www.dpma.de/recherchieren/schutzrechte-recherchieren/marken-recherchieren)
- [GNU GPL v3](https://www.gnu.org/licenses/gpl-3.0.html)
