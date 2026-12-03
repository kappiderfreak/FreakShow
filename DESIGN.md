# FreakShow – bestehende Designsprache

Stand: 02.12.2026. Betriebsoberfläche (Operate), dokumentiert aus dem vorhandenen Video-, Bilder-, Notizen- und Overlayeditor. Nutzerentscheidung: Ergänzungen folgen diesem Bestand. Diese Datei beschreibt das vorhandene System und ersetzt keine Gestaltung durch eine neue.

- Visuelle Referenz ist `app/websocket-diagnose.html`. Vor einer Änderung einen bestehenden Bereich mit derselben Aufgabe im Browser vergleichen.
- Die gewählte Palette kommt aus `--t-*`, Akzentfarben aus `--kappi-accent-border` und `--kappi-accent-bg`. Alle elf vorhandenen Farbschemen einschließlich Dunkel bleiben nutzbar. Neue Komponenten erhalten keine eigene feste Lila-, Blau- oder Hellpalette.
- Die Oberflächenschrift folgt `--ui-font` und der Nutzerauswahl. Standard ist Consolas/Cascadia Mono/monospace. Codefelder behalten ihre eigene Codeschrift. Separate Bedienfenster übernehmen die Palette und Schrift der Hauptseite.
- Monitorflächen verwenden die vorhandenen gemeinsamen Monitorselektoren: `--ed-monitor-radius` (6px), Akzentrahmen und das vorhandene 32px-Raster. Neue Ansichten pflegen dafür keine parallele Raster- oder Radiusdefinition.
- Eckgriffe sind Kreise. Referenz für neue Flächen ist `.image-rect-handle`: sichtbarer 17px-Kreis, 2px-Rand in `#f7fbff`, vorhandener Ring/Schatten und aktuelle Akzentfarbe. Eine größere unsichtbare Trefferfläche ist erlaubt; sie darf keinen ausgefüllten quadratischen Griff erzeugen. `.fs-editor-handle` stellt diese Kombination für neue Layouteditoren bereit.
- Neue Inhaltslisten verwenden die vorhandenen Listenklassen und Auswahlzustände (`video-list-item`, `active`) statt normaler Aktionsbutton-Farben. Aktivierung und geometrische Auswahl bleiben unterscheidbar.
- Editorinterne Auswahl-/Griffebenen bleiben in einem lokalen Stapelkontext unter dem Einstellungsmenü. Die Einstellungen selbst werden davon ausgenommen; an den Dokumentkörper angehängte Zoomregler bleiben ebenfalls unter Einstellungen. Dialoge und Kontextmenüs behalten ihre übergeordnete Ebene.
- Dialograhmen und Titel folgen dem vorhandenen Streamer.bot-Codefenster: 12px-Radius, Panel-/Randfarben, 15px-Titel und dessen Schatten. Normale Felder und Buttons folgen den bestehenden 6px-Rundungen und Themevariablen.
- Bestehende semantische Farben, Plattformmarkierungen und ausdrücklich gewählte Nutzernamenfarben bleiben ihrer Bedeutung zugeordnet.
- Das Desktop-Grundkonzept bleibt Liste links und Bearbeitung rechts. Die bestehenden Editor-Slots, `--ed-*`-Maße und Breakpoints werden wiederverwendet; schmale Ansichten dürfen stapeln.

Bei sichtbaren Änderungen: neutrale Vorher-/Nachherbilder, Desktop/Tablet/Mobil, Vergrößerung sowie relevante Maus-, Tastatur- und Touchabläufe prüfen. Neue Chat-/Popupansichten zusätzlich bei Theme- und Schriftwechsel prüfen. Die bestehende Referenz ist maßgeblich; automatische Stilprüfungen ersetzen den Bildvergleich nicht.
