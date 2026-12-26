# Versión %VERSION% (Compilación %BUILD%)

## Optimizaciones

### Barra de menús

- Se ha optimizado el dibujado de los grupos de la barra de menús: los iconos, las imágenes de texto y los fotogramas de la animación de carga que no cambian se guardan en caché para evitar redibujados repetidos. Esto reduce el uso de CPU y el consumo de energía en reposo, con una mejora más evidente durante la carga.
