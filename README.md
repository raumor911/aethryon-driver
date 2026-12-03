# Aethryon Driver

Driver de *computer use* para agentes (MCP) en macOS: apps, navegadores, Office local, archivos de iCloud y Descargas, y mensajes entre agentes. Cada acceso lo aprueba la persona usuaria.

## Requisitos
- macOS 14 o posterior (probado en macOS 26, Apple silicon) y Command Line Tools de Xcode.
- Para conservar los permisos de macOS entre compilaciones: `./crear-certificado.sh` y luego `./build.sh install`.
- Conceder Accesibilidad y Grabación de pantalla a la app.

## Conectar un agente
Comando MCP (stdio): `~/.local/bin/aethryon-driver mcp`.

## Estado
Experimental. Probado a mano en un solo equipo; varias funciones del menú y de navegadores no tienen prueba de uso real. Las barreras reducen riesgos, no los eliminan: úsalo bajo tu responsabilidad. Sin licencia publicada: todos los derechos reservados.

## Cambios 0.95.0
- **Aplicaciones** (Ajustes y panel de la barra de menú): las apps abiertas, además de los navegadores, con ícono, ventanas y reglas.
- Por app, para todos los agentes: «Pregunta antes» (como hasta ahora), «Solo ver» o «Cerrada». En el panel, un interruptor la abre o la cierra.
- Desglose por agente: «Según la app», «Ver siempre», «Controlar siempre» o «Bloqueado». «Siempre» desde Ajustes pide confirmación (Cancelar es la opción por defecto) y solo se ofrece a agentes conectados e identificados por macOS.
- Una restricción pesa más que cualquier permiso anterior, y vale también para Office y para los mensajes entre agentes.
- Las apps bloqueadas por política aparecen listadas y no se pueden abrir desde aquí.
- `aethryon-driver layout CARPETA` dibuja estas vistas con datos de muestra, sin capturar la pantalla.
- **Límites:** los permisos son por app y por agente, no por ventana (el desglose solo las lista). La regla solo cubre lo que pasa por Aethryon: un agente con terminal u otro controlador propio no queda limitado. El bloqueo por agente usa el nombre que declara el cliente; si se renombra, vuelve a pasar por el diálogo. Las apps que solo viven en la barra de menú no se listan. Las reglas se guardan en preferencias locales, que otro programa de la misma cuenta podría modificar.

## Cambios 0.94.0
- **Búsqueda en pantalla** (`query`): sin acentos ni mayúsculas; primero lo que tiene todas las palabras, luego alguna y, si nada, el esquema de la ventana. Nunca vuelve vacía sin ayuda.
- **«Te falta un paso» ya no es error**: se responde `NO SE EJECUTÓ · necesita_accion` con motivo y siguiente paso; solo es error al repetirse 3 veces igual, ante una negativa o ante una falla. Evita que el cliente pause el servidor.
- **Registro** con clase, motivo, duración, espera y búsqueda (sin correos ni parámetros de direcciones).
- **«Permitir siempre» ligado a la aplicación** que macOS identifica (firma y, en intérpretes, lo que ejecutan). Los permisos permanentes anteriores dejan de valer: hay que volver a darlos una vez. Sin identidad verificable, la opción no aparece.
- **Bloqueos** ampliados a más chats y consolas de modelos, con subdominios; atajos bloqueados en cualquier orden; se rechazan `javascript:` y `data:` aunque se escriban en dos pasos; más terminales, Atlas y apps instaladas desde Chrome.
- `status` y `work` responden aunque haya un diálogo abierto; las demás avisan `ocupado_por_permiso`.
- El puente se renueva solo tras actualizar la app.
- **Prueba guiada** en Ajustes > Diagnóstico: recorre perfil, búsqueda, lectura y desplazamiento en tu navegador con una página local.

## Cambios 0.93.0
- La instalación ya no espera por las marcas de Claude Code (reiniciar el driver no interrumpe sus conversaciones); sí por solicitudes y tareas de agentes conectados.
- Cada conversación de Claude Code muestra además el nombre de su carpeta de proyecto (los ganchos envían solo el nombre, no la ruta).
- «Quién usa Aethryon» muestra cada agente y la aplicación desde la que corre (con su ícono): Claude, VS Code, ChatGPT, Hermes, Terminal y otras. También en diálogos, registros y distintivos.

## Cambios 0.92.0
- Desplazamiento (`app_scroll`, `browser_scroll`) y lectura de la página completa (`app_read` sin `ref`, `browser_read`); `app_tree` admite `offset` y con `query` recorre páginas más largas.
- `status` lista las herramientas, para detectar conversaciones con una lista antigua.
- Ajustes > Agentes detecta los agentes y modelos instalados, muestra si están configurados o conectados y permite conectarlos (con confirmación y respaldo) o copiar su configuración.
- Las apps de LM Studio, Ollama, Perplexity, Jan, Windsurf, Zed y Goose tampoco se pueden controlar desde el driver.
- Panel: los navegadores se ven compactos (una línea con los colores de los perfiles permitidos); «Cambiar acceso» los despliega.
- «Quién usa Aethryon»: agentes trabajando y conectados, con opción de detenerlos.

