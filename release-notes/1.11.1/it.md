Questa versione è dedicata a mia moglie, così arguta. Ci sposiamo: grazie per la tua pazienza e la tua compagnia. Le prossime versioni vorrei aggiornarle insieme a te.

# Versione %VERSION% (Build %BUILD%)

## Novità e miglioramenti

### Layout della barra dei menu

- La barra dei menu può ora ospitare più istanze indipendenti, ciascuna con il proprio elemento di stato; i preset integrati coprono rete, CPU, GPU, memoria, disco, consumi e ventola e restano modificabili dopo l’aggiunta.
- Un’istanza supporta due righe, mescolando fonti dati, testo e icone in linea, con font, dimensione, colore e allineamento impostati per riga; i valori cambiano senza tremolii.
- Esporta tutte le istanze o importale in blocco; ogni istanza può definire separatamente l’azione al clic e al passaggio del mouse, ed essere disattivata da sola dal menu contestuale.

### Frequenza di raccolta

- Una nuova pagina «Frequenza di raccolta» gestisce in un unico posto la cadenza di pannello, barra dei menu, Dock e cronologia in background, con un cursore per raccoglitore.
- Tre preset — Risparmio, Bilanciato, Reattivo — applicano tutto insieme; l’aggiornamento dell’interfaccia può essere limitato a parte e i raccoglitori senza utilizzatori si mettono in pausa da soli.

### Azioni rapide

- Le pillole di mantenimento attivo diventano una griglia di azioni rapide riordinabile, con mantieni il sistema attivo, modalità scura, Night Shift, blocco schermo e salvaschermo.
- La griglia può mostrare 4 o 5 per riga; con «Impedisci il sonno alla chiusura del coperchio» e solo lo schermo integrato, chiudendo il coperchio lo schermo si spegne, disattivabile nelle impostazioni.

### Aspetto

- Nuovo Impostazioni › Pannello di stato › Aspetto: segui il sistema, chiaro o scuro. Influisce solo sulle finestre di Status Trio e si applica subito.

### Guida e impostazioni

- La guida iniziale aggiunge una pagina per spuntare sezioni del pannello di stato e preset della barra dei menu.
- La barra laterale delle impostazioni ora è composta da tre gruppi comprimibili con le pagine riorganizzate; Pannello di stato e Impostazioni app restano fissati in basso; nuovi stili di unità di velocità (standard/compatto/minimo) valgono per pannello e barra dei menu.

### Frequenza della CPU

- La frequenza stimata ora copre M1–M6, corregge `0.00 GHz` su M4/M5 e aggiunge il rilevamento multi-cluster e la visualizzazione dei super-core per M5 Pro/Max e M6.

## Correzioni

- I livelli delle batterie Bluetooth compaiono subito dalla cache all’apertura del pannello, non lampeggiano più alla riapertura e mantengono l’ordine delle righe dopo riletture e attivazioni della radio.
- Corretta la scrittura dell’audio spaziale degli AirPods, che veniva ignorata.
- Una riga di ascolto compressa occupa al massimo una riga, l’altezza del pannello non salta più.
- L’elenco delle app più esigenti sulla scheda di rete segue la cadenza impostata invece di 5 secondi fissi.
- Corretta la larghezza delle colonne delle schede a 940 pt, il piè di pagina fisso delle pagine pannello e app, e la resa delle tessere colorate.
- I pannelli nascosti liberano il contenuto, la CPU inattiva delle istanze della barra dei menu scende, il rendering ridisegna solo ai valori cambiati e l’ascolto del volume è basato su eventi.
