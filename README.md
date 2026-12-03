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

## Cambios 0.82.0
- Perfiles de Chromium: se resuelve el rótulo exacto de la ventana aunque dos perfiles compartan nombre; si alguno de los posibles está bloqueado, no se actúa.
- Navegadores: árbol, captura, clic y referencias se limitan a la ventana activa revisada.
- `app_read`: texto completo por tramos; `app_tree` marca lo recortado.
- Diálogo de permiso: 90 s, con sonido; «sin respuesta» se distingue de «negado».
- Traer apps al frente con respaldo; captura de ventanas fuera del escritorio actual; salto de línea como mayús+retorno.

## Detalle (versión 0.82.0)

- Compilar e instalar: `./build.sh install`
- Prueba del navegador (servir una página sintética en 127.0.0.1): `aethryon-driver selftest http://127.0.0.1:PUERTO/`
- Registro en Hermes: `mcp_servers.aeth` en `~/.hermes/config.yaml`; skill en `~/.hermes/skills/software-development/aethryon-driver/`
- Datos: `~/Library/Application Support/AethryonDriver/` (socket, audit.log, perfil de Chrome)
- Quitar: `hermes mcp remove aeth`, borrar la app, el enlace `~/.local/bin/aethryon-driver`, la skill y la carpeta de datos.

## Permitir siempre
El diálogo ofrece sesión, una vez o siempre. "Siempre" queda en `siempre.json` (por agente, nivel y app o sitio) y se revoca en el menú del ícono. El nombre del agente lo declara el propio agente; quien tenga terminal puede editar el archivo.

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

## Menú
Pausar o reanudar, abrir los permisos de macOS, interruptor de envío entre agentes (por rutas origen→destino, todas apagadas al inicio), control del navegador del driver y permisos permanentes con bote de basura.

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
