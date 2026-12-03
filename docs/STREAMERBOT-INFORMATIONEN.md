# Welche Informationen FreakShow von Streamer.bot braucht

Stand:02.12.2026. **Umgesetzt sind der Gesamtimport1.1.0, korrelierte Ergebnisrückmeldungen und die Anzeige des Statusmoduls unter Einstellungen → Verbindungen in FreakShow1.6.0.** Die folgenden zusätzlichen Oberflächen/Funktionen sind Vorschläge; der geplante eigene Chat-Reiter bleibt weiterhin vertagt.

## Grunddaten

| Information | Wofür FreakShow sie braucht | Stand |
| --- | --- | --- |
| Bot-Name, Version, Instanz-ID | Richtige Instanz erkennen und Kompatibilität eingrenzen | `GetInfo` wird bereits abgefragt; das neue Statusmodul meldet ebenfalls die tatsächliche Bot-Version |
| Vorhandene Aktionen mit ID und Aktivierungszustand | Fehlende/deaktivierte FreakShow-Module erkennen | Prüfung ergänzt; sechs benötigte Aktionsnamen werden abgeglichen |
| Unterstützte Ereignisse und bestätigte Abos | Verstehen, ob Chat-/Emote-/Custom-Ereignisse tatsächlich empfangen werden können | Abos und Diagnose vorhanden; umfassender Fähigkeitsabgleich als sinnvoller nächster Ausbau |
| Verbundene Plattformkonten und Kanal-IDs | Zielkanal richtig zuordnen und „Socket offen“ von „Plattform angemeldet“ unterscheiden | Broadcaster-Abfrage vorhanden; die tatsächlich vom Bot gemeldeten Plattformfelder sind maßgeblich |
| Überwachte YouTube-Broadcasts und ihre IDs | Fehlenden aktiven Broadcast erkennen und Versandziele bestimmen | Sender prüft überwachte Broadcasts; eine gezielte Auswahl im Web wäre eine Erweiterung |
| Request-ID, Ausführungsergebnis, Teilfehler | Keine falsche Erfolgsmeldung, verständliche Diagnose | Neu implementiert; keine erneute Chat-Sendung bei Timeout |

