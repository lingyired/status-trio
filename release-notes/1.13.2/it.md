# Versione %VERSION% (Build %BUILD%)

## Ottimizzazioni

### Barra dei menu

- Ottimizzato il rendering dei gruppi della barra dei menu: le icone, le immagini del testo e i fotogrammi dell’animazione di ricarica invariati vengono memorizzati nella cache per evitare ridisegni ripetuti. Ciò riduce l’uso della CPU e i consumi a riposo, con un miglioramento più evidente durante la ricarica.

## Correzioni

### Monitoraggio

- Corretta la classifica della memoria che escludeva i processi di root e di altri utenti: quando non è possibile leggere l’impronta fisica della memoria, ora usa la memoria residente (RSS) ancora fornita dal sistema, così processi come le macchine virtuali Parallels non scompaiono più dall’elenco.
