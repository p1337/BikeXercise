# BikeXercise – verbindliche Arbeitsanweisung

Gilt repositoryweit. [TODO.md](TODO.md) ist die gemeinsame Aufgaben- und Abnahmeliste.

Der [verbindliche Arbeits- und Abnahmeablauf](ARBEITS_UND_ABNAHMEABLAUF.md) ist vor jedem Auftrag und jedem stündlichen Lauf zu lesen. Die [offene Prüfliste](ABNAHME_OFFEN.md) bleibt vollständig. Veröffentlichung bedeutet nur „zur Prüfung bereit“; ein Ticket wird erst nach Roberts ausdrücklicher Abnahme geschlossen. Vor jeder Zusammenfassung offene Aufgaben abgleichen und bei ausführbaren Punkten direkt weiterarbeiten.

1. Vor jedem Programmierauftrag den aktiven Branch und TODO.md lesen. Jeden neuen Wunsch zuerst mit ID, Priorität, genauer Anforderung, betroffenen Bereichen, technischen Teilaufgaben, Risiken, Abhängigkeiten, Tests und objektiven Abnahmekriterien in TODO.md speichern. Nebenwünsche nicht vergessen.
2. Aufgabenbeschreibung committen, bevor Implementierung als begonnen gilt. Keine nicht committed Entwürfe als fertig zählen.
3. In Prioritätsreihenfolge implementieren, testen, Fehler korrigieren und erneut testen. Innerhalb des laufenden Auftrags alle ausführbaren Teilaufgaben bearbeiten, nicht nach erstem Teilerfolg stoppen. Bei externen Blockern unabhängige Aufgaben fortsetzen. Bei Zeit-/Werkzeuggrenzen tatsächlichen Stand sichern und verbleibende Schritte offen dokumentieren; keine Arbeit nach Ende des Auftrags behaupten.
4. Vor Code-Commit aktuelle Branch-Spitze prüfen und konkurrierende Änderungen erhalten. Keine Secrets, UDIDs, WLAN-Passwörter oder personenbezogene Daten committen. Bundle-ID de.p1337.LoRaLab, vorhandene Profile, Fahrten und Videos erhalten.
5. Status und Belege in TODO.md aktualisieren: Commit, konkrete Tests, Build/CI-Link, Deployment und ausstehende Geräteabnahme. Nur vollständig nachgewiesene Teilaufgaben abhaken. Ticket erst bei erfüllten Abnahmekriterien schließen. Grüner Build ist kein Hardwaretest.
6. Fehlende Zugänge, Hardware und Nutzerfreigaben als Blocker mit konkretem nächsten Schritt festhalten. Keine neue Anforderung verdrängt eine ältere offene Aufgabe. Widersprüche transparent lösen; Historie bewahren.
7. Abschlussbericht mit erledigten Teilaufgaben, offenen Punkten, Tests, letztem gültigem Build und TODO-Link. Beim nächsten Auftrag zuerst offenen Stand und CI überprüfen.

## Release-Definition
Passende Tests ausgeführt; Code und Aufgabenstatus committed; tatsächliche Signatur und erforderliche Entitlements, OTA-Manifest, IPA-URL, Release-Version und Pages-Deployment geprüft. Geräteabhängige Funktionen erst nach bestätigtem Gerätetest abschließen. Aktualisierte Aufgabenliste nicht allein als fertige Implementierung ausgeben.

## Schutzrechte und App-Store-Freigabe
Vor öffentlicher Veröffentlichung neuer potenziell patentfähiger Konzepte BX-011 beachten. Keine vertraulichen Erfindungsdetails ins öffentliche Repository übernehmen. Lizenzrechte, Hinweise und Herkunftsnachweise erhalten; [IP_AND_LICENSES.md](IP_AND_LICENSES.md) bei Änderungen aktualisieren. Die [App-Store-Freigabecheckliste](APP_STORE_READINESS.md) ist für eine öffentliche App-Store-Einreichung zusätzlich verbindlich. Keine pauschalen Rechts-/Datenschutzbehauptungen, keine kostenpflichtigen Aktionen und keine Einreichung ohne ausdrückliche Freigabe.
