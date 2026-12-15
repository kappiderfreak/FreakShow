# FreakShow – Änderungen

## 1.7.1

- Der kopierte C#-Code für Video-Trigger kompiliert jetzt mit den Standardreferenzen einer neuen Streamer.bot-Aktion. Er benötigt keine zusätzlichen Newtonsoft-DLL-Verweise und keine using-Direktiven. Die mit Streamer.bot gelieferte JSON-Bibliothek verarbeitet die Ereignisdaten weiterhin; Trigger, Zahlen, Listen und Sonderzeichen bleiben erhalten. Nicht serialisierbare Einzelwerte blockieren nachfolgende Variablen nicht.
- Der Video-Code-Dialog erklärt auf Deutsch, Englisch und Spanisch das vollständige Ersetzen des Editorinhalts mit Strg+A bzw. Ctrl+A. Manuell kopierter Code und importierte Video-Aktionen verwenden denselben geprüften Quelltext.

## 1.7.0

- Bildvorschauen in der Gesamtübersicht verwenden jetzt denselben Medienpfad wie der Bilder-Editor. Sie laden über Loopback und die eigene LAN-Adresse aus /content/, auch bei Leerzeichen und Sonderzeichen im Dateinamen. Gespeicherte Bildpfade und Positionen bleiben unverändert.

- Bilder reagieren beim Ein-/Ausblenden und Positionieren schneller: erfolgreiche Abfragen folgen nach 250 ms statt des bisherigen 1500-ms-Intervalls. Es läuft stets nur eine Bildabfrage; bei Ausfällen werden die Wiederholungen bis auf 5 Sekunden verlängert. Fehlerantworten verändern die zuletzt gültige Bildanzeige nicht.

- Bilder lassen sich wieder zuverlässig ein- und ausschalten: Der atomare Austausch vorhandener Bildlisten funktioniert nun auch unter der eingebetteten Windows-PowerShell-Laufzeit. Fehlgeschlagene Speicherungen werden gemeldet und der Bildschalter zurückgesetzt.
- Programmeinstellungen, Sicherung/Wiederherstellung, Medienordner, Updateprüfung und Audiogerätesuche sind über die eigene LAN-Adresse und Loopback gleichermaßen bedienbar. Gerätefreigabe, Kontroll-Token und Herkunftsprüfung bleiben erhalten. OBS-Szenenlisten und der ältere PNG-Bildabruf sind ebenfalls über beide Adressen für freigegebene Geräte erreichbar. Diese Leseabfragen benötigen keinen Bedien-Token; Gerätefreigabe und Prüfung der eigenen Herkunft gelten weiterhin.

## 1.6.10

- Die Vorschau der Gesamtübersicht passt auf breiten Fenstern in die Höhe zwischen Hinweisen und Bedienelementen. Dadurch entfällt die zusätzliche rechte Editor-Scrollleiste, ohne Speicherfelder abzuschneiden oder das Seitenverhältnis zu ändern. Schmale Fenster scrollen weiterhin mit der Seite.

## 1.6.9

- Gesamtübersicht folgt dem Video-Reiter: gemeinsame 320px-Listenspalte, bündiger Titel/Trennstrich und Scrollbereich sowie kompakte Zeilen mit identischen Maßen, Schrift- und Auswahlzuständen. Typ, vollständiger Name im Hinweis und An/Aus-Status bleiben erkennbar.
- Filter und Suche stehen kompakt über der Liste, die Erläuterung bei der Bearbeitung. Positionieren, Gruppenbindung und Speichern bleiben unverändert; Desktop links/rechts, schmale Fenster gestapelt.

## 1.6.8

- Gesamtlautstärke und Nur-Ton-Stumm lassen sich auch über die freigegebene LAN-Bedienseite speichern. Eine eigene, auf Lautstärke/Stumm begrenzte Route erhält die lokalen Schutzregeln für Programmordner, Sicherungen und weitere administrative Einstellungen.
- Der Füllbalken der Gesamtlautstärke folgt jetzt beim Laden und Verstellen dem tatsächlichen Prozentwert. Gespeicherte Werte erreichen die eigenen Medien und die HTML-Ausgabe weiterhin ohne Wiedergabeneustart.
- OBS-Szenenübertragung und Plugin-ZIP stehen im eigenen Einstellungsbereich OBS. Der Bereich Verbindungen enthält die übrigen Anbindungen.

## 1.6.7

- Übersicht verwendet dieselbe themenabhängige Scrollleiste wie die bestehenden Inhaltslisten. Der Listeninhalt erhält Platz neben dem Scrollbalken.
- Der vorhandene linke Randknopf klappt nun auch die Übersichtsliste ein und aus. Editorfläche, Animation, Tastaturfokus und gespeicherter Zustand folgen den anderen Bereichen; auf schmalen Fenstern bleibt kein leerer Listenbereich stehen. Auswahl, Filter und Positionsentwurf bleiben beim Ein-/Ausblenden erhalten.

