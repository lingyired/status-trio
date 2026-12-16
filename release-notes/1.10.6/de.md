# Version %VERSION% (Build %BUILD%)

## Neue Funktionen und Verbesserungen

### Symbole und Ringe

- Speicherdruck wird jetzt als Prozentwert angezeigt und kann als Datenquelle für die obere Markierung, den oberen Bogen, den unteren Indikator und „Systemüberwachung → Anzeige im Ring“ dienen.
- AirPods-Ringe können jetzt separate Farben für linken Ohrhörer, rechten Ohrhörer und die Einzelbogen-Darstellung verwenden; die AirPods-Einstellungen zeigen jetzt Hinweise zu Bluetooth-Berechtigung und „Bluetooth-Geräteakkus anzeigen“.
- „Wird geladen“ und „Verbunden (lädt nicht)“ haben jetzt getrennte Statusfarben und lassen sich unabhängig einstellen; bestehende Konfigurationen übernehmen automatisch die bisherige Ladefarbe.

### Systemüberwachung und Statuspanel

- Die Aktualisierungsintervalle der Hardwareüberwachung lassen sich jetzt pro Messwert einstellen: CPU-Auslastung, GPU-Auslastung, Speicher, Netzwerk, Temperatur und Datenträger-E/A. Die Liste der Apps mit hoher Auslastung hat ein eigenes Intervall. Das Panel liest die neuesten Werte im eingestellten Takt, während Symbole in Echtzeit bleiben; das alte einzelne Intervall wird automatisch migriert.
- Die App-Energieliste auf der Batterie-Detailseite wurde verbessert: Sie schätzt den Energieverbrauch jetzt anhand von CPU und GPU, wodurch die Berechnung genauer wird; das Statistikfenster umfasst jetzt die letzte Minute.
- Die Energierangliste behält die Top 10, zeigt standardmäßig 5 Apps und lässt sich ein-/ausklappen; der Zustand bleibt erhalten. Bei aktivierter Hintergrundüberwachung kann das Abtastintervall auf bis zu 5 Sekunden gesenkt werden (bei geöffneter Seite wird weiterhin alle 5 Sekunden aktualisiert).
- Bei Bluetooth-Geräten wird neben dem Akku-Prozentsatz jetzt ein Ladesymbol angezeigt (getrennt für AirPods links, rechts und Ladecase).
- Das Energieflussdiagramm zeigt jetzt die Batterieunterstützung anteilig nach Watt, wenn das Netzteil nicht genug Leistung liefert und die Batterie gleichzeitig entlädt; die Bezeichnung „Systemleistung“ im Statuspanel heißt jetzt „Gesamtleistung“.

## Fehlerbehebungen

- Automatische Update-Prüfungen zeigen keinen Hinweis mehr und stehlen keinen Fokus, wenn eine andere App im Vollbild läuft (z. B. ein Spiel); die Prüfung wird aufgeschoben und nach dem Verlassen des Vollbilds einmal nachgeholt. Manuelle Prüfungen sind nicht betroffen.
- Die erste Zeile (Versionsnummer) im Rechtsklick-Menü der Statusleiste wurde auf macOS 15 abgeschnitten und zeigte einen Scrollpfeil; das Menü wird jetzt unter dem Statusobjekt verankert.
- Der Hochleistungsmodus war fälschlich auf macOS 26.4 beschränkt; er wird jetzt anhand von Apple Silicon und der `pmset`-Fähigkeit freigeschaltet, mit dem passenden Befehl für macOS 26 und ältere Versionen.
- Bei stummgeschaltetem System zeigen Lautstärkezahl und Bogen oben am Hardwarering jetzt 0 statt des Werts vor dem Stummschalten.
- AirPods-Akku fiel nach etwa 60 Sekunden auf den Mac-Akku zurück oder blieb im Ladeplatzhalter, wenn AirPods als Datenquelle für den oberen Bogen gewählt war; behoben.
- Horizontales Trackpad-Scrollen im Panel wurde durch „Natürliches Scrollen“ beeinflusst; jetzt gilt fest: rechts erhöht, links verringert.
- Die lokale Wi-Fi-IP wurde ohne Standortberechtigung ebenfalls versteckt; sie wird jetzt weiterhin angezeigt (Verbunden · IP), nur der Wi-Fi-Name benötigt die Standortberechtigung.
- Hardwaredetailseiten öffneten leer und Datenträger-/Speicherdaten warteten auf die nächste Aktualisierung; jetzt wird ein Cache der letzten 5 Minuten wiederhergestellt und Datenträger-/Speicherdaten sofort angezeigt.
- Die Farbauswahl für AirPods-Ringe zeigte nicht die aktuell wirksame Farbe; behoben.
- Auf Macs, auf denen „Wachhalten bei geschlossenem Deckel“ nie aktiviert wurde, wurde fälschlich DS-R4 gemeldet; der Schalter zeigt jetzt den korrekten Ausgangszustand und funktioniert beim ersten Klick.