Die vorhandene WebSocket-API bietet die genannten Grundabfragen. Ein offener Socket allein beweist weder eine Plattformanmeldung noch funktionierende Ereignis-Abos. Die Zuordnung ist eine Schlussfolgerung aus den getrennten API-Antworten. [Streamer.bot-WebSocket-Abfragen](https://docs.streamer.bot/api/websocket/requests), [offizieller Client: Abfragen und Rückgaben](https://streamerbot.github.io/client/api/requests)

Diese Informationen müssen nicht manuell abgeschrieben werden. FreakShow kann sie über die bestehende Bot-Verbindung abfragen. Die neue Statusaktion liest keine Zugangsdaten, vollständigen Globalvariablenlisten oder privaten Profile aus.

## Nützliche Funktionen – priorisiert

| Priorität | Funktion | Dafür benötigte Informationen |
| --- | --- | --- |
| Hoch | **Diagnose der gesamten Ausgabekette**: Browser → Bot → Bridge → Monitor/OBS | Verbindungsstufen, Abo-Bestätigung, korrelierte Bot-Antwort und tatsächlicher Ausgabe-Heartbeat. Die neue Aktion bestätigt die Bot-Ausführung, noch nicht, dass ein Bild auf dem Monitor sichtbar war. |
| Hoch | **Emote-/Chat-Diagnose und späterer Chat-Reiter** | Plattform, Nachrichten-ID/Zeit, Nutzer-ID/Anzeigename, Rollen/Badges, Emote-IDs/Bildadressen und Positionen im Text; Lösch-/Timeout-/Bannereignisse für konsistente Ansichten. Vorhandener Roster/Chat ist Grundlage. |
| Hoch | **Belohnungen zuverlässig zuordnen** | Stabile Belohnungs-ID, Name, Kosten, Aktivierung/Cooldown und auslösender Nutzer. Zuordnung per ID ist robuster als ausschließlich über umbenennbare Texte. |
| Mittel | **Ereignisübersicht für Follow, Sub, Raid und YouTube-Unterstützungen** | Vom installierten Bot tatsächlich angebotene Ereignisse, Nutzer, Menge/Betrag/Währung und Ereignis-ID; doppelte Meldungen müssen abgefangen werden. |
| Mittel | **YouTube-Ziel auswählen** | Überwachte Broadcast-ID, Titel und Status. Damit könnte der Nutzer bewusst einen Stream auswählen; aktuell berücksichtigt die Aktion alle überwachten Broadcasts. |
| Mittel | **OBS-Zustand und echte OBS-Leistungsdaten** | OBS-Verbindung, aktive Szene, Stream-/Aufnahmestatus sowie `GetStats`-Werte. Dafür braucht der Bot eine funktionierende OBS-Anbindung; das ist ein eigener Ausbau. |

Für OBS kann `GetStats` unter anderem `activeFps`, durchschnittliche Renderzeit und übersprungene Frames liefern. Das wären zusätzliche OBS-Renderdaten. Die bisherige FreakShow-Anzeige misst weiterhin die empfangenen Szenenbilder und ist nicht dieselbe Messgröße. [Offizielles OBS-WebSocket-Protokoll](https://github.com/obsproject/obs-websocket/blob/master/docs/generated/protocol.json)

Für spätere Chat-/Emote-Funktionen liefert die Plattformanbindung die Nachrichtenereignisse; `GetActiveViewers` und Emote-Abfragen können ergänzen. Welche Felder pro Plattform verfügbar sind, muss anhand der realen API-Version und Rechte geprüft werden. Keine Vollständigkeitszusage für Kick oder für nicht verbundene Plattformen. [Offizieller Client: Ereignisse und Abfragen](https://streamerbot.github.io/client/api/requests)

Musiktitel aus Pear Desktop/YouTube Music sind davon getrennt: Sie wären nur verfügbar, wenn eine konkrete Player-/Widget-Anbindung diese Daten tatsächlich bereitstellt. Eine Bot-Verbindung allein überträgt keinen Playerzustand von einem anderen Rechner.

## Was in diesem Auftrag geprüft wurde

- 52 kontrollierte CPH-Verhaltensprüfungen mit tatsächlichen C#-Quelldateien und einem Stub statt echter Plattformen. Dazu gehören Dry-Run-Typen, Teilfehler, Request-IDs, JSON-Escaping und Versionen.
- Reproduzierbare Generierung: sechs feste IDs, eingebetteter Quelltext gleich aktuellem C#, keine AutoRun-Aktion/neuen Trigger und konsistente Einzelimporte.
- JS-Verhalten: angenommene Aktion gegen fertiges Ergebnis, falsche/verspätete IDs, Protokollfehler, Timeout/Abbruch ohne Wiederholung, Eingabefeld erhalten, Enter-Sperre und Prozess-Zustandswechsel während einer offenen Anfrage.
- Isolierter Browser: Fehler/Teilerfolg/Erfolg, Timeout, Abbruch mit Wiederverbindung, Hinweis bleibt sichtbar, DE/EN/ES bei320px sowie ausgelieferter Gesamtimport gleich Datei. Alle11 Browserfälle erfolgreich.
- Die Importdatei wurde nicht in den persönlichen Bot importiert; keine echten Nachrichten oder Kategorienwechsel ausgelöst. Die C#-Tests sind keine Kompilierung im tatsächlichen Streamer.bot-Host.

Ergebnisse und Paket-/Gesamttestnachweise: `G:/ki/analysen/freakshow-streamerbot-import-20261202/`. Die aktuelle Datei ist [FreakShow.sb](../FreakShow.sb); Einrichtung siehe [STREAMERBOT-IMPORT.md](../STREAMERBOT-IMPORT.md).