## 1.6.6

- Einstellungen / Verbindungen / OBS bietet das Windows-Plugin 2.1.0 direkt als ZIP an, einschließlich Versionsangabe und Installationsanleitung auf Deutsch, Englisch und Spanisch. Das Paket funktioniert ohne externen Downloadserver und kann auf den OBS-Rechner übertragen werden.
- Build prüft Paketgröße, Prüfsumme, Plugin-Binärdateien und den zugehörigen Quellstand. Fehler beim Download sind sichtbar und können erneut geprüft werden.
- LAN-Hinweise und Verbindungsfehler werden getrennt übersetzt. OBS- und Streamer.bot-Verbindungen bleiben erhalten.

## 1.6.5

- OBS-Plugin2.1: Werkzeuge / FreakShow-Verbindung mit eigenem OBS-Namen, lokaler IPv4-Schnittstelle und Bild-Port. Private Konfiguration ohne Szeneneintrag; Änderungen ab nächster Verbindung.
- FreakShow fragt Namen und Bild-Port am ausdrücklich gewählten OBS-WebSocket-Ziel ab. Verbundenes OBS, Ziel-IP/Steuerport und tatsächlicher Bild-Port werden zusammen angezeigt. Kein automatischer Wechsel zu anderen OBS-Installationen.
- Ziel-Bildraten30/60/90/120/144, tatsächliche FPS weiterhin getrennt gemessen und durch OBS-Quelle/Hardware begrenzt. Keine ungefragte Änderung der globalen OBS-Ausgabe-Bildrate.
- Exakt unveränderte Alphaebenen werden wiederverwendet; schnelle Konvertierung transparenter/opaker Pixel erhält verlustfreie Transparenz und RGB4:4:4. Isolierter Ultrawide-Test etwa34→50Bilder/s, keine144FPS-Zusage.

## 1.6.4

- OBS-Szenen über eine dauerhafte Bildverbindung: RGB4:4:4-JPEG mit separater verlustfreier Transparenz, bis4K und wählbarer Zielrate30/60FPS. Aufnahme, Kompression und Versand laufen getrennt; begrenzte Puffer verwerfen veraltete Bilder.
- Einstellungen / Verbindungen / OBS für lokalen oder zweiten Rechner: OBS-WebSocket5, privates Passwort, Bildgröße/Qualität/LAN-Bildport, Status auf Deutsch/Englisch/Spanisch und erneuter Verbindungsversuch nach5Sekunden bei Abbruch. Intakte Verbindungen bleiben bestehen.
- FreakShow-OBS-Plugin2.0.0 für OBS33.0.3; mehrere Vorschauen teilen Szenenbilder. Die lokale v1-Pipe bleibt als Kompatibilitätsmodus erhalten. Szenenton bleibt in OBS.
- Bildsitzungen sind an Szene, Gerät und Herkunft gebunden und werden nach Abbruch/Neukonfiguration widerrufen. Kein Passwort oder Sitzungstoken in Bildadressen.
- Synthetischer GPU-Test:60,0FPS bei1920×1080; echte Browserprüfung der Alpha-/Farbpixel. Physischer Zweirechnerbetrieb noch nicht gemessen.

## 1.6.3

- Auswahlrahmen und Eckpunkte aus Übersicht und Overlaygruppen bleiben unter dem geöffneten Einstellungsfenster; verdeckte Rahmen fangen dort keine Klicks mehr ab.
- Zoomregler liegen weiterhin über den Editoren und unter Einstellungen. Geometrie, Positionsspeicherung, Auswahl und Zoom bleiben erhalten.

## 1.6.2

- Neue Layouteditoren verwenden die runden Eckpunkte samt Rand und Akzentfarbe des bestehenden Bilder-/Notizeditors. Die sichtbaren Punkte sind17Pixel groß, die unsichtbare Trefferfläche für Maus/Touch bleibt24Pixel.
- Übersicht und Gruppenposition übernehmen die gemeinsamen Monitorradien, Raster und Themefarben. Listen, Fensterrahmen und Überschriften folgen den vorhandenen Komponenten.
- Chat verwendet die vorhandenen FreakShow-Farbvariablen; sein separates Fenster übernimmt das gewählte Farbschema und die Oberflächenschrift auch bei Änderungen während des Betriebs.
- Neue Einstellungen, Video-Importanzeige und OBS-FPS-Badge übernehmen vorhandene Oberflächenfarben und Schrift statt eigener Lila-Vorgaben. Funktionsabläufe bleiben erhalten.

## 1.6.1

