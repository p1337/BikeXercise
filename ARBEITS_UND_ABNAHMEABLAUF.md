# BikeXercise: Verbindlicher Arbeits- und Abnahmeablauf

Dieser Ablauf gilt für jeden Entwicklungsauftrag und jeden stündlichen Lauf. [TODO.md](TODO.md) führt die Aufgaben, [ABNAHME_OFFEN.md](ABNAHME_OFFEN.md) führt die noch nicht bestätigten Abnahmepunkte. Ein veröffentlichter Build bedeutet **zur Prüfung bereit**, nicht **abgenommen** oder **erledigt**.

## Vom Auftrag bis zur Abnahme

1. **Aufgabe annehmen.** Ist-Zustand im aktuellen Branch, in TODO.md, im zuletzt erreichbaren Build und anhand vorhandener Rückmeldungen prüfen. Ziel, betroffene Bereiche, konkrete Schritte, Abhängigkeiten und prüfbare Kriterien mit Ticket-ID in TODO.md festhalten.
2. **Fertigstellen und intern testen.** Implementieren, passende Tests ausführen, Fehler korrigieren und erneut testen. Abhängigkeiten und echte Blocker dokumentieren. Interne Teilaufgaben dürfen als nachgewiesen markiert werden; der Gesamtpunkt bleibt bis zur Nutzerabnahme offen.
3. **Hochladen und veröffentlichen.** Nach geltender Freigabe committen, den passenden Build hochladen und veröffentlichen. Kein zusätzlicher App-Build für reine Dokumentationsänderungen.
4. **Nach der Veröffentlichung prüfen.** Den tatsächlich erreichbaren Stand prüfen: richtige Version am Installationslink, erforderliche Signatur und Paket, relevante verfügbare Funktionstests. CI-Erfolg, erfolgreiche Veröffentlichung und reale Geräteabnahme getrennt ausweisen. Fehlende Nachweise nicht als bestanden darstellen.
5. **Robert zur Prüfung vorlegen.** Den konkreten Prüfpunkt mit Ticket-/Test-ID, Build und Link, erforderlichem Gerät/Zubehör, Bedienungsschritten und erwartetem Ergebnis in die offene Prüfliste aufnehmen. Robert erhält die vollständige aktuelle Liste bei jeder Zusammenfassung; testbereite, noch nicht testbereite und blockierte Punkte sind unterscheidbar. Keine Prüfaufgabe als testbereit ausgeben, bevor der passende Stand verifiziert erreichbar ist.
6. **Erst nach Roberts Rückmeldung abschließen.** Ein ausdrückliches OK für den betreffenden Punkt und die geprüfte Fassung dokumentieren. Nur diesen Prüfpunkt aus der offenen Liste nehmen; die übrigen unverändert weiterführen. Den Gesamtpunkt in TODO.md erst schließen, wenn alle zugehörigen Kriterien und erforderlichen Nutzerprüfungen bestätigt sind. Schweigen, Download, grüner Build und eigene Tests gelten nicht als Zustimmung. Bei Änderungswunsch bleibt der Punkt offen oder wird wieder geöffnet: ändern, veröffentlichen, prüfen und erneut vorlegen.

## Offene Liste und stündliche Fortsetzung

- Die offene Prüfliste ist fortlaufend, vollständig und nach Ticket-/Test-ID nachvollziehbar. Bestätigt Robert einen von 100 Prüfpunkten, enthält die nächste Liste 99, sofern kein neuer Punkt hinzukommt. Bestätigungen mit Punkt, geprüftem Build und Datum in der Projekthistorie festhalten. Keine sensiblen Testdaten oder Gerätekundenkennungen ins Repository übernehmen.
- Vor **jeder** Zusammenfassung TODO.md und die offene Prüfliste erneut abgleichen. Gibt es eine nächste freigegebene, ausführbare Aufgabe, direkt weiterarbeiten; weder ein Commit noch ein gestarteter Build oder die Zusammenfassung beendet den Auftrag. Auf eine Prüfung oder Entscheidung nur für den davon betroffenen Punkt warten; unabhängige Aufgaben weiterbearbeiten.
- Wenn ein Lauf an eine Laufzeitgrenze kommt oder gerade kein weiterer Punkt ausführbar ist, den verifizierten Stand, die verbleibenden Punkte und den nächsten Schritt sichern und beim nächsten stündlichen Lauf wieder aufnehmen. Kein festes Enddatum. Der Auftrag ist erst abgeschlossen, wenn keine offenen TODO-Punkte einschließlich ausstehender Abnahmen übrig sind, oder wenn Robert ausdrücklich stoppt.

## Kurzes Briefing nach jedem Lauf

- Robert erhält nach dem letzten Abgleich genau ein kurzes Briefing: **Dieser Lauf** (was geändert wurde), **Geprüft/veröffentlicht** (mit Build oder Link, sofern vorhanden), **Offen** (einschließlich neuer konkreter Abnahmeschritte) und **Als Nächstes** (Ticket und konkreter Arbeitsschritt). Das gilt auch bei fehlgeschlagenem Build oder ohne neue Veröffentlichung. Vollständige aktuelle Abnahmeliste beilegen oder verlinken; keine abgenommenen Punkte wiederholt vorlegen.
- Das Briefing im privaten Dot-Chat senden, wenn der Nachrichtenversand aus dem Lauf verfügbar ist, sonst als Abschlussbericht im bestehenden BikeXercise-Chat. Nicht auf eine Antwort warten: unabhängige freigegebene Arbeit gleich fortsetzen, wenn Laufzeit verbleibt. Andernfalls den angekündigten Punkt im nächsten planmäßigen Lauf aufnehmen. Bereits begonnene und nur vorgemerkte Arbeiten klar unterscheiden.

**Beispiel für einen Prüfpunkt, keine neue Aufgabe:** „Akzentfarbe, Build Nr. X: Einstellungen öffnen, Blau auswählen, beide Hauptreiter prüfen, App neu starten. Erwartet: Akzentfarbe bleibt erhalten; Warnfarben und Standard-Wiederherstellung funktionieren. Rückmeldung: Farben OK oder konkrete Änderung.“
