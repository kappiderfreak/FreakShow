FreakShow OBS Scene Bridge 2.1.0
================================

OBS Studio33.0.3 Windows x64, FreakShow1.6.5 oder neuer.

Installation / Aktualisierung
1. OBS schließen. Eine laufende Aufnahme oder Sendung vorher selbst beenden.
2. Die Ordner obs-plugins UND bin aus dem ZIP in den OBS-Programmordner kopieren.
   obs-plugins/64bit/freakshow-obs.dll ist das Plugin;
   bin/64bit/libturbojpeg.dll ist die mitgelieferte Bildbibliothek.
3. FreakShow über das passende Setup-/Updatepaket aktualisieren, OBS starten.
4. FreakShow ab1.6.8: Einstellungen → OBS; bei älteren Versionen unter Verbindungen.
   In OBS: Werkzeuge → WebSocket-Servereinstellungen aktivieren und absichern.
5. In OBS unter Werkzeuge → FreakShow-Verbindung einen eindeutigen OBS-Namen,
   lokale IPv4-Adresse/Netzwerkschnittstelle und Bild-Port wählen. Das Fenster
   bearbeitet ausschließlich diese Verbindung; keine Szene, Aufnahme oder Sendung.
   Für LAN die entsprechende eigene IP oder alle IPv4-Schnittstellen wählen.
   Änderungen gelten ab der nächsten FreakShow-Verbindung.
6. In FreakShow OBS-Rechner, WebSocket-Port und Passwort eintragen. Bei zwei Rechnern
   die LAN-Adresse des OBS-Rechners verwenden. Der Bind-Modus wird jetzt direkt in OBS festgelegt.
   Der separate Bildport (Standard18084) muss zwischen beiden Rechnern erreichbar
   sein. Es werden keine Firewallregeln automatisch verändert.
7. Speichern & verbinden. Danach Overlays → + → OBS-Szene hinzufügen.
   Vorhandene gespeicherte OBS-Szenenlinks bleiben nutzbar.

Bildübertragung
Dauerhafter HTTP-Binärstrom statt einzelner Screenshots. JPEG in RGB4:4:4,
Qualität90–100, mit separater verlustfreier Alphaebene. Originalgröße bis
3840×2160 oder begrenzt auf1080p/720p, Ziel30/60/90/120/144FPS. Die tatsächliche Rate
hängt von OBS-Bildrate, Szene, CPU/GPU, LAN und Empfänger ab und wird an der
Vorschau gemessen. Keine FPS-Zusage für einen ungemessenen Zweirechnerbetrieb.
Szenenton bleibt in OBS. Das Plugin schaltet keine Szene, Aufnahme oder Sendung.

Authentifizierung und Betrieb
OBS-WebSocket5 liest Szenen/Status und richtet über FreakShow.ConfigureTransport
jeweils eine widerrufbare Bildsitzung ein. Das Plugin öffnet beim OBS-Start
keinen Netzwerklistener. LAN ist eine ausdrückliche Einstellung. Bildstrom und
Steuerung benötigen getrennte kurzlebige Tokens, die nicht in URLs stehen.
FreakShow speichert das OBS-Passwort mit Windows-DPAPI für den aktuellen Benutzer.
Standard-ws/http ist für das eigene vertrauenswürdige LAN vorgesehen. Die Option
wss schützt die OBS-Steuerverbindung bei einem entsprechend eingerichteten Server;
der separate Bildtransport bleibt HTTP. Keine Router-/Internetfreigaben nötig.
Nach Verbindungsabbruch versucht FreakShow alle5Sekunden erneut zu verbinden.
Eine intakte Verbindung bleibt bestehen. Manuelles Deaktivieren stoppt Versuche.

