# Versione %VERSION% (Build %BUILD%)

## Novità e miglioramenti

### Più istanze di icona

- Aggiungi più istanze di icona: ogni icona può definire i propri archi, l’icona centrale, la visualizzazione inferiore e l’azione al clic.
- Nuove forme ad anello «quadrato ad angoli retti» e «quadrato arrotondato».

### Barra dei menu e aspetto delle icone

- La frequenza CPU è disponibile nell’icona centrale: mostra la frequenza del chip ponderata per il numero di core P/E/S; se la lettura manca o è scaduta, resta visibile l’ultima stima invece di far lampeggiare `--`.
- L’icona centrale della sorgente di input può mostrare le maiuscole/minuscole inglesi: Segui Bloc Maius / Maiusc, sempre A o sempre a; impostabile per icona, le vecchie istanze ereditano dall’icona principale.
- Nella barra dei menu, l’elemento «Batteria» con il colore «Segui origine dati» riutilizza il colore di stato dell’anello batteria.
- Alla prima installazione e al primo avvio, l’icona principale compare per impostazione predefinita a destra nella barra dei menu (a circa 200 pt dal bordo destro).

### Istanze della barra dei menu

- Ogni elemento della barra dei menu può sovrascrivere dimensione del font, grassetto e cifre a larghezza fissa; se non impostati, seguono lo stile della riga.
- Le azioni di dettaglio possono aprire «Solo dettaglio» o «Riepilogo + dettaglio» affiancati, salvato per istanza.

### Azioni rapide

- Nuova «Pulizia tastiera»: blocca l’input normale della tastiera, mentre mouse e trackpad continuano a funzionare; premi ⌃⌥⇧⌘+Return per uscire. Richiede l’autorizzazione Accessibilità.

### Impostazioni e ricerca

- Nuova pagina «Colori» per gestire tutte le icone e i colori del pannello in un unico posto; «Principale» segue l’aspetto di sistema e i colori fissi mantengono la trasparenza.
- Ricerca nella barra laterale delle Impostazioni: digita una parola chiave per vedere i risultati e fai clic per passare all’impostazione; funzionano anche più parole e nomi di metriche.
- La finestra Impostazioni ha ora una larghezza minima di 1000 pt e può essere ridotta fino a 900 pt.
- «Impostazioni app → Finestra → Ripristina dimensioni finestra Impostazioni» è disponibile nelle build release e si trova con la ricerca.
- Migliorate le traduzioni in cinese tradizionale.

### Pannello

- Le aree cliccabili condividono ora un’evidenziazione al passaggio del mouse; i pannelli in vetro usano il Liquid Glass nativo.
- Corretta la misura dell’altezza delle righe AirPods, oltre al segnaposto e al rilevamento della modalità di ascolto Bluetooth.
- Con l’aspetto «Automatico», attivare il tema scuro non disattiva più la pianificazione automatica del sistema; «Mantieni automatico» è disattivato per impostazione predefinita e segue i cambi di tema esterni.

### Hardware e memoria

- «Memoria usata» ora corrisponde a Monitoraggio attività; nuova opzione «Includi memoria eliminabile nella memoria usata» (disattivata per impostazione predefinita).
- La pressione della memoria viene ora campionata per l’anello RAM e la pagina memoria, mantenendo l’ultimo valore durante letture lente.
- Soglie predefinite della temperatura CPU ora: avviso 75 °C, critica 90 °C.
- Le schede degli anelli hardware seguono l’unità di visualizzazione scelta; i display DDC esterni non disponibili non vengono più interrogati ripetutamente e ogni display può ritentare la luminosità separatamente.

### Sonno e risveglio

- La protezione dalla sospensione a coperchio chiuso ora rilegge e ripristina lo stato dopo un reset esterno; le scritture dello stato vengono confermate da una rilettura indipendente.
- Corretto il mancato aggiornamento di batteria o barra dei menu dopo una notte a coperchio chiuso.

### Prestazioni

- Ridotto il carico di campionamento del disco, ricostruzione della barra dei menu e scrittura delle impostazioni; il campionamento hardware riprende dopo il risveglio del display.
- Limitato il parallelismo delle letture batteria dopo un timeout, così i valori scaduti non sovrascrivono quello attuale.
