# Version %VERSION% (Build %BUILD%)

## Optimierungen

### Menüleiste

- Die Darstellung von Menüleisten-Gruppen wurde optimiert: Unveränderte Symbole, Textbitmaps und Frames der Ladeanimation werden zwischengespeichert, um wiederholtes Neuzeichnen zu vermeiden. Das senkt die CPU-Auslastung und den Energieverbrauch im Leerlauf; beim Laden ist die Verbesserung deutlicher.