- Korrektur: Optionales Chatkommando gehört zu Videos. Videos / Streamer.bot-Import bietet die Einzelauswahl; Einstellungen / Extras speichert die Vorgabe „Chatkommando bei Video-Importen“. Web-Overlays verwenden wieder ihren bisherigen C#-Dialog.
- Eine ausdrücklich gespeicherte bisherige Kommando-Vorgabe bleibt als Übergang erhalten, bis die neue Video-Vorgabe gespeichert wird. Bestehende Bot-Kommandos werden nicht automatisch verändert.
- Gemeinsame Gruppenfläche jetzt auch für Bilder, Videos und äußere Notizflächen: Rechtsklick auf eine benannte Gruppe / Gemeinsame Position. Künftige Mitglieder erben die Fläche, Umbenennen und Aufheben werden mitgeführt.
- Position übernehmen in den vier Inhaltseditoren, in der Übersicht und im Gruppenfenster; optional mit Größe. Übernommen werden nur Geometriewerte, keine Trigger, Inhalte, Lautstärken oder Ausgabeschalter.
- Übersicht enthält Notizen; reine Positionsänderungen erhalten automatische Höhe. Eine ausdrücklich übernommene feste Größe oder Gruppenfläche legt die Höhe fest. Die Vorschau automatischer Höhe ist als Schätzung gekennzeichnet.
- Deutsch, Englisch und Spanisch, Tastatur sowie schmale Ansichten; fehlgeschlagene bestätigte Speichervorgänge lassen den Dialog bzw. Entwurf offen und rollen Geometrie und Gruppenregel zurück.

## 1.6.0

- Overlay-Import wahlweise mit oder ohne Chatkommando; ohne Kommando enthält er nur die Aktion und keine Kommandoverknüpfung.
- Einstellungen / Extras speichert „Chatkommando standardmäßig hinzufügen“ für neue Importdialoge (zunächst aus). Die Einzelauswahl verändert diese Vorgabe nicht; schnelle Auswahlwechsel liefern nur den aktuellen Import.
- Im Reiter Overlays erzeugt „Streamer.bot-Import“ eine Aktion und optional ein verknüpftes Chatkommando mit exakt dem vorhandenen Triggernamen; stabile IDs ermöglichen gezieltes Aktualisieren beim erneuten Import.
- Importcode und identischer manueller C#-Code sind im Dialog verfügbar (DE/EN/ES). Standardquelle Twitch; zusätzliche Quellen, Rechte und Cooldowns können im Bot angepasst werden. Bestehende Custom-Event-Auslösung bleibt erhalten.
- Optionaler Chat-Reiter unter Einstellungen / Extras per gespeichertem Häkchen aktivierbar, standardmäßig aus; kompakter bisheriger Chat bleibt erhalten.
- Gemeinsamer Twitch-/YouTube-/Kick-Verlauf, gelieferte Ereignisse, Emotes, Rollen, optionale Profilbilder, Plattform-/Text-/Befehls-/Nutzerfilter, Scrollpause und Darstellungseinstellungen in Deutsch, Englisch und Spanisch.
- Separates interaktives Chat-Browserfenster teilt Nachrichten, Entwurf, Ziel und bestätigten Sender mit der Hauptseite. Kein zusätzlicher Plattformclient; Wiederanbindung nach Neuladen und Schutz vor veralteten Eingabe-Rückmeldungen.
- Zusätzliche Ereignisse werden anhand der tatsächlichen Streamer.bot-Ereignisliste abonniert. Abschalten erhält die bisherigen Chat-/Overlay-Abonnements; Nachrichten bleiben nur im begrenzten Sitzungsspeicher.
- Roter Teppich startet Profilbild, Farbfilter und Bewegung nach abgeschlossener Bildladung/Decodierung gemeinsam; langsame Bilder verkürzen die Animation nicht mehr.
- Fehlgeschlagene Profilbilder verbrauchen keine Begrüßung; parallele Chat-Ladeversuche und schnelle Wiederholungen nach Fehlern werden kurz gebremst. Vorschau und Ersatzrenderer sind ebenfalls abgesichert.
- Neuer Reiter Übersicht zeigt gespeicherte Overlays, Bilder und Videos gemeinsam auf einer Monitorfläche, mit Ziehen, Eckgriffen, Pixelwerten und Tastatur-Feinjustierung.
- Positionsentwürfe werden erst beim Speichern übernommen. Gruppenbindungen, skalierte Bilder und Video-Prozentwerte bleiben konsistent; Teilerfolge und veraltete Entwürfe werden erkannt.
- Bilder-Speichern bestätigt tatsächliches Schreiben; atomarer Dateiaustausch erhält die vorige Konfiguration bei einem Schreibfehler und bewahrt Windows-PowerShell-kompatibles UTF-8.
- Standardlayout mit Gruppenliste links und Editor rechts; untereinander erst bei schmalen Fenstern bis820Pixeln.
- Overlay-Gruppen erhalten im Rechtsklick-Menü eine gemeinsame freie Position mit Monitor-Vorschau, Ziehen, Eckgriffen und Pixelwerten.
- Alle aktuellen und später hinzugefügten Gruppenmitglieder übernehmen dieselbe Fläche; Positionsänderungen innerhalb einer gebundenen Gruppe wirken gemeinsam.
- Gemeinsame Vorgaben bleiben beim Umbenennen erhalten und können aufgehoben werden. Aktivierung, Trigger, Ton und Zielmonitor bleiben erhalten.
- Gruppenpositionierung unterstützt Deutsch, Englisch und Spanisch, Tastatur und Touch; Abbrechen verwirft den Entwurf und Speicherfehler rollen Änderungen zurück.