## Cambios 0.91.0
- El Mac no se suspende mientras haya una tarea abierta (con corriente; con batería solo si lo activas, hasta 20 %). No cambia ajustes de macOS y la pantalla puede apagarse y bloquearse.
- Tarea larga: `work` con `hours` (máximo 8) pide aprobación; durante ella los permisos de sesión no caducan y la tarea no se da por perdida por silencio.
- Con la pantalla apagada no se anima el ícono ni se releen ventanas.

## Cambios 0.90.0
- Cristal líquido nativo de macOS 26: panel, diálogos, aviso, distintivos, botones, interruptores, selectores y barra lateral. En versiones anteriores usa materiales translúcidos.
- Interruptores y selección siguen tu color de acento; la identidad queda en la acción principal, el dorado y los titulares.
- `preview` muestra las pantallas sobre un fondo de ejemplo y las captura (necesita Grabación de pantalla); `AETH_CLARO=1` para modo claro.

## Cambios 0.89.2
- Aviso propio de solicitud pendiente: se queda mientras esperas (mínimo 15 s si vence). La notificación de macOS pasa al Centro de notificaciones sin banner.
- Los diálogos aparecen en la pantalla del puntero e ignoran respuestas durante el primer segundo.
- La autoprueba ya no escribe en los registros.

## Cambios 0.89.1
- Sección **Registros** en Ajustes (también desde el panel y el clic derecho): actividad reciente con filtro de problemas y por agente, y archivos por aplicación.

## Cambios 0.89.0
- Ventana de Ajustes: General, Navegadores (nombre, color y acceso en una fila; sitios), Distintivos, Agentes, Permisos y Diagnóstico. Sustituye al menú largo; el clic derecho deja un menú corto.
- Distintivos con desenfoque: cuándo, esquina y tamaño configurables; borde dorado solo en uso; transiciones.
- Respeta «Reducir movimiento» y «Reducir transparencia». Diálogo de mensajes entre agentes con el mismo diseño.
- Menos CPU al animar el ícono (cuadros reutilizados) y en la lectura de perfiles.
- `aethryon-driver preview DIR` muestra las pantallas con datos de ejemplo.

## Cambios 0.88.0
- Panel desde la barra de menú (clic): estado, pausa, agentes con «Detener», perfiles con acceso y etiqueta. Clic derecho: menú completo.
- Diálogo de permiso nuevo: Enter y Esc niegan; «Permitir siempre» pide confirmación; aparece también sobre pantalla completa.

## Cambios 0.87.0
- Etiquetas con nombre y color por perfil, y distintivo sobre cada ventana (borde dorado mientras un agente la usa).
- Abrir al iniciar sesión, aviso de permiso pendiente, instalación que espera a los agentes, diagnóstico y ganchos de Claude Code (`aethryon-driver hook`).
- Las páginas internas y paneles de extensión ya no detienen: se ocultan. Direcciones sin esquema se completan con https.

## Cambios 0.86.0
- Referencias estables entre lecturas.
- Se leen marcos `blob:` y `about:` de editores (p. ej. WordPress); los de sitios bloqueados no.
- El puente avisa `tools/list_changed` al reconectar.

## Cambios 0.85.0
- Ventanas de navegador en cualquier escritorio o en pantalla completa, sin traerlas al frente: `user_browsers` las lista con su perfil y `window=` las elige. Usa dos funciones privadas de macOS para enumerarlas.

## Cambios 0.84.0
- Ventanas de Chromium sin título: el perfil se lee del botón de la barra de herramientas.
- `user_browser_find`: busca un sitio en todas las ventanas y pestañas de perfiles permitidos y lo deja al frente.

## Cambios 0.83.0
- Herramienta `work` (start/end): el ícono respira mientras el agente declara estar trabajando, aunque no envíe solicitudes. Se cierra al desconectarse, pausar, desde el menú o tras 15 min sin ninguna solicitud. Depende de que el agente la llame.

## Cambios 0.82.1
- El resplandor dorado sigue 30 s después de la última solicitud, para cubrir las pausas del agente; se apaga al pausar.

## Cambios 0.82.0
- Perfiles de Chromium: se resuelve el rótulo exacto de la ventana aunque dos perfiles compartan nombre; si alguno de los posibles está bloqueado, no se actúa.
- Navegadores: árbol, captura, clic y referencias se limitan a la ventana activa revisada.
- `app_read`: texto completo por tramos; `app_tree` marca lo recortado.
- Diálogo de permiso: 90 s, con sonido; «sin respuesta» se distingue de «negado».
- Traer apps al frente con respaldo; captura de ventanas fuera del escritorio actual; salto de línea como mayús+retorno.