Mehrere Vorschauen teilen pro Szene einen Upstream. Bis zu4aktive Szenen und
8Betrachter. Begrenzte Puffer behalten neue Bilder; langsame Betrachter erhalten
keinen wachsenden Rückstau. Inaktive Vorschauen beenden ihre Bildverbindung.
Ohne eingerichtete WebSocket-Verbindung bleibt die alte lokale v1-Pipe als
Kompatibilitätsmodus verfügbar (gleicher PC/Benutzer,960×540, PNG-Polling).
Eine eingerichtete, ausgefallene oder deaktivierte Netzwerkverbindung fällt
nicht heimlich auf ein anderes lokales OBS zurück.

Prüfstand02.12.2026
Separater libobs-/D3D11-Test mit synthetischen Szenen:1920×1080, RGB4:4:4 und
verlustfreie Alpha,60,0FPS am Socket. Farbwechsel, Größenwechsel, falscher Token,
langsamer Client und geordnetes Beenden geprüft. Echte Browserdekodierung in
WebGL und2D gegen Alpha-/Farbpixel geprüft. OBS5-Authentifizierung und5s-
Wiederverbindung an synthetischen Endpunkten geprüft. Keine physische LAN-
Messung oder Prüfung einer persönlichen OBS-Szenensammlung daraus ableiten.

Entfernen: OBS schließen, freakshow-obs.dll entfernen. libturbojpeg.dll nur
entfernen, wenn kein anderes Plugin dieselbe Bibliothek verwendet.

Quellen / Lizenzen
Plugin und Quellcode: GPL-2.0-or-later, siehe COPYING und source.
Technische Referenz: OBS Teleport0.8.0 (kein übernommener Teleport-Code),
https://github.com/fzwoch/obs-teleport/tree/0.8.0
OBS-WebSocket-APIheader5.6.3 mit Originalhinweisen unter source/vendor.
libjpeg-turbo3.2.0: https://github.com/libjpeg-turbo/libjpeg-turbo/releases/tag/3.2.0
Lizenzen unter licenses/libjpeg-turbo, Header unter source/vendor/libjpeg-turbo.
Build: source/Build.ps1 mit Zig0.15.2, OBS-SDK33.0.3 und -TurboJpegRoot für
das entpackte offizielle3.2.0-gcc-x64-Paket. Download-SHA256:
5a71ea596c573ea3b44c8e7b5e78613d3a28dc9490dc714e7222c9f63f55e454

Eindeutige Auswahl im Haushalt (2.1)
Der Name stammt aus genau dem OBS, dessen IP/WebSocket-Port in FreakShow gewählt
wurde. FreakShow zeigt diesen Namen, die Zieladresse und den tatsächlichen Bild-
Port gemeinsam an. Der Bild-Port wird am gewählten OBS abgefragt, kein anderes
OBS automatisch gesucht. Unterschiedliche Rechner dürfen denselben Port nutzen;
maßgeblich ist die Kombination aus IP und Port. Für mehrere OBS-Instanzen auf
bem selben Rechner müssen belegte Ports auseinandergehalten werden.

Die Auswahl steuert ausschließlich die Verbindung. Szenen werden nicht umgeschaltet,
Streaming und Aufnahme werden nicht gestartet. Der WebSocket-Steuerport bleibt in
Werkzeuge → WebSocket-Servereinstellungen separat wählbar. Plugin2.0 ohne Namens-
Abfrage bleibt für bisherige30/60FPS manuell verwendbar; eine unbekannte Identität
wird ausdrücklich als nicht gemeldet angezeigt.

FPS-Teststand2.1: OBS-Quelle mit144FPS in einer isolierten synthetischen Testinstanz,
1920×1080 etwa115Bilder/s;3440×1440 etwa50Bilder/s statt zuvor34. RGB4:4:4 und
verlustfreie Alpha bleiben erhalten. Keine Aussage über jede Szene oder einen
144FPS-Livebetrieb. Ein echtes OBS mit60FPS bleibt auf höchstens60echte Bilder
begrenzt; das Plugin stellt die globale OBS-Bildrate nicht ungefragt um.