## 1.5.10

- Vollständiger Streamer.bot-Import 1.1.0 mit sechs konsistent generierten Aktionen und festen IDs.
- Korrelierte Chat-/Prozessergebnisse statt Erfolg allein durch die Annahme eines Aufrufs; Text bleibt bei Fehlern und Teilerfolgen erhalten.
- Lesende Statusaktion für Bot-/Importversion und aktivierte Module; keine automatisch erneut versendeten Chatnachrichten.
- Hauptseite verbindet sich nach einem Abbruch alle fünf Sekunden erneut; stabile Verbindungen bleiben bestehen.
- Gesamtimport und Anleitung sind Bestandteil der geprüften Windows-Pakete.

## 1.5.8

- Gemessene Übertragungs-FPS direkt an OBS-Szenenvorschauen, mit Deutsch/Englisch/Spanisch.
- Stillstand zeigt0FPS, Wiederaufnahme startet die Messung neu; transparente Spiel-/OBS-Ausgaben bleiben ohne FPS-Einblendung.

## 1.5.7

- Grundeinstellungen: sichere Konfigurationssicherung/-wiederherstellung, Medienpfadanzeige und vorgemerkter Ordnerwechsel ohne Medienverschiebung.
- Overlay-Startmodus und optionale Verzögerung beim Windows-Autostart; bestehende Streamer.bot-Wiederverbindung bleibt erhalten.
- Masterlautstärke und Nur-Ton-stumm für eigene Medien sowie Vorgaben für neue Videos/Bilder; bestehende Inhalte behalten ihre Werte.
- Info/Support mit Version, Pfaden, Verbindungsstatus, Logordner und manueller Updatesuche.
- Separates OBS-Plugin für Windows x64/OBS33.0.3 mit überprüftem Build und neutralem ZIP samt Quellcode/Lizenz.

## 1.5.6

- Einrichtungsassistent mit Administratorrechten und optionalem Autostart bei der Windows-Anmeldung. Persönliche Dateien bleiben erhalten, Kopierfehler werden zurückgerollt.
- Veraltete Autostart-Aufgaben mit fehlender FreakShow.exe werden für denselben Benutzer repariert. Deaktivierte Aufgaben und andere vorhandene Installationen bleiben erhalten.
- Beim Autostart gilt die aktuelle Medienkonfiguration. Ordnerpfade mit abschließendem Backslash werden korrekt an Windows übergeben.
- Update-Abfragen und Downloads erhalten wirksame Zeitgrenzen auch bei hängenden asynchronen Verbindungen.
- Bilder behalten ihre lokalen/OBS-Ausgabe-Einstellungen. Die Schalter speichern wieder ohne JavaScript-Fehler.
- Schneller Video-Wechsel verliert keine noch ausstehenden Änderungen mehr.
- Die Ebenenreihenfolge erfasst jetzt den tatsächlichen Notizen-Container.
- Bildergruppen mit identisch bereinigten Ordnernamen werden beim Umbenennen erhalten. Das Zusammenführen löscht keine unbehandelten Unterordner mehr.
- Das Löschen eines Videos entfernt nur seine benannten Dateien. Ein gemeinsam genutzter Medienordner wird erhalten.
- Fehlgeschlagene Videolöschungen behalten Eintrag und Auswahl. Stapellöschungen entfernen nur bestätigte Erfolge.
- Eine hängende Bridge-Antwort kann den Programmstart nicht mehr unbegrenzt blockieren.
- Eine hängende OBS-Pipe blockiert die HTTP-Steuerung nicht mehr. Die Lesezeit wird wirksam begrenzt.
- Effektdateien werden nur innerhalb von Content synchronisiert. Der Packager übernimmt ausschließlich die beiden neutralen HTML-Hilfsdateien.
- Die bisherigen Audio-, Streamer.bot-Wiederverbindungs- und OBS-Anbindungen sind enthalten.

## 1.5.5

### Hotfix

- Im schmalen, gestapelten Layout läuft der senkrechte Gruppentrenner nicht mehr durch den gesamten Editor. Der passende waagerechte Trenner bleibt erhalten.

## 1.5.4

### Korrigiert

