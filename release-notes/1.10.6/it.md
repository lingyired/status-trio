# Versione %VERSION% (Build %BUILD%)

## Novità e miglioramenti

### Icone e anelli

- È stata aggiunta la percentuale di pressione memoria, utilizzabile come fonte dati per l’indicatore superiore, l’arco superiore, l’indicatore inferiore e «Monitoraggio sistema → Visualizzazione nell’anello».
- Gli anelli AirPods possono ora usare colori separati per auricolare sinistro, auricolare destro e layout ad arco singolo; la pagina AirPods mostra ora suggerimenti su autorizzazione Bluetooth e «Mostra batteria dei dispositivi Bluetooth».
- «In carica» e «Collegato (non in carica)» hanno ora colori di stato separati e configurabili singolarmente; le configurazioni esistenti mantengono automaticamente il colore di carica precedente.

### Monitoraggio sistema e pannello di stato

- Gli intervalli di aggiornamento del monitoraggio hardware ora si possono impostare per metrica: utilizzo CPU, utilizzo GPU, memoria, rete, temperatura e I/O disco. L’elenco delle app con uso elevato ha un intervallo dedicato. Il pannello legge i valori più recenti alla cadenza impostata mentre le icone restano in tempo reale; il vecchio intervallo unico viene migrato automaticamente.
- L’elenco del consumo energetico delle app nella pagina Batteria è stato migliorato: ora stima l’energia usando CPU e GPU, rendendo il calcolo più preciso, e la finestra statistica ora copre l’ultimo minuto.
- La classifica mantiene le prime 10 app, ne mostra 5 per impostazione predefinita e può essere espansa o compressa ricordando lo stato; con il monitoraggio in background attivo, l’intervallo di campionamento può scendere fino a 5 secondi (la pagina continua ad aggiornarsi ogni 5 secondi quando è aperta).
- Le righe della batteria dei dispositivi Bluetooth ora mostrano un fulmine di carica accanto alla percentuale (separatamente per AirPods sinistro, destro e custodia).
- Il diagramma del flusso di energia ora mostra l’apporto della batteria in proporzione ai watt quando l’alimentatore non fornisce energia sufficiente e la batteria si scarica contemporaneamente; l’etichetta «Potenza sistema» del pannello di stato diventa «Potenza totale».

## Correzioni

- Il controllo automatico degli aggiornamenti non mostra più una finestra né ruba il focus mentre un’altra app è a schermo intero (ad esempio un gioco); il controllo viene rinviato e riprovato una volta dopo l’uscita dallo schermo intero. I controlli manuali non sono interessati.
- Corretto il taglio della prima riga (numero di versione) e della freccia di scorrimento nel menu contestuale della barra dei menu su macOS 15; il menu ora è ancorato sotto l’elemento di stato.
- Corretto il limite errato della modalità Alto consumo a macOS 26.4; ora viene determinata da Apple Silicon e dalla capacità di `pmset`, con il comando corretto su macOS 26 e versioni precedenti.
- Con il sistema in muto, il numero del volume e l’arco nella parte superiore dell’anello hardware ora mostrano 0 invece della percentuale precedente al muto.
- Corretto il ritorno della batteria AirPods a quella del Mac o il blocco sul segnaposto di caricamento dopo circa 60 secondi quando AirPods è scelto come fonte dell’arco superiore.
- Corretto lo scorrimento orizzontale del trackpad nel pannello influenzato dallo «scorrimento naturale»; ora è fisso: a destra aumenta, a sinistra diminuisce.
- Corretto l’IP locale Wi-Fi nascosto anche senza autorizzazione alla posizione; ora viene comunque mostrato (Connesso · IP) e solo il nome Wi-Fi richiede l’autorizzazione.
- Corretto l’apertura vuota delle pagine di dettaglio hardware e l’attesa del successivo aggiornamento per i dati disco/memoria; ora viene ripristinata una cache degli ultimi 5 minuti e i dati disco/memoria compaiono subito.
- Corretto il selettore colore degli anelli AirPods che non mostrava il colore attualmente effettivo.
- Corretto un falso errore DS-R4 sui Mac che non avevano mai attivato «Mantieni sveglio con coperchio chiuso»; l’interruttore ora mostra lo stato iniziale corretto e funziona al primo clic.
