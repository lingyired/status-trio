# Versione %VERSION% (Build %BUILD%)

## Novità e miglioramenti

### Pannello e barra dei menu

- Scegli l'animazione di apertura del pannello di stato nelle Impostazioni: Dissolvenza (predefinita), Caduta, Scorrimento, Rapida o Nessuna.
- La larghezza di un'istanza della barra dei menu è ora un minimo reale: le letture più lunghe allargano l'elemento invece di essere tagliate, e le velocità di rete inferiori a 1 KB/s vengono mostrate in B/s.
- Le Azioni rapide possono mostrare 2–5 riquadri per riga, con un'altezza del riquadro separata (Compatta, Standard, Ampia); un elenco breve si estende su tutta la riga.
- Le Azioni rapide includono una sovrapposizione per la pulizia dello schermo che copre il display corrente e mostra la scorciatoia di uscita.
- La classifica della memoria ora mostra l'impronta fisica e l'RSS affiancati.
- La temperatura della batteria può usare l'unità °C completa negli anelli della barra dei menu e del Dock (Impostazioni › Monitoraggio hardware).
- Nuova opzione: la rotellina regola i cursori di volume, luminosità e ingresso; se disattivata, scorre il pannello.
- La pagina di dettaglio allegata mantiene l'altezza tra un'apertura e l'altra, appare insieme al riepilogo e il pannello resta scorrevole mentre l'altezza si stabilizza.
- Le righe delle cuffie di terze parti non mantengono più un segnaposto vuoto della modalità di ascolto quando una lettura termina senza un controllo.
- L'elenco delle istanze della barra dei menu resta raggiungibile con finestre strette e le unità di velocità ora mostrano esempi.

### Batteria e ricarica

- «Ricarica al 100% ora» ha un proprio interruttore di annullamento, disattivato per impostazione predefinita; l'attivazione richiede una conferma. L'annullamento riscrive il limite di carica configurato nelle Impostazioni.
- Il riepilogo del pannello e la pagina dei dettagli della batteria ora condividono lo stesso pulsante di ricarica.
- La modalità ad alte prestazioni ora segue la chiave di scrittura unificata `powermode` quando `pmset -g` la riporta (macOS 15.8 e firmware successivi).

### Limite di carica su macOS 13–15 (beta)

- Un nuovo limite di carica sperimentale mantiene un tetto dell'80–100% tramite l'helper di alimentazione: `BCLM` su Intel, `CH0B`/`CH0C`/`CHTE` su Apple Silicon, o la banda firmware `bfD0`/`bfE0`/`bfF0` da macOS 15.7.
- Scegli se chiudere il coperchio mette in pausa la carica o tiene il Mac sveglio fino al tetto.
- «Ricarica al 100% ora» termina al 100% e ripristina il tetto.
- Dopo un aggiornamento di macOS il limite si disattiva automaticamente; riattivalo se lo desideri ancora.
- È una beta: il comportamento su hardware reale è ancora in fase di verifica. Disattiva la ricarica ottimizzata di macOS per evitare conflitti con il limite e usa il ripristino nelle Impostazioni se una scrittura viene interrotta.
