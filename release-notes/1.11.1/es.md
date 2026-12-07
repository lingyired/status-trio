Esta versión está dedicada a mi esposa tan ingeniosa. Nos vamos a casar: gracias por tu paciencia y tu compañía. Todas las versiones que vengan, quiero actualizarlas contigo.

# Versión %VERSION% (Compilación %BUILD%)

## Novedades y mejoras

### Diseño de la barra de menús

- La barra de menús ahora puede tener varias instancias independientes, cada una con su propio elemento de estado; los ajustes predefinidos cubren red, CPU, GPU, memoria, disco, consumo y ventilador, y siguen siendo editables tras añadirlos.
- Cada instancia admite dos líneas, combinando fuentes de datos, texto e iconos en línea, con fuente, tamaño, color y alineación por línea; los valores cambian sin saltos.
- Exporta todas las instancias o impórtalas en bloque; cada instancia puede definir por separado la acción al hacer clic y al pasar el cursor, y desactivarse sola desde el menú contextual.

### Frecuencia de recogida

- Una nueva página «Frecuencia de recogida» gestiona en un solo lugar la cadencia del panel, la barra de menús, el Dock y el historial en segundo plano, con un control deslizante por recopilador.
- Tres ajustes — Ahorro, Equilibrado, Respuesta rápida — aplican todo a la vez; la actualización de la interfaz puede limitarse por separado y los recopiladores sin uso se pausan automáticamente.

### Acciones rápidas

- Las píldoras de mantener activo pasan a ser una cuadrícula de acciones rápidas reordenable, con mantener el sistema despierto, modo oscuro, Night Shift, bloquear pantalla y salvapantallas.
- La cuadrícula puede mostrar 4 o 5 por fila; con «Evitar reposo al cerrar la tapa» y solo la pantalla integrada, cerrar la tapa apaga la pantalla, y puede desactivarse en Ajustes.

### Apariencia

- Nuevo Ajustes › Panel de estado › Apariencia: seguir el sistema, claro u oscuro. Solo afecta a las ventanas de Status Trio y se aplica al instante.

### Guía y ajustes

- La guía de configuración inicial añade una página para marcar secciones del panel de estado y ajustes predefinidos de la barra de menús.
- La barra lateral de ajustes ahora tiene tres grupos plegables con las páginas reorganizadas, y Panel de estado y Ajustes de la app quedan fijados abajo; nuevos estilos de unidad de velocidad (estándar/compacto/mínimo) se aplican al panel y a la barra de menús.

### Frecuencia de la CPU

- La frecuencia estimada ahora cubre M1–M6, corrige `0.00 GHz` en M4/M5 y añade detección multiclúster y visualización de supernúcleos para M5 Pro/Max y M6.

## Correcciones

- Los niveles de batería Bluetooth aparecen al instante desde la caché al abrir el panel, ya no parpadean al reabrirlo y mantienen el orden de filas al releer y al activar o desactivar la radio.
- Corregida la escritura de audio espacial de AirPods, que se ignoraba.
- Una fila de escucha plegada ocupa como máximo una línea, así la altura del panel ya no salta.
- La lista de aplicaciones con más consumo de la tarjeta de red sigue la cadencia configurada en lugar de 5 segundos fijos.
- Corregido el ancho de columna de las tarjetas a 940 pt, el pie fijo de las páginas de panel y aplicación, y la visualización de las tarjetas de color.
- Los paneles ocultos liberan su contenido, baja la CPU en reposo de las instancias de la barra de menús, el render solo repinta cuando cambian los valores y la escucha de volumen es por eventos.