- alle Reiter bleiben jetzt auch bei halber beziehungsweise mittlerer Fensterbreite bedienbar; Gruppenlisten stehen dann platzsparend oberhalb des Editors
- beim Ein- und Ausklappen der linken Gruppenleiste sowie der rechten Chat-/Effektleiste bleiben Vorschau, Monitor und Bedienelemente an ihrer vorgesehenen Position
- unnötige innere Bildlaufleisten in Videos, Notizen, Bildern und Rotem Teppich wurden entfernt, ohne die Erreichbarkeit der Einstellungen zu verlieren
- Abstände und Breiten der Editor-Kopfzeilen wurden vereinheitlicht, besonders im Bilder-Reiter bei eingeklappter Gruppenleiste
- die Monitor-Einstellungen in der oberen Navigation umbrechen bei schmaleren Fenstern vollständig; der Schalter der Overlay-Ausgabe wird nicht mehr abgeschnitten
- die Game-Event-Editoren wechseln bei mittleren Fensterbreiten rechtzeitig in das kompakte Layout

## 1.5.3

### Neu

- die Gruppen- und Listenspalte lässt sich in allen Reitern über einen Knopf am linken Rand ein- und ausklappen; der Editor nutzt dann die volle Breite

### Korrigiert

- Video-Editor: die Monitor-Vorschau ragte bei mittleren Fensterbreiten links und rechts in die Reiterleisten hinein
- Video-Editor: beim Wechsel des Monitor-Formats (z. B. Ultrawide auf Full HD) erschien eine Bildlaufleiste; die Vorschau passt ihre Größe jetzt an den verfügbaren Platz an
- Overlays: beim Einklappen der Gruppenspalte blieb ein senkrechter Trennstrich mitten im Bild stehen

## 1.5.2

### Hotfix

- `Content\html-overlays` wird bei einer Neuinstallation und nach einem Update automatisch beim ersten Start erstellt
- eine deutsch-englische Kurzanleitung und eine neutrale Streamer.bot-Linkvorlage werden direkt aus der EXE bereitgestellt, falls sie im Ordner noch fehlen
- das vollständige Installationspaket enthält den sichtbaren Starter-Ordner bereits; persönliche und fremde Overlay-Unterordner bleiben weiterhin vom öffentlichen Paket ausgeschlossen
- der normale Standardpfad `Content` funktioniert nun auch beim allerersten Start, selbst wenn der Ordner vorher noch nicht existiert
- StreamUP Horizontal Chat wird in Vorschau und Ausgabe automatisch über den lokalen FreakShow-Relay verbunden

## 1.5.1

### Hotfix

- Game Event besitzt jetzt unten links einen zentralen Streamer.bot-Import mit verständlicher Erklärung für automatische Twitch-/YouTube-Kategorien und den manuellen Wechsel zu Just Chatting per Tastenkürzel oder Stream Deck
- der Import richtet die Aktionen **FreakShow - Process Event** und **FreakShow - Just Chatting** gemeinsam ein; einzelne Game Events benötigen keinen eigenen kopierten C#-Code
- ungültige oder versehentlich aus Dateipfaden übernommene Streamer.bot-Hosts werden verworfen, statt die gespeicherte Verbindung zu überschreiben
- Host und Port werden als gemeinsames Verbindungspaar geprüft und nach Navigation beziehungsweise Seitenwiederherstellung zuverlässig neu eingelesen

## 1.5.0

### Neu

- Game Events erkennen jetzt Bildschirmbereiche per Referenzbild mit Live-Vorschau, Trefferquote, Stabilitätszeit und optionalem Ereignis beim Verschwinden
- neue Prozess-Events reagieren auf Start und Ende einer EXE und können Twitch-/YouTube-Kategorien sowie Streamer.bot-Aktionen anstoßen
- ACT-Events unterstützen unter anderem Kampfstart, Kampfende, Kills, Tode, höchsten DPS und frei wählbare DPS-Grenzen; Overwolf-Ereignisse können ebenfalls an Streamer.bot und verknüpfte Videos weitergegeben werden
- Notizen bieten getrennte Text- und Bildpositionen, markierbare Textbereiche mit eigener Formatierung sowie eigene Ein- und Ausblendanimationen
- FreakShow fordert beim Start Administratorrechte an, damit auch Spiele mit erhöhten Rechten zuverlässig gesteuert werden können

### Verbessert und korrigiert

- Spiel beenden schließt jetzt den vollständigen Prozessbaum und erkennt auch Unreal-Shipping-Unterprozesse wie bei Marvel Rivals
- Notizen-Vorschau und echte Ausgabe verwenden dieselben Positionen, Größen, Konturen, Farbverläufe, Skalierungen und Animationszustände
- Notizen-, Video- und Gruppeneditoren sind einheitlicher aufgebaut; Reiter, Kontextmenüs, Schalter und Scrollleisten schneiden Inhalte nicht mehr ab
- Game-Event-Anzeigen verwenden kompakte Zustandsfarben und führen nur aus, wenn die benötigte EXE beziehungsweise Verbindung tatsächlich verfügbar ist
- zahlreiche Layoutfehler bei kleinen Fenstern, Browser-Zoom, freien Positionen und markierten Textbereichen behoben

## 1.4.2

### Korrigiert

