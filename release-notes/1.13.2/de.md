# Version %VERSION% (Build %BUILD%)

## Optimierungen

### Menüleiste

- Die Darstellung von Menüleisten-Gruppen wurde optimiert: Unveränderte Symbole, Textbitmaps und Frames der Ladeanimation werden zwischengespeichert, um wiederholtes Neuzeichnen zu vermeiden. Das senkt die CPU-Auslastung und den Energieverbrauch im Leerlauf; beim Laden ist die Verbesserung deutlicher.

## Fehlerbehebungen

### Überwachung

- Die Speicherrangliste lässt keine Prozesse von root oder anderen Benutzern mehr weg: Wenn sich der physische Speicher-Footprint nicht lesen lässt, greift die Rangliste jetzt auf den weiterhin gemeldeten residenten Speicher (RSS) zurück. Prozesse wie Parallels-VMs verschwinden dadurch nicht mehr aus der Liste.
