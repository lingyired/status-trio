# Versión %VERSION% (Compilación %BUILD%)

## Novedades y mejoras

### Panel y barra de menús

- Elige la animación de apertura del panel de estado en Ajustes: Fundido (predeterminada), Caída, Deslizar, Rápida o Ninguna.
- El ancho de una instancia de la barra de menús ahora es un mínimo real: las lecturas más largas ensanchan el elemento en lugar de recortarse, y las velocidades de red inferiores a 1 KB/s se muestran en B/s.
- Las Acciones rápidas pueden mostrar 2–5 mosaicos por fila, con una altura de mosaico independiente (Compacta, Estándar, Amplia); una lista corta se reparte por toda la fila.
- Las Acciones rápidas incluyen una capa de limpieza que cubre la pantalla actual y muestra su atajo de salida.
- La clasificación de memoria ahora muestra la huella física y el RSS uno al lado del otro.
- La temperatura de la batería puede usar la unidad °C completa en los anillos de la barra de menús y del Dock (Ajustes › Monitorización de hardware).
- Nueva opción: la rueda del ratón ajusta los deslizadores de volumen, brillo y entrada; si se desactiva, la rueda desplaza el panel.
- La página de detalle adjunta conserva su altura entre aperturas, aparece junto con el resumen y el panel sigue siendo desplazable mientras se estabiliza su altura.
- Las filas de auriculares de terceros ya no dejan un marcador vacío del modo de escucha cuando una lectura termina sin control.
- La lista de instancias de la barra de menús sigue accesible con ventanas estrechas, y las unidades de velocidad ahora incluyen ejemplos.

### Batería y carga

- «Cargar al 100 % ahora» tiene su propio interruptor de cancelación, desactivado de forma predeterminada; al activarlo se pide confirmación. Cancelar escribe el límite de carga configurado en Ajustes.
- El resumen del panel y la página de detalles de la batería comparten ahora el mismo botón de carga.
- El modo de alto rendimiento ahora usa la clave de escritura unificada `powermode` cuando `pmset -g` la informa (macOS 15.8 y firmware posterior).

### Límite de carga en macOS 13–15 (beta)

- Un nuevo límite de carga experimental mantiene un tope del 80–100 % mediante el ayudante de energía: `BCLM` en Intel, `CH0B`/`CH0C`/`CHTE` en Apple Silicon, o la banda de firmware `bfD0`/`bfE0`/`bfF0` en macOS 15.7 y posterior.
- Elige si cerrar la tapa pausa la carga o mantiene el Mac despierto hasta alcanzar el tope.
- «Cargar al 100 % ahora» termina al 100 % y restaura el tope.
- Tras una actualización de macOS, el límite se desactiva automáticamente; vuelve a activarlo si lo sigues queriendo.
- Es una beta: el comportamiento en hardware real aún se está validando. Desactiva la Carga optimizada de la batería de macOS para que no compita con el límite y usa la acción de restauración en Ajustes si se interrumpe una escritura.