- Notizen: die Inhaltsskalierung wirkt jetzt auch im echten Overlay. Der Wert wurde bisher nicht an die Ausgabe übertragen, deshalb skalierte nur die Vorschau
- Notizen: Tabellen aus dem Textfeld und der Textschatten skalieren mit, statt in fester Größe stehen zu bleiben
- Einstellungen gingen verloren, wenn die Steuerungsseite kurz nach einer Änderung neu geladen oder geschlossen wurde. Ausstehende Änderungen werden jetzt vorher abgeschlossen

### Neu

- Notizen und Web-Overlays: die rechte Spalte hat zwei Reiter, "Einstellungen" und "Position". Das schafft Platz und macht die Positionsfelder übersichtlich
- Notizen: Größen und Positionen lassen sich unter einem Namen sichern und auf weitere Notizen übertragen. Mehrere Notizen bekommen so exakt dieselbe Größe oder dieselbe Stelle
- Notizen: Position und Größe in Prozent eingeben, mit neun festen Stellen zur Auswahl

## 1.4.1

### Korrigiert

- verkleinerte Web-Overlays lassen sich wieder vollständig bis an den rechten und unteren Monitorrand verschieben
- Vorschau, Gruppenansicht, Positionsrahmen und echte Overlay-Ausgabe verwenden dieselben skalierten Bewegungsgrenzen

## 1.4.0

### Neu

- Inhalts-Skalierung von 25 bis 200 Prozent für Bilder, Notizen, Web-Overlays und den Roten Teppich; Videos behalten ihre eigene Größen- und Positionssteuerung
- Skalierung wird in Vorschau, Gaming-PC-Ausgabe und OBS/HTML-Ausgabe einheitlich übernommen

### Verbessert und korrigiert

- der Notizen-Editor bleibt bei normalem Browser-Zoom und kleineren Fenstern vollständig sichtbar; Textfeld, Monitor und Einstellungen überdecken sich nicht mehr
- dynamisch erzeugte Overlay-Einstellungen, An/Aus-Werte und Hilfetexte wechseln zuverlässig zwischen Deutsch, Englisch und Spanisch
- die Monitorberechnung berücksichtigt die echte Textspalte und passt sich beim responsiven Stapeln automatisch an

## 1.3.1

### Neu und verbessert

- unterstützte Videos, Bilder, Notizen und Web-Overlays können gezielter auf dem Gaming-PC, in der OBS/HTML-Ausgabe und auf einem ausgewählten physischen Monitor erscheinen
- Schalter und Einstellungszeilen sind in allen Tabs einheitlicher, kompakter und sauber ausgerichtet
- Monitor-Auswahlfelder, Video-Zeitsteuerung und Chroma-Key-Einstellungen nutzen die verfügbare Breite ohne überlange Schalterflächen

### Korrigiert

- doppelte und uneinheitlich helle Rahmen in mehreren Einstellungsboxen entfernt
- Pfadfelder und deaktivierte Optionen passen wieder zum gewählten Farbschema
- ein fest eingetragener lokaler Entwicklungspfad wurde durch einen portablen Fallback ersetzt
- der Versionstest prüft jetzt tatsächlich die veröffentlichte Version

## 1.3.0

### Neu

- **Gaming-PC / OBS:** Tabelle in den Einstellungen mit zwei Schaltern je Bereich (Videos, Bilder, Notizen, Web-Overlays, Roter Teppich) – jeder Bereich erscheint wahlweise nur auf dem eigenen Bildschirm, nur im Stream oder in beidem
- **Ton aus** je Web-Overlay: schaltet alle Töne stumm, auch später nachgeladene, und entzieht der Seite zusätzlich die Erlaubnis zum selbstständigen Abspielen
- die getrennten Ausgabe-Adressen aus 1.2.9 haben Vorrang vor der Tabelle; Kombinieren bleibt möglich (`?only=videos,images`)

### Technisch

- der lokale Bereichsfilter wird beim Ausliefern von `index.html` eingesetzt (wie der Control-Token), der OBS-Filter beim Ausliefern von `overlay-output.html`; für die Ausgabe gilt der lokale Filter bewusst nicht
- neue Bridge-Route `/output-areas` samt Speicher in `data/config/output-areas.json`; fehlt die Datei, ist alles an

## 1.2.9

### Neu

- **Getrennte Ausgaben für mehrere Bildschirme:** je Bereich (Videos, Bilder, Notizen, Roter Teppich) eine eigene Adresse mit Kopieren-Knopf in den Einstellungen unter „FreakShow". In OBS als getrennte Browserquellen eintragen – so bleibt z. B. der Chat auf dem zweiten Monitor, während Alerts im Stream laufen
- mehrere Bereiche lassen sich verbinden (`?only=videos,images`); ohne Zusatz bleibt alles wie bisher, bestehende OBS-Quellen sind unberührt

### Korrigiert

