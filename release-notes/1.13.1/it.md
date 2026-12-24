🎄 Buon Natale a tutti!

# Versione %VERSION% (Build %BUILD%)

## Novità e miglioramenti

### Gruppi della barra dei menu

- Nuovi gruppi della barra dei menu: unisci icone e testo in un unico gruppo e regola liberamente lo spazio interno, ideale per chi desidera una barra dei menu più compatta.
- Sono supportati più gruppi e qualsiasi icona e testo possono essere abbinati liberamente.

### Posizione di visualizzazione

- La vecchia posizione di visualizzazione a quattro scelte diventa tre interruttori indipendenti: «Mostra icona nel Dock», «Mostra icone nella barra dei menu» (include l’icona principale e le istanze di icona) e «Mostra istanze di testo nella barra dei menu». La voce delle impostazioni si chiama ora «Posizione di visualizzazione e Dock».

### Testo e icone della barra dei menu

- La pagina «Layout della barra dei menu» diventa «Layout del testo della barra dei menu». Le istanze di testo vengono ora disegnate direttamente in una vista: il testo si allinea ai pixel del dispositivo, appare più nitido e segue subito l’aspetto chiaro/scuro del sistema.
- Le istanze di testo aggiungono l’impostazione «Interlinea» (0–8 pt), salvata con ogni istanza.
- L’anello esterno diviso degli AirPods è allineato all’anello della batteria chiuso: corretti la larghezza dell’apertura superiore e la posizione verticale negli anelli quadrati (#457).

### Azioni rapide

- «Pulisci tastiera» ora blocca anche i tasti funzione F1–F12; alimentazione, sospensione, riavvio e spegnimento restano disponibili.
- Nuova opzione «Blocca anche trackpad e mouse» (disattivata per impostazione predefinita): durante la pulizia clic, trascinamenti e scorrimento vengono ignorati per evitare tocchi accidentali.
- Per uscire dalla pulizia ora occorre tenere premuto Esc per 3 secondi (rilasciare o premere un altro tasto annulla) invece di ⌃⌥⇧⌘+Return; il suggerimento di uscita resta visibile durante la pulizia.

### Impostazioni

- «Apri al login» ora resta sincronizzato con il sistema: gli elementi già registrati o rimossi vengono considerati conclusi, lo stato viene riletto all’attivazione dell’app e dopo una breve attesa parte un ulteriore controllo automatico dopo il cambio (#450).

## Correzioni

### Pannello e barra dei menu

- Alla prima apertura il pannello non mostra più il riepilogo in alto con una grande area vuota sotto; dopo il risveglio del sistema o l’accensione tardiva di uno schermo esterno, barra dei menu e pannello ripetono l’aggiornamento successivo al risveglio (#459).
- Gli anelli CPU/GPU/memoria/SSD del pannello mostrano `--` prima del primo campione invece di uno 0% finto; le metriche mancanti ricevono una lettura aggiuntiva dopo 0,4 s, così l’apertura non attende più il ciclo successivo.
- Corretto il chevron di espansione Wi-Fi che non era cliccabile.
- Il segno di spunta nei dettagli Wi-Fi si aggiorna subito dopo il cambio di rete (#460).
- Corretta la riga della versione nel menu contestuale che poteva essere compattata su macOS 26 e successivi.
- Ottimizzata la posizione degli indicatori superiori quando l’icona della barra dei menu è più piccola di 26 pt.

### Monitoraggio

- Ripristinato il campionamento delle app con maggiore uso di GPU: non è più limitato dall’architettura della CPU, supporta le versioni di macOS che espongono il tempo GPU accumulato direttamente sul nodo client e innalza il limite dell’intervallo di campionamento a 60 secondi.
