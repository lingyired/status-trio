# Versión %VERSION% (Compilación %BUILD%)

## Novedades y mejoras

### Iconos y anillos

- Se añadió el porcentaje de presión de memoria, que puede usarse como fuente de datos del marcador superior, el arco superior, el indicador inferior y «Monitorización del sistema → Visualización en el anillo».
- Los anillos de AirPods pueden usar colores distintos para el auricular izquierdo, el derecho y la disposición de un solo arco; la página de AirPods ahora muestra avisos sobre el permiso de Bluetooth y «Mostrar batería de dispositivos Bluetooth».
- «Cargando» y «Conectado (sin cargar)» ahora tienen colores de estado separados y se pueden configurar por separado; las configuraciones existentes conservan automáticamente su color de carga anterior.

### Monitorización del sistema y panel de estado

- Los intervalos de actualización de la monitorización de hardware ahora se pueden configurar por métrica: uso de CPU, uso de GPU, memoria, red, temperatura y E/S de disco. La lista de apps de alto uso tiene su propio intervalo. El panel lee los últimos valores al ritmo configurado mientras los iconos siguen en tiempo real; el antiguo intervalo único se migra automáticamente.
- La lista de consumo de energía de apps de la página de batería ha mejorado: ahora estima la energía usando CPU y GPU, lo que hace más preciso el cálculo, y la ventana de estadísticas ahora es el último minuto.
- El ranking conserva las 10 apps principales, muestra 5 de forma predeterminada y se puede expandir o contraer recordando el estado; con la monitorización en segundo plano activada, el intervalo de muestreo puede bajar hasta 5 segundos (la página sigue actualizándose cada 5 segundos mientras está abierta).
- Las filas de batería de dispositivos Bluetooth ahora muestran un rayo de carga junto al porcentaje (por separado para AirPods izquierdo, derecho y estuche).
- El diagrama de flujo de energía ahora muestra el aporte de la batería por vatios cuando el adaptador no puede suministrar suficiente energía y la batería se descarga al mismo tiempo; la etiqueta «Potencia del sistema» del panel de estado pasa a ser «Potencia total del equipo».

## Correcciones

- La comprobación automática de actualizaciones ya no muestra un aviso ni roba el foco cuando otra app está en pantalla completa (por ejemplo, un juego); se pospone y se reintenta una vez al salir de pantalla completa. Las comprobaciones manuales no se ven afectadas.
- Se corrigió el recorte de la primera línea (número de versión) y la flecha de desplazamiento en el menú contextual de la barra de estado en macOS 15; el menú ahora se ancla debajo del icono de estado.
- Se corrigió que el modo de alto consumo se limitara por error a macOS 26.4; ahora se determina por Apple Silicon y la capacidad de `pmset`, usando el comando correspondiente en macOS 26 y versiones anteriores.
- Con el sistema silenciado, el número de volumen y el arco en la parte superior del anillo de hardware ahora muestran 0 en lugar del porcentaje anterior al silencio.
- Se corrigió que la batería de AirPods volviera a la del Mac o se quedara en el marcador de carga tras unos 60 segundos al elegir AirPods como fuente del arco superior.
- Se corrigió que el desplazamiento horizontal del trackpad en el panel se viera afectado por el «desplazamiento natural»; ahora queda fijo: a la derecha aumenta, a la izquierda disminuye.
- Se corrigió que la IP local de Wi-Fi se ocultara también sin permiso de ubicación; ahora sigue mostrándose (Conectado · IP) y solo el nombre de la Wi-Fi requiere el permiso.
- Se corrigió que las páginas de detalles de hardware se abrieran en blanco y que los datos de disco/memoria esperaran a la siguiente actualización; ahora se restaura una caché de los últimos 5 minutos y los datos de disco/memoria aparecen de inmediato.
- Se corrigió que el selector de color de los anillos de AirPods no mostrara el color efectivo actual.
- Se corrigió un falso error DS-R4 en Macs que nunca habían activado «Mantener despierto con la tapa cerrada»; el interruptor ahora muestra el estado inicial correcto y funciona al primer clic.
