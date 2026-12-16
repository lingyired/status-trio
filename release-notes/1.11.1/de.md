Diese Version ist meiner klugen Frau gewidmet. Wir heiraten bald – danke für deine Geduld und Begleitung. Jede weitere Version möchte ich mit dir zusammen aktualisieren.

# Version %VERSION% (Build %BUILD%)

## Neue Funktionen und Verbesserungen

### Menüleisten-Layout

- Die Menüleiste kann jetzt mehrere unabhängige Instanzen aufnehmen, jede mit eigenem Statusobjekt; integrierte Vorlagen für Netzwerk, CPU, GPU, Arbeitsspeicher, Festplatte, Leistung und Lüfter bleiben nach dem Hinzufügen bearbeitbar.
- Eine Instanz unterstützt zwei Zeilen mit gemischten Datenquellen, Text und Inline-Symbolen; Schrift, Größe, Farbe und Ausrichtung lassen sich pro Zeile festlegen, Werte springen nicht.
- Alle Instanzen exportieren oder gesammelt importieren; jede Instanz kann Klick- und Hover-Aktion getrennt festlegen und über das Kontextmenü einzeln deaktiviert werden.

### Erfassungsrate

- Eine neue Seite „Erfassungsrate“ verwaltet die Aktualisierungsrate von Panel, Menüleiste, Dock und Hintergrundverlauf zentral, mit einem Regler pro Erfasser.
- Drei Voreinstellungen – Stromsparen, Ausgewogen, Reaktionsschnell – setzen alles auf einmal; die Oberflächenaktualisierung lässt sich separat drosseln, und Erfasser ohne Nutzer pausieren automatisch.

### Schnellaktionen

- Die Daueraktiv-Kapseln sind jetzt ein sortierbares Schnellaktionen-Raster mit System wach halten, Dunkelmodus, Night Shift, Sperrbildschirm und Bildschirmschoner.
- Das Raster zeigt wahlweise 4 oder 5 pro Zeile; bei „Deckel schließen verhindert Schlaf“ und nur internem Display schaltet das Schließen den Bildschirm aus – abschaltbar in den Einstellungen.

### Erscheinungsbild

- Neu: Einstellungen › Statusbereich › Erscheinungsbild: Systemeinstellung folgen, Hell oder Dunkel. Es betrifft nur die Fenster von Status Trio und wirkt sofort.

### Einrichtung und Einstellungen

- Die Erstkonfiguration erhält eine Seite zum Anhaken von Statuspanel-Bereichen und Menüleisten-Vorlagen.
- Die Einstellungen-Seitenleiste besteht jetzt aus drei einklappbaren Gruppen mit neu sortierten Seiten, während Statusbereich und App-Einstellungen unten angeheftet bleiben; neue Geschwindigkeitseinheiten (Standard/Kompakt/Minimal) gelten für Panel und Menüleiste.

### CPU-Frequenz

- Die geschätzte Frequenz deckt jetzt M1–M6 ab, behebt `0.00 GHz` bei M4/M5 und ergänzt Mehrcluster-Erkennung sowie Super-Core-Anzeige für M5 Pro/Max und M6.

## Fehlerbehebungen

- Bluetooth-Akkustände erscheinen beim Öffnen des Panels sofort aus dem Cache, flackern beim erneuten Öffnen nicht mehr und behalten ihre Reihenfolge bei erneutem Auslesen und Funk-Umschalten.
- Behoben: Spatial-Audio-Schreibvorgänge für AirPods wurden ignoriert.
- Eine eingeklappte Hörzeile belegt höchstens eine Zeile, die Panel-Höhe springt nicht mehr.
- Die Liste der ressourcenintensivsten Apps auf der Netzwerkkarte folgt der eingestellten Aktualisierungsrate statt festen 5 Sekunden.
- Spaltenbreite der Auswahlkarten bei 940 pt, fester Fußbereich auf Panel- und App-Seiten sowie farbige Kacheln behoben.
- Ausgeblendete Panels geben Inhalte frei, Leerlauf-CPU der Menüleisten-Instanzen sinkt, Neuzeichnen nur bei geänderten Werten, Lautstärke-Listener ereignisgesteuert.
