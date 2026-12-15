# Versión %VERSION% (Compilación %BUILD%)

## Novedades y mejoras

### Varias instancias de icono

- Añade varias instancias de icono: cada icono puede definir sus propios arcos, icono central, visualización inferior y acción al hacer clic.
- Nuevas formas de anillo «cuadrado de esquinas rectas» y «cuadrado redondeado».

### Barra de menús y apariencia de los iconos

- La frecuencia de CPU ya está disponible en el icono central: muestra la frecuencia del chip ponderada por el número de núcleos P/E/S; si la lectura falta o está desactualizada, se mantiene la última estimación en lugar de parpadear `--`.
- El icono central de la fuente de entrada puede mostrar las mayúsculas y minúsculas en inglés: seguir Bloq Mayús / Mayús, siempre A o siempre a; se configura por icono y las instancias antiguas heredan el del icono principal.
- En la barra de menús, el elemento «Batería» con el color «Seguir origen de datos» reutiliza el color de estado del anillo de batería.
- En la primera instalación y el primer inicio, el icono principal aparece de forma predeterminada a la derecha de la barra de menús (a unos 200 pt del borde derecho).

### Instancias de la barra de menús

- Cada elemento de la barra de menús puede sobrescribir el tamaño de fuente, la negrita y las cifras de ancho fijo; si no se define, sigue el estilo de la fila actual.
- Las acciones de detalle pueden abrir «Solo detalle» o «Resumen + detalle» en paralelo, guardado por instancia.

### Acciones rápidas

- Nueva «Limpiar teclado»: bloquea la entrada normal del teclado mientras el ratón y el trackpad siguen funcionando; pulsa ⌃⌥⇧⌘+Return para salir. Requiere permiso de Accesibilidad.

### Ajustes y búsqueda

- Nueva página «Colores» para gestionar todos los colores de iconos y panel en un solo lugar; «Principal» sigue la apariencia del sistema y los colores fijos conservan su transparencia.
- Búsqueda en la barra lateral de Ajustes: escribe una palabra clave para ver resultados y haz clic para ir al ajuste correspondiente; también funciona con varias palabras y nombres de métricas.
- La ventana de Ajustes tiene ahora un ancho mínimo de 1000 pt y se puede reducir hasta 900 pt.
- «Ajustes de la app → Ventana → Restaurar tamaño de la ventana de ajustes» está disponible en las versiones release y se puede encontrar en la búsqueda.
- Mejoradas las traducciones al chino tradicional.

### Panel

- Las zonas clicables comparten ahora un resaltado al pasar el ratón; los paneles de vidrio usan Liquid Glass nativo.
- Corregida la medición de altura de las filas de AirPods y el marcador y detección del modo de escucha Bluetooth.
- Con la apariencia «Automática», cambiar a modo oscuro ya no desactiva la programación automática del sistema; «Mantener automática» está desactivado de forma predeterminada y sigue los cambios de tema externos.

### Hardware y memoria

- «Memoria usada» ahora coincide con Monitor de actividad; nueva opción «Incluir memoria purgable en la memoria usada» (desactivada de forma predeterminada).
- La presión de memoria ahora se muestrea para el anillo RAM y la página de memoria, manteniendo el último valor durante lecturas lentas.
- Los umbrales predeterminados de temperatura de CPU ahora son: aviso 75 °C, crítico 90 °C.
- Las tarjetas de anillo hardware siguen la unidad de visualización elegida; las pantallas DDC externas no disponibles ya no se sondean repetidamente y cada pantalla puede reintentar el brillo por separado.

### Suspensión y activación

- La protección contra la suspensión con la tapa cerrada ahora se relee y se restaura tras un reinicio externo, y las escrituras de estado se confirman mediante una lectura independiente.
- Corregido que la batería o la barra de menús no se actualizaran tras una noche con la tapa cerrada.

### Rendimiento

- Menor coste del muestreo de disco, la reconstrucción de la barra de menús y las escrituras de ajustes; el muestreo de hardware se reanuda tras reactivar la pantalla.
- Limitada la concurrencia de lecturas de batería tras un tiempo agotado para que las lecturas obsoletas no sobrescriban la actual.