- **Overlay-Schalter zeigten „Aus", obwohl die Overlays liefen, und sprangen nach einem Klick zurück.** Die FreakShow-Ausgabe meldete ihren Zustand an dieselbe Stelle wie das echte Overlay-Fenster; da sie Web-Overlays bewusst nicht anzeigt, überschrieb sie die richtige Meldung mit „nicht sichtbar". Jetzt meldet nur noch das Overlay-Fenster.

## 1.2.8

### Korrigiert – die gemeldeten Overlay-Fehler sind damit behoben

- **Overlays blitzten beim Umschalten auf.** Beim Aus- oder Einschalten eines Overlays wurde die komplette Anzeigefläche geleert und alles neu aufgebaut – alle übrigen luden ihre Seite erneut. Jetzt wird nur noch geändert, was sich wirklich geändert hat; unveränderte Overlays bleiben unangetastet stehen.
- Die Stapelreihenfolge läuft dafür über die Ebenen-Nummer statt über die Reihenfolge im Seitenbaum (ein verschobenes Fenster hätte sonst trotzdem neu geladen)
- **Der Schalter sprang hin und her.** Er zeigt den tatsächlichen Zustand aus dem Overlay, das seine Einstellungen aber nur einmal pro Sekunde holt – nach einem Klick meldete es kurz noch den alten Stand. Jetzt hat der Klick Vorrang, bis das Overlay ihn bestätigt hat.

## 1.2.7

### Korrigiert

- **Overlays schalteten sich von selbst an und aus.** Ursache: Die Streamer.bot-Verbindung konnte doppelt aufgebaut werden – der zuvor erzeugte Client lief weiter, jedes Ereignis kam dadurch zweimal an. Da ein Trigger *umschaltet*, hob die zweite Meldung die erste sofort wieder auf und das Overlay blitzte nur auf.
- Die Zuhörer-Warteschlange wird nach dem Verbinden geleert; vorher wurden bei einem zweiten Verbindungsaufbau alle Zuhörer erneut angehängt (Ereignisse doppelt, auch bei nur einer Verbindung)
- Trigger sind zusätzlich gegen doppelte Ereignisse abgesichert: dasselbe Ereignis wirkt innerhalb von 400 ms nur einmal und wird sonst protokolliert
- die Eckpunkte der Bubble-Rahmen sitzen beim Reinzoomen wieder auf der Kante – Rundung und Rahmenstärke werden jetzt wie beim Monitorrahmen mitgerechnet

## 1.2.6

### Korrigiert

- Text mit Farbverlauf zeigte dunkle Flecken: Der Schatten lag hinter den durchsichtigen Buchstaben und schien hindurch – er sitzt jetzt außen am Schriftbild (gilt auch für den Leucht-Stil)
- die Punkte von Bubble-Position und Bubble-Textbereich werden beim Reinzoomen kleiner und sitzen sauber in der Ecke, genau wie die Punkte in allen anderen Tabs
- diese Punkte folgen jetzt dem Farbschema statt fester Farben
- das Einstellungsfenster schließt nur noch durch Klick daneben, Escape oder über das Symbol – es verschwand vorher schon, sobald die Maus es verließ

## 1.2.5

### Neu

- Roter Teppich: **Standard-User** ★ – ein Eintrag, der für alle Zuschauer ohne eigenen Eintrag gilt; es regnet automatisch deren eigenes Profilbild (Knopf im Hinzufügen-Fenster, dreisprachig)
- **zentrale Anbieter-Tabelle** (`app/overlay-providers.json`): alle Anbieter-Sonderbehandlungen an einer Stelle – ein neuer Software-Hersteller ist nur noch ein Tabelleneintrag
- **Vorschau-Proxy**: Anbieter mit Einbettungssperre (z. B. Voicemod) erscheinen jetzt auch in der Vorschau der Steuerseite, nicht nur im Overlay
- Overlay-Gruppen wie bei den Notizen: Klick auf die Gruppe zeigt alle Mitglieder, rechts wählt man das Element, das man bewegen will; Klick auf ein einzelnes Overlay öffnet es direkt
- **Alt + Ecke = Zuschneiden** bei Web-Overlays (wie in OBS); Ecken skalieren gleichmäßig ohne Verzerrung
- Größe und Position als **zwei getrennte Felder**; neun Positionen (Ecken, Kanten, Mitte), die nur verschieben und nie die Form ändern

### Korrigiert

- Schalter „Hintergrund entfernen" wirkt jetzt auch bei Seiten im Dunkelmodus (z. B. chat.streamer.bot) – die dunkle Fläche kam vom Farbschema, nicht vom Seiteninhalt
- kein dunkles Aufblitzen mehr beim Laden und bei Oberflächen-Umbauten des Overlays
- chat.streamer.bot verbindet jetzt auch aus der Software heraus (der base64-Config-Block wird auf den Relay umgeschrieben)
- Voicemod-Overlay im Overlay-Fenster einbettbar; keine sinnlosen Verbindungs-Parameter mehr an Cloud-Links
- Vorschau spiegelt den Hintergrund-Schalter (an = durchsichtig, aus = wie der Anbieter liefert) und färbt das Feld nicht mehr ein
- Aktionsleiste im Overlays-Tab wie bei den anderen Tabs (kein durchgehender Balken mehr)
- Gruppen-Monitor hatte falsche Größe und Lage

