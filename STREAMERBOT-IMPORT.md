# FreakShow – Streamer.bot-Gesamtimport 1.1.0

Verwende für die normale Einrichtung **FreakShow.sb**. Die Datei enthält alle sechs FreakShow-Aktionen aus demselben Quellstand. Die Einzelimporte sind für gezielte Wartung gedacht; ein neues Statusmodul allein aktualisiert keine älteren Geschwisteraktionen.

## Einrichten oder aktualisieren

1. Streamer.bot ab1.0.0 öffnen und **Import** wählen; `FreakShow.sb` laden oder den Inhalt der Datei einfügen. Ab FreakShow1.6.0 liefert auch **Einstellungen → Verbindungen → Chat-Importcode kopieren** denselben vollständigen Import.
2. In der Vorschau alle sechs Aktionen in der Gruppe **FreakShow** prüfen und aktualisieren/importieren. Gleichnamige Einträge werden von Streamer.bot standardmäßig überschrieben; eigene Ergänzungen an diesen Aktionen vorher exportieren. Die bestehenden fünf Aktions-IDs bleiben erhalten, die Statusaktion kommt neu hinzu. [Offizielle Importanleitung](https://docs.streamer.bot/guide/core/import-export)
3. Die bestehende WebSocket-Anmeldung unter **Verbindungen** weiterverwenden. Bei der nächsten Verbindung beziehungsweise einer Änderung der Aktionsliste prüft FreakShow die vorhandenen und aktivierten Aktionen. Das neue Statusmodul meldet Importversion und Bot-Version. Es schreibt nichts in den Chat.
4. Für die Ergebnisanzeige die aktuelle FreakShow-App1.6.0 verwenden. Eine ältere App kann die bestehenden Aktionen weiterhin aufrufen, wertet die neuen Bestätigungen aber noch nicht aus. Die persönliche App-Installation wurde durch das Erstellen dieses Imports nicht automatisch ersetzt.

Die Datei enthält keine persönlichen Verbindungsdaten, keine neuen automatisch auslösenden Trigger und keine Aktion, die beim Import selbst ausgeführt wird. Ein Test im echten Bot wurde nicht automatisch durchgeführt.

## Enthaltene Aktionen

| Aktion | Aufgabe |
| --- | --- |
| FreakShow - Chat Sender | Bestehendes Senden über Twitch/YouTube/Kick; ergänzt Ergebnis, Teilfehler und optionalen Dry-Run |
| FreakShow - Output Receiver Live | Übernimmt bestehende Video-/Game-Steuerungs-Ausgabezustände und Laufzeiten |
| FreakShow - Resolve Output | Liefert bestehende Game-Steuerungswerte an nachfolgende Unteraktionen |
| FreakShow - Process Event | Bestehender Kategorienwechsel bei EXE-Start, jetzt mit korreliertem Ergebnis |
| FreakShow - Just Chatting | Bestehender manueller Kategorienwechsel, ebenfalls mit Ergebnis |
| FreakShow - Integration Status | Neue reine Leseaktion: Bot-Version, Version dieses Statusmoduls und unterstütztes Ergebnisprotokoll |

## Was verbessert wurde

- Ein reproduzierbarer Generator erstellt Gesamt- und Einzelimporte aus den aktuellen C#-Dateien. Ein Test vergleicht jeden eingebetteten Quelltext und die festen IDs. Die früher voneinander unabhängigen Modulnummern wurden für den neuen Gesamtimport unter1.1.0 zusammengeführt.
- Eine `DoAction`-Annahme gilt nicht mehr als Erfolg der eigentlichen Aktion. FreakShow wartet auf eine passende Ergebnis-ID. Fehler und Teilerfolge erhalten den eingegebenen Text; bei ausbleibender Antwort wird nach12Sekunden „unbestätigt“ angezeigt. Es gibt keinen automatischen erneuten Chatversand.
- CPH-Sendefunktionen liefern `void`. „Angenommen“ bedeutet daher, dass der Sendeaufruf ohne gemeldeten Fehler ausgeführt wurde; eine tatsächliche Zustellung beim Chatdienst ist damit nicht bewiesen. [Twitch-Sendemethode](https://docs.streamer.bot/api/csharp/methods/twitch/chat/send-message), [YouTube-Sendemethode](https://docs.streamer.bot/api/csharp/methods/youtube/chat/send-youtube-message), [Kick-Sendemethode](https://docs.streamer.bot/api/csharp/methods/kick/chat/send-kick-message)
- YouTube-Ergebnisse zählen jeden überwachten Broadcast einzeln. Scheitert nur ein Teil, wird kein pauschaler Erfolg gemeldet. Erneutes manuelles Senden kann bereits erfolgreiche Ziele erneut erreichen.
- `dryRun=true` validiert, ohne zu senden. Auch als Text übergebene boolesche Werte werden verarbeitet; vorhandene ungültige Werte brechen vor einem Versand ab. Das bestehende konservative500-Zeichenlimit wird auch in der Aktion geprüft. Dies ist keine Zusage, dass jeder Plattformdienst alle500Zeichen annimmt.
- Der Bot schreibt keine vollständigen Nachrichtentexte oder Exception-Inhalte in die neuen Standarddiagnosen/Ergebnisereignisse.
- Auch die Hauptseite verbindet sich nach einem Socket-Abbruch alle fünf Sekunden erneut. Während die Verbindung offen ist oder gerade aufgebaut wird, läuft kein zusätzlicher Verbindungsversuch. Ein bewusstes manuelles Trennen stoppt diesen Loop. Der vorhandene Overlay-Wiederverbindungsweg bleibt erhalten.

## Ergebnisprotokoll für eigene Aufrufer

FreakShow setzt das Argument `freakShowRequestId` automatisch. Eigene Aufrufer können eine eindeutige ID mit höchstens200Zeichen übergeben. Eine Aktion ohne ID behält ihre bisherigen normalen Funktionen, sendet aber kein korreliertes Ergebnis. Die Grenze200 betrifft die ID, nicht die Nachrichtenlänge.

Der Custom-Broadcast enthält die Felder `freakShowEvent`, `freakShowProtocol=1`, `freakShowImportVersion=1.1.0`, `freakShowRequestId` und das Objekt `freakShowResult`. Die booleschen Ergebnisfelder sind verschachtelt, damit sie keine flachen Custom-Trigger auslösen.

Ereignisse sind `integration.status`, `chat.result`, `process.result` und `manual.result`. Das Ergebnis enthält `success`, `result`, `error`; je nach Aktion zusätzlich Plattform-Teilergebnisse, YouTube-Zähler oder Bot-Version/Fähigkeiten. Eine bestätigte übersprungene Prozess-Stoppaktion ist neutral; sie ändert keine Kategorie. Eine Versionsantwort bestätigt ausschließlich das Statusmodul. Die tatsächliche Chat-/Prozessaktion wird bei ihrem eigenen Aufruf geprüft.

Regenerieren: `New-StreamerBotImport.ps1`. Der normale Build ruft den Generator ebenfalls auf. Keine Live-Konfiguration wird dabei gelesen. Weitere Daten und sinnvolle Ausbauschritte stehen in [docs/STREAMERBOT-INFORMATIONEN.md](docs/STREAMERBOT-INFORMATIONEN.md).

## Einzelne Videos mit optionalem gleichnamigem Chatkommando

Im Reiter **Videos** das gewünschte Video wählen, seinen Streamer.bot-Trigger einschalten und **Streamer.bot-Import** öffnen. Der Dialog bietet **Mit Chatkommando** an. Eingeschaltet kopiert er einen Importcode mit genau einer Aktion und einem verknüpften Kommando; ausgeschaltet enthält er nur die Aktion und weder Kommando noch Command-Triggered-Eintrag. In Streamer.bot über **Import** einfügen und die im Dialog genannten Einträge importieren; bei „Mit Chatkommando“ die Aktion und das Kommando zusammen auswählen. Der Kommandotext entspricht dem vorhandenen Triggernamen, ohne hinzugefügtes `!`. Beispiel: Trigger `Horror_Test` → Chatkommando `Horror_Test`; ein bereits vorhandenes `!` bleibt erhalten. Der normale Custom-Event-Schlüssel bleibt ebenfalls exakt gleich.

Die Standardquelle des generierten Kommandos ist Twitch, es ist aktiviert, für alle Nutzer freigegeben und besitzt keine zusätzlichen Cooldowns. Weitere Quellen, Rechte und Cooldowns bei Bedarf in Streamer.bot unter **Commands** einstellen. Nachrichten des Botkontos und interne Botnachrichten werden ignoriert. Vorhandene eigene Kommandos für denselben Trigger prüfen, damit zwei verknüpfte Aktionen nicht doppelt auslösen. Die erzeugten IDs bleiben für denselben Trigger stabil; beim erneuten Import die gewünschten Aktualisierungen in der Importvorschau prüfen. Ändert man den Triggernamen, wird daraus ein neuer Import mit neuen IDs; ein altes Kommando gegebenenfalls im Bot entfernen.

Über **C#-Code** bleibt der bisherige manuelle Weg verfügbar. Ohne Browser-gzip-Unterstützung meldet der Dialog den Fehler und bietet diesen Weg an. Die anderen bestehenden C#-Dialoge (etwa Game-Steuerung) werden durch diese Video-Erweiterung nicht auf Chatkommandos umgestellt. Die oben beschriebenen sechs zentralen FreakShow-Aktionen im Gesamtimport erhalten weiterhin keine neuen automatischen Trigger; nur dieser ausdrücklich gewählte Einzelimport enthält das Chatkommando.

Formatbeleg: öffentliches offizielles [Quotes-Commands-Beispiel](https://github.com/Streamerbot/docs/blob/25fcaebc801d3ca2d3a1b9132abdd821feef713e/streamerbot/4.examples/quotes-commands.md), dessen Import ausschließlich als Daten gelesen wurde (Command-ID und Trigger-Typ401). Fremde Aktionsquellen wurden nicht übernommen oder ausgeführt. Die Implementierung nutzt FreakShows vorhandenes SBAE-/gzip-/UTF8-Format und die bestehende C#-Quelle. Ein tatsächlicher Import und Plattformtest im persönlichen Streamer.bot bleibt separat erforderlich.

### Vorgabe und einzelne Auswahl

Unter **Einstellungen → Extras → Chatkommando standardmäßig hinzufügen** wird die Vorgabe für neu geöffnete Video-Importdialoge gespeichert. Ohne gespeicherte Vorgabe ist sie aus. Im Dialog selbst ist **Mit Chatkommando** unabhängig davon umschaltbar; die Wahl gilt nur für diesen Import und ändert den gespeicherten Standard nicht. Die Aktion, ihre ID und die C#-Ausgabe bleiben in beiden Varianten gleich. Bei „aus“ sind `commands` und `action.triggers` leer. Bereits im Bot importierte Aktionen und Kommandos bei Bedarf direkt in Streamer.bot prüfen/anpassen; FreakShow verwaltet damit keine vorhandenen Bot-Kommandos fern. Insbesondere das Wiederimportieren derselben Aktion mit anderer Triggerliste muss in der Importvorschau geprüft werden.

Beim Umschalten wird der Import neu erstellt; bis die aktuelle Auswahl fertig ist, bleibt Kopieren gesperrt. Ältere Fertigstellungen und Fehler überschreiben die neue Auswahl nicht. Ein fertiggestellter Import wird nur im weiterhin geöffneten Importmodus automatisch kopiert. Der manuelle C#-Modus bleibt unverändert verfügbar.
