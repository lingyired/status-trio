🎄 Frohe Weihnachten euch allen!

# Version %VERSION% (Build %BUILD%)

## Neue Funktionen und Verbesserungen

### Menüleisten-Gruppen

- Neue Menüleisten-Gruppen: Symbole und Text lassen sich in einer Gruppe zusammenfassen, deren Abstand du frei einstellen kannst – ideal für eine kompaktere Menüleiste.
- Mehrere Gruppen werden unterstützt, und beliebige Symbole und Texte lassen sich frei kombinieren.

### Anzeigeposition

- Die bisherige vierteilige Anzeigeposition ist jetzt in drei unabhängige Schalter aufgeteilt: „Symbol im Dock anzeigen“, „Symbole in der Menüleiste anzeigen“ (einschließlich Hauptsymbol und Symbol-Instanzen) und „Textinstanzen in der Menüleiste anzeigen“. Der Einstellungseintrag heißt jetzt „Anzeigeposition & Dock“.

### Menüleistentext und Symbole

- Die Seite „Menüleisten-Layout“ heißt jetzt „Menüleisten-Textlayout“. Textinstanzen werden direkt in einer Ansicht gezeichnet: Der Text liegt pixelgenau auf dem Gerät, wirkt schärfer und folgt hellem wie dunklem Erscheinungsbild sofort.
- Textinstanzen haben jetzt einen „Zeilenabstand“ (0–8 pt), der pro Instanz gespeichert wird.
- Der geteilte äußere AirPods-Ring ist jetzt am geschlossenen Akkuring ausgerichtet: Breite der oberen Lücke und vertikale Position quadratischer Ringe wurden korrigiert (#457).

### Schnellaktionen

- „Tastatur reinigen“ blockiert jetzt auch die Funktionstasten F1–F12; Energie, Ruhezustand, Neustart und Ausschalten bleiben verfügbar.
- Neue Option „Trackpad und Maus ebenfalls blockieren“ (standardmäßig aus): Klicks, Ziehen und Scrollen werden beim Reinigen ignoriert, um versehentliche Eingaben zu vermeiden.
- Beenden geht jetzt durch 3 Sekunden Esc gedrückt halten (Loslassen oder eine andere Taste bricht ab) statt ⌃⌥⇧⌘+Return; der Beenden-Hinweis bleibt während der Reinigung sichtbar.

### Einstellungen

- „Beim Anmelden starten“ ist jetzt mit dem System synchron: Bereits registrierte oder entfernte Einträge gelten als abgeschlossen, beim Aktivieren der App wird der Status neu gelesen, und nach einem kurzen Delay folgt nach dem Umschalten eine automatische Nachprüfung (#450).

## Fehlerbehebungen

### Panel und Menüleiste

- Beim ersten Öffnen des Panels klebt die Übersicht nicht mehr oben mit großer leerer Fläche darunter; nach dem Aufwecken des Systems oder einem verzögert aufwachenden externen Display führen Menüleiste und Panel die Nach-Aufwachen-Aktualisierung erneut aus (#459).
- Die CPU-/GPU-/Arbeitsspeicher-/SSD-Ringe im Panel zeigen bis zur ersten Messung `--` statt fälschlich 0 %; fehlende Messwerte erhalten 0,4 s später eine Nachmessung, sodass das Öffnen des Panels nicht mehr auf den nächsten Zyklus wartet.
- Das Aufklapp-Pfeilchen für WLAN ließ sich nicht anklicken – behoben.
- Die Auswahlmarkierung in den WLAN-Details aktualisiert sich nach einem Netzwerkwechsel sofort (#460).
- Die Versionszeile im Rechtsklickmenü konnte unter macOS 26 und neuer zusammengeklappt werden – behoben.
- Die Position der oberen Markierungen bei Menüleisten-Symbolen unter 26 pt wurde verbessert.

### Überwachung

- Die Erfassung der GPU-Top-Apps ist wiederhergestellt: keine Beschränkung mehr nach CPU-Architektur, Unterstützung für macOS-Versionen, die die kumulierte GPU-Zeit direkt am Client-Knoten angeben, und die Obergrenze des Messintervalls wurde auf 60 Sekunden erhöht.
