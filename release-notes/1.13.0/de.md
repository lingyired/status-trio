# Version %VERSION% (Build %BUILD%)

## Neue Funktionen und Verbesserungen

### Mehrere Icon-Instanzen

- Erlaubt mehrere Icon-Instanzen. Jedes Icon kann Ringe, mittleres Symbol, untere Anzeige und Klick-Interaktion selbst definieren.
- Neue Ringformen „Rechteckiges Quadrat“ und „Abgerundetes Quadrat“.

### Menüleiste und Symbolsdarstellung

- Die CPU-Frequenz steht jetzt als Anzeige im mittleren Symbol zur Verfügung: Sie zeigt die Taktfrequenz des gesamten Chips, gewichtet nach der Anzahl der P/E/S-Kerne; wenn ein Wert fehlt oder veraltet ist, bleibt die letzte Schätzung stehen, statt `--` aufzublitzen.
- Das Eingabequellen-Symbol in der Mitte kann die Groß-/Kleinschreibung englischer Buchstaben anzeigen: Caps Lock / Shift folgen, immer A oder immer a; pro Symbol einstellbar, alte Instanzen erben die Wahl des Hauptsymbols.
- Wahl der Farbe „Datenquelle folgen“ für das Element „Batterie“ in der Menüleiste nutzt jetzt die Statusfarbe des Batterierings.
- Bei der Erstinstallation und beim ersten Start erscheint das Hauptsymbol standardmäßig rechts in der Menüleiste (etwa 200 pt vom rechten Rand).

### Menüleisten-Instanzen

- Schriftgröße, Fett und nicht proportionale Ziffern lassen sich pro Menüleistenelement überschreiben; ohne Einstellung gilt der aktuelle Zeilenstil.
- Detailaktionen können „Nur Details“ oder „Übersicht + Details“ nebeneinander öffnen; die Wahl wird pro Instanz gespeichert.

### Schnellaktionen

- Neu: „Tastatur reinigen“ blockiert die normale Tastatureingabe, während Maus und Trackpad weiter funktionieren; mit ⌃⌥⇧⌘+Return beenden. Erfordert die Bedienungshilfen-Berechtigung.

### Einstellungen und Suche

- Neue Seite „Farben“, um alle Farben von Symbolen und Panel an einem Ort zu verwalten; „Primär“ folgt dem System-Erscheinungsbild, feste Farben behalten ihre Transparenz.
- Suche in der Einstellungs-Seitenleiste: Schlüsselwort eingeben, Ergebnisse anklicken und zum passenden Eintrag springen; auch mehrere Wörter und Metriknamen werden gefunden.
- Das Einstellungsfenster hat jetzt eine Mindestbreite von 1000 pt und lässt sich bis 900 pt verkleinern.
- „App-Einstellungen → Fenster → Fenstergröße der Einstellungen wiederherstellen“ ist in Release-Builds sichtbar und über die Suche auffindbar.
- Verbesserte Übersetzungen ins traditionelle Chinesisch.

### Panel

- Klickbare Bereiche haben jetzt eine gemeinsame Hover-Hervorhebung; Glaspanels verwenden natives Liquid Glass.
- AirPods-Zeilenhöhe sowie Platzhalter und Erkennung des Bluetooth-Hörmodus korrigiert.
- Bei „Automatisch“ schaltet der Dunkelmodus die automatische Systemplanung nicht mehr ab; „Automatisch beibehalten“ ist standardmäßig aus und folgt externen Designänderungen.

### Hardware und Speicher

- „Belegter Speicher“ entspricht jetzt der Aktivitätsanzeige; neue Option „Bereinigbaren Speicher zum belegten Speicher hinzufügen“ (standardmäßig aus).
- Der Speicherdruck wird jetzt auch für RAM-Ring und Speicherseite erfasst; bei langsamen Abfragen bleibt der letzte Wert erhalten.
- Die Standardwerte für CPU-Temperatur sind jetzt: Warnung 75 °C, kritisch 90 °C.
- Hardware-Ringkarten folgen der gewählten Anzeigeeinheit; nicht verfügbare externe DDC-Displays werden nicht mehr wiederholt geprüft, und jeder Bildschirm kann die Helligkeit separat erneut versuchen.

### Schlaf und Aufwachen

- Der Schutz vor Ruhezustand bei geschlossenem Deckel liest sich nach einem externen Zurücksetzen selbst zurück und stellt ihn wieder her; Zustandsschreibvorgänge werden durch unabhängiges Zurücklesen bestätigt.
- Behoben: Akku oder Menüleiste aktualisierten sich nach einer Nacht mit geschlossenem Deckel nicht.

### Leistung

- Geringerer Aufwand für Datenträger-Abfragen, Menüleisten-Neuaufbau und Schreiben von Einstellungen; die Hardware-Erfassung wird nach dem Aufwachen des Displays fortgesetzt.
- Die Parallelität von Batterie-Lesevorgängen nach Zeitüberschreitungen ist begrenzt, damit veraltete Werte den aktuellen Wert nicht überschreiben.
