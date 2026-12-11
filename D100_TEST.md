# D100, Click und Trittfrequenzsensor – Einrichtung und Prüfung

## Neue Feldmeldung nach Bereitstellung von 446

Der Trainer wird als aktiver D100 mit Modell **355194** erkannt und liefert Messwerte; die neue Reklamation betrifft „Stopp, Pause oder Reset während eines laufenden Befehls“ und danach gesperrte Steuerung. Links kam kurz eine Reaktion, nach Kartenstart wieder keine; die Diagnose zeigt eingehende Pakete, aber keine dekodierten Tastenpakete. Der nächste Folgepatch ist lokal geprüft, aber noch nicht als neuer Mindestbuild veröffentlicht. Build 446 ist für diese erneute Reklamation nicht erfolgreich abgenommen.

Die Folgekorrektur unterscheidet laufende Transaktion und terminale Stopabsicht, prüft aktuelle Statuskanäle und dekodiert reservierte Statusparameter ohne erfundenen Stopp. Eine echte Reset-/Safety-/Kontrollverlustmeldung oder fehlende Bestätigung bleibt eine Störung. **FTMS-Diagnose** enthält die begrenzte Befehls-/Statusreihenfolge auch nach einer Trennung. Beim Click wird FF05 als informatives Herstellerpaket behandelt; **Empfangsdiagnose** behält den letzten unbekannten Typ und Parserfehler trotz späterer Batteriemeldungen. Weder ein neuer Controllerbefehl noch ein Zwift-Login wurde eingebaut.

Für die nächste Geräteprüfung zuerst denselben Trainer ausdrücklich koppeln, bestätigte Last und Bildschirmgänge vergleichen. Bei erneutem Fehler die aufgeklappte FTMS-Diagnose und beim linken Click die erhaltenen Angaben „Letzter unbekannter Typ“/„Letzter Paketfehler“ aufnehmen. Robert bestätigt auf die angebotene Zwift-Gegenprobe, dass die Tasten bis vor wenigen Tagen funktioniert haben und die Störung seit den heutigen App-Änderungen besteht. Daher hat die Prüfung der App-Regression Vorrang; eine Zwift-Gegenprobe ist keine Voraussetzung. Die [zwiftboard-Primärimplementierung](https://github.com/thomaschampagne/zwiftboard/blob/ee4b1f2156d316398f71aeb09b67282901456b8e/README.md) beschreibt zusätzlich einen zeitlich begrenzten, serverseitig signierten linken Unlock. Ein Zusammenhang mit dieser konkreten Störung ist nicht belegt.

## Folgeprüfung nach der erneuten Reklamation

Nach Bereitstellung von 445 meldet Robert weiter ausgefallene linke Tasten und eine D100-Modellwarnung trotz unverändertem aktivem Trainer. Die Modellprüfung ist in Build 446 korrigiert: Ein unbekannter DIS-Herstellertext ist kein Beweis für einen anderen Trainer; die ausdrückliche D100-Startaktion gilt ausschließlich für den ausgewählten Trainer und die aktuelle Sitzung. Nachweislich andere erkannte Modelle bleiben abgelehnt. Die tatsächliche Modellangabe erscheint in der Gerätekarte. Veröffentlichter Mindestbuild für diesen Folgepatch: **446 / 2.50.446**; native Prüfung, Signatur und öffentliche Paketkontrolle sind erfolgreich.

Die bisherige Click-Anzeige „Empfängt“ war bereits nach der RideOn-Antwort gesetzt und beweist keine Taste. Build 446 trennt Verbindungsbereitschaft und tatsächlich erkannte Taste; unter **Empfangsdiagnose** stehen begrenzte Paketzähler, Tastenbitmap, Seitenfilter und letzter Pakettyp. Verlorene Benachrichtigungen beenden den Empfangszustand und verwenden die bestehende Wiederverbindung. Es werden keine neuen Controllerbefehle gesendet.

Zum linken Click beschreibt das unabhängige Referenzprojekt [TrainerHUD](https://github.com/hugoBourretDesmarais/TrainerHUD/blob/master/README.md#zwift-click-v2) einen zeitabhängigen Ausfall ohne kürzliche Zwift-Nutzung. Dies ist eine mögliche Ursache, keine Diagnose von Roberts Gerät. Nach frischer Verbindung Links/Minus sofort und erneut nach über einer Minute vergleichen. Ein unverändert neutraler oder fehlender Tastenstrom ist nicht durch andere Tastenmasken zu ersetzen. Ohne belegten Gerätetest gilt die linke Funktion weiterhin als offen.

## Prüfstand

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
5. Eine freie Fahrt oder eine bekannte Route wählen. **Demomodus ausschalten.** Mit **Fahrt mit D100 starten** eine einmalige Kopplung anfordern. Die Anfrage wartet auf die erste Trainerzuordnung und erforderliche Messdaten; der sichtbare Status nennt fehlende Voraussetzungen. Abbruch über **Kopplung abbrechen**. Nach Pause, Trennung, Gerätewechsel oder App-Hintergrund ist eine neue ausdrückliche Kopplung erforderlich.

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

Rückmeldung mit tatsächlich installiertem neuen Build: **„Build 446, BX-027/T04: Plus schwerer, Minus leichter, Stopp bestanden“** oder die konkrete Abweichung. Ohne reale Bestätigung bleibt dieser Prüfpunkt offen.

## Verhalten und Grenzen

Der bevorzugte Weg verwendet native FTMS-Simulation, sofern der verbundene Trainer sie tatsächlich meldet. Ein separater Kadenzsensor ist dafür optional. Ohne diese Fähigkeit steht der getrennte ERG-Pfad nur mit seinen echten Kadenz-, Profil- und Leistungsbereichsvoraussetzungen bereit.

Die Ganglast ist ein dokumentiertes Simulationsmodell aus den konfigurierten Zahnverhältnissen. Sie ist keine kalibrierte Nachbildung des gesamten mechanischen Antriebs. Bekannte Streckensteigung wird berücksichtigt; fehlende Höhe bleibt sichtbar und blockiert die Ganglast nicht. Die simulierte Lastanforderung bleibt zwischen 0 und 6 Prozent und wird bestätigt nachgeführt. An dieser Begrenzung können weitere Schaltwünsche keine höhere Last erzeugen.

**0 Prozent Simulation bedeutet weiterhin Roll-/Luftwiderstand, nicht 0 Watt.** Kurze Video-/Routenwartezeiten fordern diesen Grundwiderstand an. Nutzerpause, Hintergrund, Kontrollverlust, Verbindungsfehler und Stopp bleiben getrennte terminale Zustände.

## Wenn die Last unverändert bleibt

Den tatsächlich installierten Build, den Kopplungsstatus und die Anzeige beim Schalten nennen. Ein Screenshot des Bereichs **D100 / FTMS-Steuerung** mit sichtbaren Fähigkeiten, Modell und Firmware hilft, den konkreten Gerätepfad zu prüfen. Bei einer offenen Stoppwarnung zuerst am Gerät sicher anhalten und den angezeigten Wiederherstellungsweg verwenden. Keine Abnahme aus einem grünen Build oder einer wechselnden Gangnummer ableiten.

Herstellerangaben zum D100: [D100 mit Cog/Click](https://www.decathlon.de/p/rollentrainer-d100-interaktiv-mit-zwift-cog-und-click/355194/m8883242) · [D100-Support](https://support.decathlon.de/van-rysel-d100-1).