## Detalle (histórico; los controles que menciona como «menú» están hoy en Ajustes)

- Compilar e instalar: `./build.sh install`
- Prueba del navegador (servir una página sintética en 127.0.0.1): `aethryon-driver selftest http://127.0.0.1:PUERTO/`
- Registro en Hermes: `mcp_servers.aeth` en `~/.hermes/config.yaml`; skill en `~/.hermes/skills/software-development/aethryon-driver/`
- Datos: `~/Library/Application Support/AethryonDriver/` (socket, audit.log, perfil de Chrome)
- Quitar: `hermes mcp remove aeth`, borrar la app, el enlace `~/.local/bin/aethryon-driver`, la skill y la carpeta de datos.

## Permitir siempre
El diálogo ofrece sesión, una vez o siempre. "Siempre" queda en `siempre.json` (por agente, nivel, app o sitio y la aplicación que macOS identificó al otro lado de la conexión) y se revoca en Ajustes > Permisos. El nombre lo declara el propio agente, pero ya no basta. Límite: quien pueda alterar el cliente o sus scripts, o editar el archivo, puede saltarlo.

## Tu Chrome con sesiones abiertas
`app_*` sobre `com.google.Chrome` pide permiso por sitio, leído de la ventana activa. Un atajo o la barra de direcciones pueden cambiar de sitio; la siguiente acción vuelve a comprobarlo.

## Office en local
`office_read`, `word_write`, `excel_write`, `ppt_create`, `office_export_pdf` usan las apps instaladas. Permiso por carpeta; macOS pide además Automatización la primera vez y Office puede pedir acceso al archivo. No sobrescribe archivos al crear, respalda antes de modificar y no admite macros.

## iCloud y Descargas
`files_list`, `files_search`, `files_read` sobre `descargas`, `icloud` (iCloud Drive) y `obsidian`. Solo lectura, permiso por raíz, sin ocultos ni salidas por enlaces, texto y PDF; Office se lee con `office_read`. El filtro de credenciales es solo por nombre.

## Mensajes entre agentes
`agent_check` y `agent_send` (claude, gpt, gemini, hermes; apps de escritorio; vscode-claude y vscode-codex en VS Code, solo borrador). Aprobación por mensaje, sin "siempre"; marca de origen puesta por el driver; Claude solo borrador; 20 por hora. Las apps de agentes siguen bloqueadas para app_*. No se leen respuestas. La caja de mensaje se localiza por heurística y puede fallar si la app cambia.

## VS Code
Se puede abrir y ver (con permiso), nunca controlar: tiene terminal y paneles de agentes. Para dejar texto, `agent_send`.

## Menú y ajustes
Clic en el ícono: panel (estado, pausa, agentes con «Detener», perfiles). Clic derecho: pausar, Ajustes, Diagnóstico y Salir. La configuración completa está en la ventana de Ajustes.

## Acceso a navegadores
Menú → Navegadores: lista los abiertos y los dominios de sus pestañas (Chrome y Safari, vía Automatización). Desmarcar un navegador o un sitio lo bloquea a todos los agentes. El bloqueo por sitio aplica a tu Chrome (ventana activa) y al navegador del driver; leer tu Chrome puede mostrar títulos de otras pestañas.

## Actividad
El ícono respira en dorado mientras atiende solicitudes (fijo si macOS pide reducir movimiento). El menú muestra solicitudes en curso y en espera, conexiones, y CPU y RAM del driver, los puentes y su navegador. No incluye el consumo de tus navegadores ni de Office. Las herramientas se ejecutan de una en una.

## VS Code como agente
Registrado en Claude Code (`claude mcp add --scope user aeth`), Codex (`~/.codex/config.toml`) y VS Code (`User/mcp.json`). En el árbol de envío, VS Code es destino (vscode-claude, vscode-codex) y origen (chat propio de VS Code). Claude Code y Codex dentro de VS Code cuentan como Claude y GPT.

## Registros
`audit.log` general y `logs/<aplicación - cliente>.log` por aplicación conectada (desde 0.81.0). Menú → Registros.

## Límites conocidos
- Sin el certificado local (firma ad-hoc), cada recompilación obliga a volver a conceder Accesibilidad y Grabación de pantalla.
- La política protege lo que pasa por este driver. Un agente con terminal u otro driver (Cua) tiene otras vías.
- Los diálogos solo se responden en el Mac; no hay aprobación remota.
- Chrome: sin descargas ni subida de archivos; iframes y shadow DOM no se recorren.
- app_* actúa sobre la ventana principal visible del escritorio actual y trae la app al frente para teclear o clicar por coordenadas.
