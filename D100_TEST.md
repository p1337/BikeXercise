# D100, Click und Trittfrequenzsensor – Einrichtung und Prüfung

## Aktuell: Bluetooth-Initialisierung und Click-Wiederverbindung

**Verifizierter Prüfbuild: 452 / 2.50.452.** [Code 997b5a3](https://github.com/p1337/BikeXercise/commit/997b5a35bb37f7640260b1ef1a842ecf6f3a3852), [Apple-CI und Pages](https://github.com/p1337/BikeXercise/actions/runs/48865488561) erfolgreich. Native iPhone-Kompilierung, 1.584 Assertions am tatsächlichen FTMS-Adapter und 54 am tatsächlichen Click-Adapter bestanden; sämtliche im regulären schnellen Release aktivierten Regressionen, signiertes Archiv, IPA-Export und Apple-Signaturprüfung erfolgreich. Die nur bei `full_validation` vorgesehenen Zusatzprüfungen waren planmäßig übersprungen. Plain Installationsseite, Release-Metadaten, Manifest und IPA anschließend unabhängig per HTTP 200 geprüft: Build 452, Version 2.50.452, Bundle-ID `de.p1337.LoRaLab`, ZIP/Info.plist und Installationsziel stimmen. IPA **5.058.064 Bytes**, SHA-256 `80c2ab74805422ff5bed06d5436ec9b22f4c325fa1640d8519078e3e79cc28b7`, identisch mit release.json. Paketzeit **11.12.2026, 21:30:43 MEZ**, Deployment abgeschlossen **21:31:07 MEZ**. Reale D100-Last und linke Click-Tasten bleiben ohne neue Nutzerbestätigung offen.

Bei vorübergehend fehlgeschlagener Bluetooth-Einrichtung wiederholt die App Dienste, Merkmale, FTMS-Fähigkeits-/Bereichslesen und die Control-Point-Anmeldung begrenzt bis zu dreimal. Auch beschädigte Metadaten werden erst nach erfolgreichem Lesen verwendet. Ein alter Versuch darf keine neue Verbindung oder ein vergessenes Gerät beeinflussen. Die bestehenden bestätigten Last-, Stop- und Moduswechselverfahren bleiben bestehen.

Click-Werte und Schreibantworten müssen zum aktuellen Bluetooth-Kanal gehören. Eine beim Verbindungsverlust bekannte gehaltene Taste bleibt nach Wiederverbindung gesperrt, bis ihr Loslassen beobachtet wurde; andere neue Tasten bleiben bedienbar. Diese Korrekturen sind kein Nachweis der Ursache für den gemeldeten linken Controller ohne Tastenpakete. Tatsächliche linke Eingaben und mechanische Trainerlast bleiben durch Robert zu prüfen.

**Mindestbuild für die erneute Prüfung: 452 / 2.50.452.** Erneut prüfen: **BX-031/T01**, **BX-030/T01** und die bestehenden **BX-027/T01/T02/T04**. In der App unter **Über BikeXercise → Version** die tatsächlich installierte Fassung nennen. Keine Nutzerabnahme wird aus Kompilierung, Tests oder Download abgeleitet.

## Historie: BX-031 mit Prüfbuild 451 – kompatible FTMS-Steuerungsmodi

**Verifizierter Prüfbuild: 451 / 2.50.451.** [Code 01d9d6f](https://github.com/p1337/BikeXercise/commit/01d9d6fc96d790a26c30eae075847c9805e35ba6), [Apple-CI und Pages](https://github.com/p1337/BikeXercise/actions/runs/48831308553) erfolgreich: vollständige native Kompilierung, aktivierte Tests, Archiv/Export, Apple-Signatur, OTA-Profil sowie Wi-Fi-/HealthKit-Entitlements geprüft. Nativ 1.513 Adapter-, 1.144 Kompatibilitäts-, 561 PowerRamp-, 573 Trainerintegrations- und 38 Persistenzassertions bestanden. Öffentliche Installation, Manifest 451 und IPA unabhängig geprüft: Version/Build, Bundle-ID `de.p1337.LoRaLab`, Info.plist, ZIP und Installationslink passend. IPA **5.043.180 Bytes**, SHA-256 `76961a6d2b601f93d744160a8c81e66afc2f222fb145079175628d4c94acfe68`, identisch mit der nativen CI; Paketzeit **11.12.2026, 18:22:25 MEZ**. **BX-031 ab 451; BX-030 ab 450 und in 451 enthalten.** Reale Trainerlast und linker Click bleiben unbestätigt.

Die Fahrtsteuerung richtet sich nach den gemeldeten FTMS-Fähigkeiten und Bereichen des ausgewählten Trainers. Ein anderer Modellname allein verhindert die Steuerung nicht. **Mindestbuild für BX-031/T01: 451 / 2.50.451; für BX-030/T01: 450, ebenfalls in 451 enthalten.**

| Modus in der Fahrt | Bedeutung der bestätigten Anzeige |
| --- | --- |
| FTMS-Simulation | Vom Trainer bestätigte Simulationsvorgabe des Gang-/Streckenmodells; keine gemessene Steigung oder mechanische Gangnummer. |
| Relative Widerstandssteuerung | Vom Trainer bestätigte Stufe innerhalb seines gemeldeten Bereichs; keine Wattmessung und kein kalibriertes Drehmoment. |
| Dynamische Leistungssteuerung | Bestätigtes Wattziel aus dem Fahrmodell; benötigt dessen reale Sensor-/Profildaten. |

Die Reihenfolge lautet SIM, Widerstand, Leistung. Meldet der Trainer zu einem passenden Zielbefehl ausdrücklich „nicht unterstützt“ oder „ungültiger Parameter“, kann die App geordnet einen geeigneten anderen Modus **desselben Geräts** versuchen. Der neue Modus wird erst nach echter Bestätigung als aktiv gezeigt. Timeout, Kontrollverlust, Stop und Vergessen lösen keinen solchen Wechsel aus.

Auf tatsächlich installiertem **451 / 2.50.451** **Fahrt mit Trainer starten**, bestätigten Modus abwarten und zunächst über die Bildschirmgänge eine höhere und niedrigere Last vergleichen; anschließend die Click-Tasten prüfen. Tatsächlich installierten Build, angezeigten Modus und fühlbare Änderung getrennt zurückmelden. Keine absichtlichen Protokollfehler am Gerät erzeugen. Lokale Prüfung: 1.513 Adapter-, 1.144 Kompatibilitäts-, 561 PowerRamp- und 573 Trainerintegrationsassertions bestanden. Hat der Leistungsmodus ein positives Startminimum, sind mindestens 20 echte rpm erforderlich; bei Tretpause wird die Last über den bestehenden Stop-Ablauf beendet. Eine positive Geräteuntergrenze wird nicht als null Watt ausgegeben. Die reale D100-/Click-Abnahme bleibt offen.

## Historie: verifizierter Zwischenrelease 450 – BX-030 zur Geräteprüfung bereit

**450 / 2.50.450** enthält Geräte-Vergessen, noch nicht die zusätzlichen BX-031-Steuerungsmodi. [Apple-CI und Pages](https://github.com/p1337/BikeXercise/actions/runs/48826637308) erfolgreich: 965 Adapter- und 38 Persistenzassertions, Signatur, Profil sowie HealthKit-/Wi-Fi-Entitlements bestätigt. Öffentlicher Manifest-/IPA-Download und statischer Installationslink separat geprüft; Bundle-ID, Info.plist und ZIP stimmen. IPA 5.032.199 Bytes, SHA-256 `8f2165688d0c693f45b7d44f367831176db983d29634c19e4c29a54bcd193429`, identisch mit der nativen CI; Paketzeit **11.12.2026, 17:56:05 MEZ**. BX-030/T01 ist auf tatsächlich installiertem 450 prüfbar; keine Nutzerabnahme geschlossen. Die folgenden älteren BX-030-/449-Abschnitte bleiben historische Zwischenstände.

## Historie: BX-030-Implementierung vor Prüfbuild 450

**Historischer separat verifizierter Download: 449 / 2.50.449.** [Native CI, Signatur und Pages](https://github.com/p1337/BikeXercise/actions/runs/48815320365) sowie öffentlicher Store-/Manifest-/IPA-Abruf bestätigt; Paketzeit 11.12.2026, 17:00:03 MEZ. IPA 5.012.333 Bytes, SHA-256 `4b802b1f03f171903ea2305aab649e8a9879aa0f8f69836fae119aa9a3748e0f`, identisch mit der nativen CI. **449 enthält den bisherigen Click-/FTMS-Folgepatch, noch kein „Gerät vergessen“.** Physische Click-/Trainerfunktion bleibt offen.

Der neue Bedienumfang ist lokal implementiert und geprüft, aber noch nicht als signierter und öffentlich verifizierter Mindestbuild für **BX-030/T01** verfügbar. Die nachfolgenden Meldungen zu 446–448 beschreiben frühere Prüfstände; sie bestätigen keine Veröffentlichung dieses zusätzlichen Vergessen-Umfangs.

Nach Bereitstellung des passenden Prüfbuilds ist **Gerät vergessen** bei jedem Live-Gerät in der Indoor-Liste und im Fahrradprofil sichtbar. Auch getrennte, ausschließlich im Profil gespeicherte Geräte und Geräte inaktiver Profile haben diese Aktion. Sie deaktiviert die automatische Verbindung dauerhaft für dieses Gerät in der App, auch nach Suche, Kartenstart, Profilwechsel und Neustart. Das Entfernen nur aus einem Fahrradprofil bleibt eine gesonderte Aktion. Systemweite iOS-Bluetooth-Kopplungen werden dadurch nicht als gelöscht behauptet.

Beim aktiven D100 wartet der vorhandene FTMS-Ablauf auf die passende Antwort des bereits laufenden Befehls und anschließend auf Stop. Kommt keine Bestätigung, bleibt die erforderliche manuelle Stoppbestätigung an das ursprüngliche Gerät gebunden. Der Verbindungswunsch wird entfernt; es wird kein anderer Trainer automatisch gewählt. Für die spätere Nutzung bewusst **Verbinden** und den Trainer ausdrücklich auswählen. Andere Sensoren und bisherige Fahrdaten bleiben erhalten.

**Lokale Nachweise:** 38/38 Persistenz-/Auswahlassertions, 965/965 Assertions gegen 45 echte SensorHub-Produktionsmethoden sowie 168/168 SIM-Integrationsassertions bestanden. Geprüft sind normale und verspätete Antworten, Vergessen während laufender Steuerung, ausbleibende oder negative Stopbestätigung und ein nur im Offline-Profil bekannter Trainer. Der Test ersetzt Bluetooth und UI-/Profil-I/O; er ist keine physische Widerstands- oder iPhone-Neustartprüfung. Linke Click-Tasten, tatsächliche D100-Last und BX-030/T01 bleiben offen; keine erneute Zwift-Gegenprobe erforderlich.

## Historie: Feldmeldung nach Bereitstellung von 446

Der Trainer wird als aktiver D100 mit Modell **355194** erkannt und liefert Messwerte; die neue Reklamation betrifft „Stopp, Pause oder Reset während eines laufenden Befehls“ und danach gesperrte Steuerung. Links kam kurz eine Reaktion, nach Kartenstart wieder keine; die Diagnose zeigt eingehende Pakete, aber keine dekodierten Tastenpakete. Der nächste Folgepatch ist lokal geprüft, aber noch nicht als neuer Mindestbuild veröffentlicht. Build 446 ist für diese erneute Reklamation nicht erfolgreich abgenommen.

Die Folgekorrektur unterscheidet laufende Transaktion und terminale Stopabsicht, prüft aktuelle Statuskanäle und dekodiert reservierte Statusparameter ohne erfundenen Stopp. Eine echte Reset-/Safety-/Kontrollverlustmeldung oder fehlende Bestätigung bleibt eine Störung. **FTMS-Diagnose** enthält die begrenzte Befehls-/Statusreihenfolge auch nach einer Trennung. Beim Click wird FF05 als informatives Herstellerpaket behandelt; **Empfangsdiagnose** behält den letzten unbekannten Typ und Parserfehler trotz späterer Batteriemeldungen. Weder ein neuer Controllerbefehl noch ein Zwift-Login wurde eingebaut.

Für die nächste Geräteprüfung zuerst denselben Trainer ausdrücklich koppeln, bestätigte Last und Bildschirmgänge vergleichen. Bei erneutem Fehler die aufgeklappte FTMS-Diagnose und beim linken Click die erhaltenen Angaben „Letzter unbekannter Typ“/„Letzter Paketfehler“ aufnehmen. Robert lehnt die angebotene Zwift-Gegenprobe ab und weist darauf hin, dass die Tasten bis vor wenigen Tagen funktioniert haben und die Störung seit den heutigen App-Änderungen besteht. Daher hat die Prüfung der App-Regression Vorrang; eine Zwift-Gegenprobe ist keine Voraussetzung. Die [zwiftboard-Primärimplementierung](https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/README.md) beschreibt zusätzlich einen zeitlich begrenzten, serverseitig signierten linken Unlock. Ein Zusammenhang mit dieser konkreten Störung ist nicht belegt.

Die falsche FF05-Stoppinterpretation ist bereits im [Decoder-Import 05df010](https://github.com/p1337/BikeXercise/commit/05df010ae90d6ce919bcbe5ed3143de94dc0ba41) und im produktiven [SensorHub-Pfad 456e349](https://github.com/p1337/BikeXercise/commit/456e3493bcaaddc411285e60957294f3871d4afa) vom 08.11.2026 belegt. Sie wird jetzt korrigiert, erklärt den genauen heutigen Beginn des Ausfalls aber noch nicht.

Der begrenzte Vergleich der heutigen App-Änderungen bis 446 erklärt die neuesten Bilder mit empfangenen Paketen, aber null erkannten linken Tasten noch nicht. Weder FF05 noch ein externer Unlock ist damit als konkrete Ursache bewiesen. Beim nächsten Auftreten helfen die erhaltenen Typ-/Fehlerangaben, den tatsächlich eintreffenden Paketpfad zu bestimmen; die linke Funktion bleibt bis zum Gerätetest offen.

**Build 447 wurde nicht veröffentlicht:** Die [Apple-CI](https://github.com/p1337/BikeXercise/actions/runs/48802645330) besteht die native App-SIL-Kompilierung und die Prüfungen bis einschließlich FTMS-Core. Der neue Adaptertest kompiliert wegen fehlender expliziter macOS-SDK-Auswahl nicht; er startet nicht und meldet somit keine fehlgeschlagene Assertion.

**Build 448 wurde ebenfalls nicht veröffentlicht:** [Die SDK-Korrektur](https://github.com/p1337/BikeXercise/commit/7a154fed863dfb05a15c3db4591721c7dfb55593) behebt den Compilerblocker ausschließlich im Python-Runner. [CI 448](https://github.com/p1337/BikeXercise/actions/runs/48805236075) besteht jetzt die native App-SIL-Kompilierung und **516 Assertions am tatsächlichen SensorHub-Adapter**, einschließlich aller acht normalen Start-/Write-/Antwortreihenfolgen, sowie die nachfolgenden Prüfungen bis zum SIM-Kern. Der anschließende SIM-Integrationstest scheiterte an einer veralteten Erwartung: Stop beendet die laufende Prozedur jetzt nach deren passendem ACK, statt den Pending-Zustand sofort zu verwerfen. Ausschließlich diese Testerwartung wurde angepasst, **168/168 lokale SIM-Integrationsassertions bestanden**; App-Code und die Prüfungen für Reset, Safety Stop und Stop-Gate bleiben erhalten. **446 bleibt der letzte verifizierte Download; der nächste Prüfbuild für diesen Folgepatch steht noch nicht fest.**

## Historie: Folgeprüfung nach der erneuten Reklamation

Nach Bereitstellung von 445 meldet Robert weiter ausgefallene linke Tasten und eine D100-Modellwarnung trotz unverändertem aktivem Trainer. Die Modellprüfung ist in Build 446 korrigiert: Ein unbekannter DIS-Herstellertext ist kein Beweis für einen anderen Trainer; die ausdrückliche D100-Startaktion gilt ausschließlich für den ausgewählten Trainer und die aktuelle Sitzung. Nachweislich andere erkannte Modelle bleiben abgelehnt. Die tatsächliche Modellangabe erscheint in der Gerätekarte. Veröffentlichter Mindestbuild für diesen Folgepatch: **446 / 2.50.446**; native Prüfung, Signatur und öffentliche Paketkontrolle sind erfolgreich.

Die bisherige Click-Anzeige „Empfängt“ war bereits nach der RideOn-Antwort gesetzt und beweist keine Taste. Build 446 trennt Verbindungsbereitschaft und tatsächlich erkannte Taste; unter **Empfangsdiagnose** stehen begrenzte Paketzähler, Tastenbitmap, Seitenfilter und letzter Pakettyp. Verlorene Benachrichtigungen beenden den Empfangszustand und verwenden die bestehende Wiederverbindung. Es werden keine neuen Controllerbefehle gesendet.

Zum linken Click beschreibt das unabhängige Referenzprojekt [TrainerHUD](https://github.com/hugoBourretDesmarais/TrainerHUD/blob/master/README.md#zwift-click-v2) einen zeitabhängigen Ausfall ohne kürzliche Zwift-Nutzung. Dies ist eine mögliche Ursache, keine Diagnose von Roberts Gerät. Nach frischer Verbindung Links/Minus sofort und erneut nach über einer Minute vergleichen. Ein unverändert neutraler oder fehlender Tastenstrom ist nicht durch andere Tastenmasken zu ersetzen. Ohne belegten Gerätetest gilt die linke Funktion weiterhin als offen.

## Historischer Prüfstand 446

Aktueller veröffentlichter Prüfbuild: **446 / 2.50.446**. [Apple-CI](https://github.com/p1337/BikeXercise/actions/runs/48790388497), signiertes Paket und öffentlicher Store-/Manifest-/IPA-Abruf sind geprüft. Robert hatte auf **Build 440** ausgefallene linke Click-Tasten und fehlende D100-Laständerung bestätigt; diese Reklamation bleibt bis zur erneuten Geräteprüfung offen.

Die nachfolgenden Schritte beschreiben den korrigierten Prüfbuild mit Click-Wiederinitialisierung, eindeutiger FTMS-Trainerauswahl und wartendem Start. **Mindestbuild 446 / 2.50.446; reale Geräteabnahme weiterhin offen.** Build 441 scheiterte am isolierten Grafiktest; dessen Importfehler und die anschließenden nativen Compilerfehler aus 442–444 sind in 445 behoben. Bei offenem Stoppstatus keine Last anfordern; sicher manuell anhalten. [Installation](https://p1337.github.io/BikeXercise/) · [Offene Abnahmen](ABNAHME_OFFEN.md)

**Release-Nachweis 446:** Pages erfolgreich am 11.12.2026 um 14:33:36 MEZ; IPA 5.003.288 Bytes, SHA-256 `e82b16332c292c9e5476244466e980570ca37eacc56fa8481b06ab6855ff4de0` identisch zwischen Apple-CI und unabhängigem öffentlichen Download. Modellkorrektur und Click-Empfangsdiagnose sind enthalten; tatsächliche Widerstandsänderung und linke Tasten bleiben zu bestätigen.

## Sensor montieren

Für Trittfrequenz gehört der Sensor **an den Kurbelarm**, den Hebel zwischen Pedal und Tretlager. Die Innenseite der linken Kurbel ist ein geeigneter Platz, wenn der Sensor beim Drehen genügend Abstand zum Rahmen und zum Schuh hat. Mit der passenden Gummihalterung befestigen. Er gehört nicht auf den Pedalkörper.

Ein zuvor an der Vorderradnabe befestigter Sensor hat dort Radumdrehungen gemessen. Auf dem direkt angetriebenen D100 steht das Vorderrad still. Ein reiner Geschwindigkeitssensor lässt sich nicht durch Umsetzen in einen Kadenzsensor verwandeln; das konkrete Sensormodell muss einen Trittfrequenzmodus unterstützen.

**Nur für den umschaltbaren Van-Rysel-Sensor 8735155:** Batterie herausnehmen und wieder einsetzen wechselt den Modus. Rot bedeutet Trittfrequenz, Grün Geschwindigkeit. Für die Kopplung die Kurbel einige Male drehen. Die beiden Messarten sind mit einem einzelnen Sensor nicht gleichzeitig möglich. Roberts konkretes Modell ist noch nicht anhand eines Fotos oder der Artikelnummer bestätigt.

Herstelleranleitung: [Van Rysel 8735155](https://www.decathlon.de/p/trittfrequenz-geschwindigkeitssensor/338331/c1m8735155).

## In BikeXercise verbinden

1. D100 einschalten und durch einige ruhige Pedalumdrehungen Messwerte erzeugen. Andere Trainingsapps, die den Trainer steuern, für diesen Test trennen.
2. Im Indoor-Bereich unter **Fahrradsensoren und Trainer** auf **Sensoren, D100 und Clicks suchen** tippen. D100, Click und den optionalen Kadenzsensor verbinden.
3. Ein einzelner eindeutig zugeordneter, steuerbereiter D100 wird automatisch als Trainer ausgewählt. Bei mehreren Geräten oder einer gespeicherten anderen Präferenz den D100 mit **Als Trainer steuern** auswählen. Der Kadenzsensor bleibt eine Messquelle.
4. Unter **Messquellen wählen** die Leistung auf den D100 und die Kadenz auf den zusätzlichen Sensor setzen. In den Live-Sensordaten beim Treten plausible Watt und rpm prüfen.
5. Eine freie Fahrt oder eine bekannte Route wählen. **Demomodus ausschalten.** Mit **Fahrt mit Trainer starten** eine einmalige Kopplung anfordern. Die Anfrage wartet auf die erste Trainerzuordnung und erforderliche Messdaten; der sichtbare Status nennt fehlende Voraussetzungen. Abbruch über **Kopplung abbrechen**. Nach Pause, Trennung, Gerätewechsel oder App-Hintergrund ist eine neue ausdrückliche Kopplung erforderlich.

Ein Bluetooth-Verbindungsstatus allein bestätigt noch keine Steuerung. Erst **Gekoppelt** beziehungsweise **Last bestätigt** zeigt einen vom Trainer erfolgreich bestätigten Befehl. Die tatsächliche mechanische Reaktion wird anschließend durch den folgenden Test geprüft.

## BX-027/T01/T02 – linker Click nach Wiederverbindung

Nach Verbindung die letzte tatsächlich erkannte Taste prüfen. Links Minus und die vier Pfeile einzeln drücken; jede Taste muss am Controller erkannt werden und die zugehörige Bedienung auslösen. Nach App-Neustart und erneuter Verbindung wiederholen. „Verbunden“ und die frühere Anzeige „Empfängt“ allein genügen nicht. Ab Build 446 zeigt **Tasteneingabe bestätigt** eine erkannte Taste innerhalb dieser Verbindung; **Bereit – noch keine Tasteneingabe** zeigt nur den erfolgreichen Handshake. Bei ausbleibender Funktion **Empfangsdiagnose** öffnen und Zähler vor/nach den Tastendrücken vergleichen. Bei einer Seitenwarnung die tatsächliche Links-/Rechtszuordnung vergleichen; keine neue Zuordnung nur aus der Reihenfolge der Geräte ableiten.

## BX-027/T04 – Gangwahl verändert die reale Last

Auf einem möglichst ebenen Streckenabschnitt mit niedriger Last und gleichmäßigem ruhigem Treten beginnen.

1. Den installierten Build notieren und auf die bestätigte Kopplung warten.
2. Am Click zwei bis drei Gänge hochschalten. Kurz warten, bis die bestätigte Last nachgeführt ist. Erwartet: das Treten wird spürbar schwerer.
3. Wieder zwei bis drei Gänge herunterschalten. Erwartet: das Treten wird leichter. Die gemessene Leistung bleibt ein echter Sensorwert; Schalten setzt keine erfundene Wattmessung.
4. Dasselbe mit den Gangschaltern auf dem Bildschirm prüfen. Eine kurze Tretpause und anschließend Weiterfahren darf im Simulationsmodus keine neue Kopplung erfordern.
5. **Trainer stoppen** wählen. Danach darf weder ein später Sensorwert noch eine Bluetooth-Wiederverbindung die Laststeuerung selbstständig neu starten. Eine explizite neue Fahrt-/Kopplungsaktion ist erforderlich.

Rückmeldung mit tatsächlich installiertem neuen Build: **„Build [tatsächlich installiert], BX-027/T04: Plus schwerer, Minus leichter, Stopp bestanden“** oder die konkrete Abweichung. Ohne reale Bestätigung bleibt dieser Prüfpunkt offen.

## Verhalten und Grenzen

Der bevorzugte Weg verwendet native FTMS-Simulation, sofern der verbundene Trainer sie tatsächlich meldet. Ein separater Kadenzsensor ist dafür optional. Ohne diese Fähigkeit steht der getrennte ERG-Pfad nur mit seinen echten Kadenz-, Profil- und Leistungsbereichsvoraussetzungen bereit.

Die Ganglast ist ein dokumentiertes Simulationsmodell aus den konfigurierten Zahnverhältnissen. Sie ist keine kalibrierte Nachbildung des gesamten mechanischen Antriebs. Bekannte Streckensteigung wird berücksichtigt; fehlende Höhe bleibt sichtbar und blockiert die Ganglast nicht. Die simulierte Lastanforderung bleibt zwischen 0 und 6 Prozent und wird bestätigt nachgeführt. An dieser Begrenzung können weitere Schaltwünsche keine höhere Last erzeugen.

**0 Prozent Simulation bedeutet weiterhin Roll-/Luftwiderstand, nicht 0 Watt.** Kurze Video-/Routenwartezeiten fordern diesen Grundwiderstand an. Nutzerpause, Hintergrund, Kontrollverlust, Verbindungsfehler und Stopp bleiben getrennte terminale Zustände.

## Wenn die Last unverändert bleibt

Den tatsächlich installierten Build, den Kopplungsstatus und die Anzeige beim Schalten nennen. Ein Screenshot des Bereichs **D100 / FTMS-Steuerung** mit sichtbaren Fähigkeiten, Modell und Firmware hilft, den konkreten Gerätepfad zu prüfen. Bei einer offenen Stoppwarnung zuerst am Gerät sicher anhalten und den angezeigten Wiederherstellungsweg verwenden. Keine Abnahme aus einem grünen Build oder einer wechselnden Gangnummer ableiten.

Herstellerangaben zum D100: [D100 mit Cog/Click](https://www.decathlon.de/p/rollentrainer-d100-interaktiv-mit-zwift-cog-und-click/355194/m8883242) · [D100-Support](https://support.decathlon.de/van-rysel-d100-1).