## 1.2.4

### Neu

- Schalter „Hintergrund entfernen“ je Web-Overlay: nimmt die eingefärbten Flächen hinter dem Inhalt weg, zum Beispiel die Kacheln hinter Chat-Nachrichten
- wirkt bei jedem Web-Overlay, ohne eigenen Code je Anbieter; Text, Symbole und Emotes bleiben sichtbar
- das Overlay meldet zurück, ob der Schalter dort angekommen ist

## 1.2.3

### Neu und korrigiert

- Ausgabe für OBS (`/freakshow`) lädt sich nach einem Neustart selbst neu, kein Aktualisieren der Browserquelle mehr nötig
- Ausgabe rendert in der eingestellten Monitorauflösung und passt sich proportional in die Quellgröße ein; Videos, Bilder und Notizen sitzen wie im Editor
- Web-Overlays sind bewusst nicht in der Ausgabe enthalten, mit Hinweis beim Kopieren des Links
- bekannte HTTPS-Overlays laufen über die Bridge, wenn die Anzeige nicht auf dem FreakShow-PC läuft
- WebSocket-Relay im Netzwerk erreichbar, jede Verbindung gegen die IP-Freigabeliste geprüft
- Twitch-Alertbox lässt sich im Overlay-Fenster einbetten
- Video-Bubbles: eigener Textbereich mit automatischer Schriftverkleinerung, „Nur Text anzeigen“, Ausblendanimation vor dem Videoende, Rechtsklick-Menü mit Variablen und Emoji
- Ereignis-Variablen wie `%user%` funktionieren auch in Notizen
- alle Positionsrahmen mit acht Griffen; Video-Ecken skalieren proportional, mit Alt wird zugeschnitten
- Chat meldet einen fehlenden Streamer.bot-Import

## 1.2.2

### Neu und korrigiert

- ein gemeinsamer Streamer.bot-Importcode richtet Output Receiver, Resolver und Chat-Sender zusammen ein
- der Importknopf im leeren Chat ist vollständig anklickbar, mittig ausgerichtet und thematisch umrahmt
- Plus, Beschriftung und Hilfetext bleiben in allen Sprachen innerhalb des Importknopfs
- ein vollständig leerer Video-Katalog zeigt erst nach dem Hinzufügen eines Videos den Editor
- Lautstärke und weitere Videoeinstellungen bleiben bei einem neuen Video am unteren Rand

## 1.2.1

### Neu und korrigiert

- Chat-Importcode dauerhaft unter „Verbindungen“ verfügbar
- mittiger Import-Knopf im leeren Chat, solange Twitch und Streamer.bot getrennt sind
- Importcode direkt in der EXE eingebettet und ohne bestehende Verbindung kopierbar
- Chat-Import-Knopf erscheint nach einer Streamer.bot-Trennung sofort ohne Neuladen
- neuer Video-Katalog startet ohne voreiligen Datei-Importhinweis

## 1.2.0

Diese Version ist ein größerer Funktionssprung. Sie bündelt die neuen Video-, Bild-,
Notiz-, Overlay-, Chat- und Game-Steuerungsfunktionen.

### Neu und erweitert

- frei positionierbare Videos, Bilder, Notizen, Web-Overlays und Text-Bubbles
- Streamer.bot-Trigger und Variablen in Video-Bubbles
- Twitch-, YouTube- und Kick-Auswahl für den Chat-Versand
- Game-Steuerungen, Gruppen, Zufallsskills und verknüpfte Statusbilder
- Zoom- und Positionierungswerkzeuge für die Monitorflächen
- Bild-, Video-, Notiz- und Overlay-Rahmen mit nur vier Eckpunkten sowie direkt ziehbaren Seitenkanten
- mehrsprachige Oberfläche und vereinheitlichte Bedienelemente
- integrierter Updater und eingebettete App-Ressourcen

### Korrigiert

- fehlende Link-Erkennung durch einen falschen Skriptpfad
- widersprüchliche Versionsangaben zwischen EXE, Updater und Textdateien
- hohe CPU- und Verbindungsbelastung durch zu schnelle Statusabfragen
- ungeschützte schreibende Bridge-Endpunkte
- zu offene Standardfreigabe im lokalen Netzwerk
- Klartextspeicherung von Twitch- und Streamer.bot-Zugangsdaten
- veralteter, formatabhängiger Chat-Test

Zugangsdaten werden ab 1.2.0 mit Windows-DPAPI an das aktuelle Windows-Benutzerkonto
gebunden gespeichert. Normale Oberflächeneinstellungen bleiben geräteübergreifend
synchronisierbar.
