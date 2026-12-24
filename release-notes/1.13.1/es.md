🎄 ¡Feliz Navidad a todos!

# Versión %VERSION% (Compilación %BUILD%)

## Novedades y mejoras

### Grupos de la barra de menús

- Nuevos grupos en la barra de menús: reúne iconos y texto en un mismo grupo y ajusta libremente el espacio interior, ideal si quieres una barra de menús más compacta.
- Se admiten varios grupos y cualquier icono y texto pueden combinarse libremente.

### Posición de visualización

- La antigua posición de visualización de cuatro opciones ahora son tres interruptores independientes: «Mostrar icono en el Dock», «Mostrar iconos en la barra de menús» (incluye el icono principal y las instancias de icono) y «Mostrar instancias de texto en la barra de menús». La entrada de ajustes pasa a llamarse «Posición de visualización y Dock».

### Texto e iconos de la barra de menús

- La página «Distribución de la barra de menús» pasa a llamarse «Distribución del texto de la barra de menús». Las instancias de texto ahora se dibujan directamente en una vista: el texto se alinea a los píxeles del dispositivo, se ve más nítido y sigue al instante la apariencia clara/oscura del sistema.
- Las instancias de texto añaden el ajuste «Interlineado» (0–8 pt), guardado con cada instancia.
- El anillo exterior dividido de AirPods se alinea con el anillo de batería cerrado: se corrigen el ancho del hueco superior y la posición vertical en los anillos cuadrados (#457).

### Acciones rápidas

- «Limpiar teclado» ahora también bloquea las teclas de función F1–F12; encendido, reposo, reinicio y apagado siguen funcionando.
- Nueva opción «Bloquear también el trackpad y el ratón» (desactivada de forma predeterminada): durante la limpieza se ignoran clics, arrastres y desplazamientos para evitar toques accidentales.
- Para salir de la limpieza ahora hay que mantener pulsada Esc 3 segundos (soltar o pulsar otra tecla cancela) en lugar de ⌃⌥⇧⌘+Return; la indicación de salida permanece visible durante la limpieza.

### Ajustes

- «Abrir al iniciar sesión» ahora se mantiene sincronizado con el sistema: los elementos ya registrados o eliminados se dan por resueltos, el estado se relee al activar la app y tras un breve retraso se vuelve a comprobar automáticamente al cambiar el interruptor (#450).

## Correcciones

### Panel y barra de menús

- Al abrir el panel por primera vez ya no aparece el resumen pegado arriba con una gran zona vacía debajo; tras el despertar del sistema o el encendido tardío de una pantalla externa, la barra de menús y el panel repiten la actualización posterior al despertar (#459).
- Los anillos de CPU/GPU/memoria/SSD del panel muestran `--` hasta la primera muestra en lugar de un 0 % falso; las métricas ausentes reciben una lectura adicional 0,4 s después, así que abrir el panel ya no espera al siguiente ciclo.
- Corregido el chevrón de despliegue de Wi-Fi, que no se podía pulsar.
- La marca de verificación de los detalles de Wi-Fi se actualiza al instante tras cambiar de red (#460).
- Corregida la fila de versión del menú contextual, que podía plegarse en macOS 26 y posteriores.
- Se ha optimizado la posición de los indicadores superiores cuando el icono de la barra de menús mide menos de 26 pt.

### Monitorización

- Restaurado el muestreo de las principales apps con uso de GPU: ya no se limita por arquitectura de CPU, admite versiones de macOS que exponen el tiempo acumulado de GPU directamente en el nodo cliente y amplía el límite del intervalo de muestreo a 60 segundos.
