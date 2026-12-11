# Puls und Blutsauerstoff in BikeXercise

## Stand

BX-028 ergänzt Pulsquellen aus Bluetooth und Apple Health. BX-029 zeigt die letzte Blutsauerstoffmessung aus Apple Health separat mit Herkunft und ursprünglicher Messzeit. Implementierung, lokale Tests und Apple-CI einschließlich Signatur/Pages sind für [Build 445 / 2.50.445](https://github.com/p1337/BikeXercise/actions/runs/48780954272) erfolgreich. Der direkte öffentliche Paketabruf war in diesem Lauf nicht unabhängig möglich; Geräteprüfung erst bei tatsächlich installiertem Build 445. Reale Ring-/Watch-/Bluetooth-Abnahmen bleiben offen.

## TCM Smart Ring vorbereiten

1. Ring in **Oplayer Smart Life → Einstellungen → Meine Smart-Geräte** verbinden und synchronisieren.
2. Auf dem iPhone **Apple Health → Profil → Apps → Oplayer Smart Life** öffnen. Die dort tatsächlich angebotenen Schreibkategorien für **Herzfrequenz** und **Blutsauerstoff** erlauben. Falls erforderlich die Health-Verbindung zuerst in Oplayer einschalten.
3. In Apple Health bei **Herzfrequenz** beziehungsweise **Blutsauerstoff → Alle Daten anzeigen** prüfen, ob eine echte Messung mit der Ring-App als Quelle vorhanden ist. Die Kategorien getrennt prüfen: allgemeine Health-Unterstützung bestätigt noch keinen SpO₂-Export.
4. In BikeXercise **Indoor → Puls und Blutsauerstoff → Ring, Apple Watch und Health** öffnen und **Puls und SpO₂ aus Health verbinden** wählen. Im iOS-Dialog nur die gewünschten Lesekategorien freigeben. Die Seite ist auch über **Einstellungen → Fahrrad & Aufzeichnung → Puls und Blutsauerstoff** und über **Messquellen** erreichbar.
5. Unter **Letzte Health-Messungen · 24 Stunden** Wert, Quelle und Originalzeit vergleichen. Die begrenzte Abfrage liest bis zu 64 aktuelle Proben je Messgröße aus den letzten 24 Stunden. Nach einmaliger Aktivierung liest BikeXercise beim Öffnen und während der App-Nutzung automatisch; „Jetzt aktualisieren“ ist zusätzlich verfügbar.

Tchibo nennt standardmäßig 30 Minuten für die Synchronisierung mit Oplayer und eine Einstellmöglichkeit unter „Aktivität & Wellness“. Das ist keine Zusage einer kontinuierlichen Übertragung an Apple Health. Der genaue Hardwaretyp und ein offener direkter Bluetooth-Puls-/SpO₂-Dienst sind anhand der Bezeichnung „TCM Smart Ring“ allein nicht nachgewiesen. BikeXercise sendet keine geratenen Herstellerbefehle.

## Welche Pulsquelle zählt während der Fahrt?

| Auswahl | Verhalten |
|---|---|
| Automatisch | Frischer Bluetooth-Puls zuerst, sonst eine selbst noch frische Health-Pulsmessung. Die bestehende bevorzugte Bluetooth-Sensorwahl bleibt wirksam. |
| Nur Bluetooth | Ausschließlich ein frischer verbundener Bluetooth-Pulsmesser; fehlt er, bleibt der aktuelle Puls leer. |
| Nur Apple Health | Ausschließlich eine frische verfügbare Health-Pulsmessung; fehlt sie, bleibt der aktuelle Puls leer. |

Aktueller Puls verfällt nach fünf Sekunden ab seiner ursprünglichen Messzeit. Ein späterer Abruf macht eine alte Probe nicht neu. Manuell in Health eingetragene oder zusammengefasste längere Pulsproben werden nicht als aktueller Fahrpuls verwendet. Alte Health-Messungen bleiben separat mit Datum und Quelle sichtbar. SpO₂ wird immer als letzte Messung gezeigt, nicht als laufender Trainingspuls.

Für die Apple Watch werden die tatsächlich auf dem iPhone verfügbaren Health-Messungen gelesen. Die Funktion startet kein Watch-Training und behauptet keine eigene direkte Live-Verbindung. Ein normaler Bluetooth-Pulsmesser kann direkt über die bestehende Sensorsuche verbunden werden.

## Geräteprüfungen nach dem verifizierten Update

### BX-028/T01 – Bluetooth-Puls

Pulsmesser verbinden, „Nur Bluetooth“ wählen und den angezeigten Puls mit dessen Anzeige vergleichen. Über „Messquellen → Puls“ gegebenenfalls den bevorzugten Sensor auswählen. Messung beenden beziehungsweise den Sensor ablegen; spätestens nach der Frist darf kein alter aktueller Puls weiterlaufen. Geräte mit Kontaktmeldung müssen fehlenden Hautkontakt sofort berücksichtigen. Indoor-/Outdoor-Aufzeichnung darf alte Werte nicht unbegrenzt fortschreiben. D100-Verbindung und Schaltung separat wie in [D100_TEST.md](D100_TEST.md) prüfen.

### BX-028/T02 – Health-Puls von Ring oder Watch

Health-Lesefreigabe erteilen und die letzte verfügbare Herzfrequenz mit Health vergleichen. Quelle und Originalzeit müssen übereinstimmen. Eine ältere Ring-/Watch-Messung darf im Bereich „Letzte Messungen“ stehen, aber nicht als aktueller Puls erscheinen. „Nur Apple Health“ muss bei fehlenden aktuellen Daten einen Strich zeigen. Health in BikeXercise ausschalten: Messungen entfernen und keine verspätete Antwort wieder einblenden. Bei erneuter Aktivierung neu lesen.

### BX-029/T01 – SpO₂

In Oplayer eine verfügbare Blutsauerstoffmessung synchronisieren, anschließend prüfen, ob sie in Apple Health angekommen ist. In BikeXercise müssen Prozentwert, Originalzeit und Quelle übereinstimmen. Ein Health-Wert von 0,98 entspricht 98 %. Ohne übertragenen beziehungsweise lesbaren SpO₂-Wert bleibt die Anzeige leer; es wird kein Ersatzwert erzeugt.

**Rückmeldung:** Buildnummer + Test-ID + „Bestanden“ oder „Fehler“ mit beobachtetem Verhalten. Ohne tatsächliche Gerätebestätigung bleiben die Prüfpunkte offen.

## Primärquellen

- [Tchibo: Smart-Ring-Anleitung](https://www.tchibo.de/service/documents/cc5d2931e0efe8bdf0e9c4f8a6948cd549efc7417c1203508fa1bdd2796c9e3e/Anleitung.pdf)
- [Oplayer Smart Life im App Store](https://apps.apple.com/de/app/oplayer-smart-life/id1533749122)
- [Apple: Health-Daten verwalten und Apps freigeben](https://support.apple.com/de-de/108779)
- [Apple: HealthKit-Lesefreigabe und Sichtbarkeit von Ablehnungen](https://developer.apple.com/documentation/healthkit/authorizing-access-to-health-data)
- [Apple: Sauerstoffsättigung](https://developer.apple.com/documentation/healthkit/hkquantitytypeidentifier/oxygensaturation)
- [Apple: Prozent-Einheiten](https://developer.apple.com/documentation/healthkit/hkunit/percent())
- [Apple: Workout über Watch und iPhone](https://developer.apple.com/documentation/healthkit/building-a-multidevice-workout-app)
