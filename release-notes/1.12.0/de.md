# Version %VERSION% (Build %BUILD%)

## Neue Funktionen und Verbesserungen

### Panel und Menüleiste

- Die Öffnungsanimation des Statuspanels lässt sich in den Einstellungen wählen: Einblenden (Standard), Fallen, Schieben, Schnell oder Keine.
- Die Breite einer Menüleisten-Instanz ist jetzt ein echtes Minimum: Längere Werte verbreitern das Element, statt abgeschnitten zu werden; Netzraten unter 1 KB/s werden als B/s angezeigt.
- Schnellaktionen zeigen 2–5 Kacheln pro Zeile, mit separater Kachelhöhe (Kompakt, Standard, Locker); eine kurze Liste füllt die Zeile.
- Die Schnellaktionen enthalten eine Bildschirmreinigungs-Überlagerung, die das aktuelle Display abdeckt und den Beenden-Kurzbefehl anzeigt.
- Die Speicherrangliste zeigt jetzt den physischen Speicher-Footprint und RSS nebeneinander.
- Die Batterietemperatur kann in Menüleisten- und Dock-Ringen die vollständige Einheit °C verwenden (Einstellungen › Hardwareüberwachung).
- Neue Option: Das Mausrad stellt Lautstärke-, Helligkeits- und Eingaberegler ein; ausgeschaltet scrollt es stattdessen das Panel.
- Die angeheftete Detailseite behält ihre Höhe zwischen dem Öffnen, blendet gemeinsam mit der Übersicht ein, und das Panel bleibt scrollbar, während sich die Höhe setzt.
- Kopfhörerzeilen von Herstellern behalten keinen leeren Platzhalter für den Hörmodus, wenn eine Abfrage ohne Steuerelement endet.
- Die Liste der Menüleisten-Instanzen bleibt bei schmalen Fenstern erreichbar; die Geschwindigkeitseinheiten zeigen jetzt Beispiele.

### Batterie und Laden

- „Jetzt voll laden“ hat einen eigenen, standardmäßig ausgeschalteten Abbrechen-Schalter; das Einschalten verlangt eine Bestätigung. Abbrechen schreibt das in den Einstellungen konfigurierte Ladelimit.
- Panel-Übersicht und Batterie-Detailseite teilen sich jetzt dieselbe Lade-Schaltfläche.
- Der Hochleistungsmodus folgt jetzt dem einheitlichen Schreibschlüssel `powermode`, wenn `pmset -g` ihn meldet (macOS 15.8 und spätere Firmware).

### Ladelimit unter macOS 13–15 (Beta)

- Ein neues experimentelles Ladelimit hält über den Energie-Helfer eine Obergrenze von 80–100 %: `BCLM` auf Intel, `CH0B`/`CH0C`/`CHTE` auf Apple Silicon oder das Firmware-Band `bfD0`/`bfE0`/`bfF0` ab macOS 15.7.
- Wähle, ob das Schließen des Deckels das Laden pausiert oder den Mac bis zum Erreichen der Grenze wach hält.
- „Jetzt voll laden“ endet bei 100 % und stellt die Obergrenze wieder her.
- Nach einem macOS-Update wird das Limit automatisch ausgeschaltet; schalte es wieder ein, wenn du es weiterhin möchtest.
- Dies ist eine Beta: Das Verhalten auf echter Hardware wird noch geprüft. Schalte das optimierte Batterieladen von macOS aus, damit es nicht gegen das Limit arbeitet, und nutze die Wiederherstellung in den Einstellungen, wenn ein Schreibvorgang unterbrochen wurde.
