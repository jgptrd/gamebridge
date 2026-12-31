# GameBridge

<img src="docs/img/logo.png" alt="GameBridge" width="128" align="right">

**El puente de juegos de Windows para macOS.** Corre juegos de Windows en un Mac
con Apple Silicon construyendo una app nativa (`MiJuego.app`) con Wine (CrossOver
open source) y los traductores de gráficos DXMT / D3DMetal. Generalización de
[warframe-macos-wrapper](https://github.com/jgptrd/warframe-macos-wrapper):
donde aquel solo instalaba Warframe, este acepta cualquier juego. Las apps se
instalan en `~/Applications/GameBridge`.

> **No oficial.** Correr juegos por Wine no está soportado por sus publishers.
> Úsalo solo con juegos que te pertenecen (comprados o gratuitos de fuentes
> oficiales). Los juegos con anti-cheat de kernel (EasyAntiCheat, BattlEye,
> Vanguard) no funcionan bajo Wine.

## Requisitos

- Mac con Apple Silicon (M1 o posterior). Intel sin probar.
- macOS 14.6 o posterior.
- Rosetta 2: `softwareupdate --install-rosetta --agree-to-license`
- Espacio libre: el tamaño del juego más ~3 GB.

## La app

![GameBridge](docs/img/gamebridge-app.png)

Todo se hace desde **GameBridge.app**, sin terminal, en español o inglés según
el idioma del Mac:

- **Biblioteca** a la izquierda, con tus juegos, su tamaño y si están abiertos.
- **Ficha del juego** a la derecha: **Jugar**, gráficos (DXMT / D3DMetal / DXVK),
  contador de FPS, ícono, registro, runtime de VC++ y desinstalar a la Papelera.
- **Tu Mac ahora**: carga de CPU y GPU, memoria, ventilador y la temperatura de la
  última hora. Verde, naranja y rojo indican solo cuánto se calienta o se llena.
- **Control del ventilador**, en esa misma sección: **Auto** (decide macOS),
  **Rendimiento** (lo necesario para rondar los 80 °C), **Extremo** (siempre al máximo)
  y **Manual**, donde fijas la temperatura a mantener o la velocidad. macOS pide tu
  contraseña una vez por sesión y no se instala nada: al cerrar GameBridge, macOS vuelve
  a llevar el ventilador. Nunca sale del rango del fabricante y, con una velocidad fija,
  acelera solo si el Mac llega a 95 °C. No lo uses a la vez que otra app de ventiladores.
  Probado en un Mac mini M4.
- **Contador sobre el juego**, con los datos que elijas: FPS, tiempo por
  fotograma, uso de CPU y GPU, memoria, temperaturas, ventilador y consumo. Sale
  al abrir el juego desde GameBridge, que debe seguir abierto, y va en la posición
  y tamaño que prefieras; **Elegir datos…** muestra una vista previa. Sustituye al contador de macOS (Metal HUD), que solo
  aparece si abres el juego desde Finder o el Dock. Los FPS son los fotogramas que
  llegan a la pantalla, así que no pasan de los Hz del monitor.
- **Internet permitido o bloqueado**: se elige por juego y la app lo recuerda. El
  bloqueo actúa al abrir el juego desde GameBridge (macOS pide tu contraseña); si
  lo abres desde Finder o el Dock, tendrá internet.
- **Red**: muestra lo que hay puesto en este momento: si el juego abierto tiene
  internet, si el firewall de macOS tiene una regla para las conexiones entrantes y
  si las reglas de bloqueo están activas, con el botón para ponerlas o quitarlas.
- **Comandos**: todo lo que se puede hacer desde la terminal, agrupado por problema
  (no abre, va lento, internet…) y ya rellenado con el juego que elijas, su `.exe` y
  tus archivos. Un clic copia el comando con la ruta completa, listo para pegar.
- **Añadir juego**: arrastra o elige un instalador (`.exe`/`.msi`) o la carpeta de
  un juego portable. El progreso se ve por pasos y el ícono sale del `.exe`.

**Para usarla:** descarga `GameBridge.app.zip` del
[último release](https://github.com/jgptrd/gamebridge/releases/latest),
descomprímelo y abre la app (la primera vez: clic derecho → **Abrir**, por
Gatekeeper). O constrúyela tú mismo con `./app/build-app.sh` (necesita las
Command Line Tools de Apple). También existe **`Setup GameBridge.command`**:
el mismo asistente de instalación pero con diálogos nativos, sin compilar nada.

## Desde la terminal (opcional)

![La sección Comandos](docs/img/gamebridge-comandos.png)

Todo lo de la app también está disponible como comandos, para scripts o usuarios
avanzados. La sección **Comandos** de la app te los da ya escritos para cada juego;
los de aquí se ejecutan desde la carpeta del repositorio. Dos modos según lo que tengas:

**1. Juego ya instalado** (una carpeta "portable" con el `.exe` y sus datos,
por ejemplo copiada de un PC con Windows):

```bash
./install.sh --name "Mi Juego" --game-dir ~/ruta/al/juego --exe MiJuego.exe
```

Si omites `--exe`, el script intenta detectar el ejecutable del juego (ignora
`UnityCrashHandler`, redistributables, etc.).

**2. Instalador** (`.exe` o `.msi`, por ejemplo un instalador offline de GOG o
`SteamSetup.exe` para luego bajar tus juegos de Steam):

```bash
./install.sh --name "Mi Juego" --installer ~/Downloads/setup_mi_juego.exe
```

El instalador se ejecuta con su interfaz dentro del wrapper; haz clic como en
Windows. Al terminar, el script detecta el `.exe` instalado (o fíjalo con
`tools/set-exe.sh`).

Opciones útiles (`./install.sh --help` las lista todas):

| Opción | Para qué |
|---|---|
| `--renderer d3dmetal` | D3DMetal de Apple (DirectX 11/12) en vez de DXMT |
| `--renderer dxvk` | DXVK (DirectX 8/9/10 → Vulkan), para juegos viejos |
| `--sandbox` | Quita la unidad `Z:` — el juego no ve los archivos del Mac |
| `--hud` | Contador de FPS (Metal HUD) |
| `--args "-windowed"` | Argumentos de línea de comandos para el juego |
| `--skip-install` | Solo construye el wrapper vacío |

## Herramientas

```bash
tools/status.sh   --name "Mi Juego"              # motor, backend, exe, tamaño, logs
tools/renderer.sh --name "Mi Juego" d3dmetal     # cambiar backend (dxmt | d3dmetal | dxvk)
tools/hud.sh      --name "Mi Juego" on           # contador de FPS
tools/set-exe.sh  --name "Mi Juego"              # listar/cambiar el .exe que corre la app
tools/icon.sh     --name "Mi Juego" from-exe     # ícono desde el .exe (o pásale una imagen)
tools/firewall.sh --name "Mi Juego" allow        # regla permanente del firewall (sin más diálogos)
tools/firewall.sh --name "Mi Juego" ask          # quitar esa regla (macOS volverá a preguntar)
tools/firewall.sh --name "Mi Juego" status       # qué reglas hay puestas
tools/firewall.sh --name "Mi Juego" offline      # lanzar el juego SIN acceso a internet
tools/firewall.sh online                         # quitar el bloqueo (o reinicia el Mac)
tools/perf.sh     --name "Mi Juego"              # CPU/RAM del juego en vivo (--log guarda historial)
tools/game-log.sh --name "Mi Juego" show         # logs del propio juego (list | show | follow)
tools/vcredist.sh --name "Mi Juego"              # instalar el runtime VC++ oficial de Microsoft
tools/wine-cmd.sh --name "Mi Juego" winecfg      # correr winecfg/regedit/etc. en el prefix
./uninstall.sh    --name "Mi Juego"              # a la Papelera (--delete para borrar)
```

## Consejos

- **Juegos Unreal Engine**: se detectan solos. El instalador apunta la app al
  ejecutable real (`...-Shipping.exe`) — el lanzador pequeño de la raíz falla
  su verificación de VC++ bajo Wine aunque todo esté instalado — e instala el
  runtime de VC++ desde el enlace oficial de Microsoft automáticamente.

- **Pantalla completa exclusiva** suele fallar con DXMT; usa ventana o
  borderless en las opciones del propio juego.
- **DXMT** (default) hace stutter las primeras partidas mientras compila
  shaders; después los cachea. **D3DMetal** con DirectX 12 igual.
- macOS pregunta si el juego puede "aceptar conexiones entrantes" (otros
  equipos conectándose al tuyo). El instalador añade una regla permanente del firewall
  (pide tu contraseña una vez); si la saltaste, `tools/firewall.sh allow`.
- **Internet bloqueado**: `tools/firewall.sh offline --name "Mi Juego"` lanza
  el juego con el acceso a internet bloqueado (entrada y salida). macOS no
  puede bloquear la salida por app, así que se usa el packet filter (PF): un
  grupo dedicado (`_gamebridge_offline`), reglas que descartan su tráfico, y
  el juego lanzado bajo ese grupo. Pide tu contraseña al lanzar. Nada es
  permanente: las reglas duran hasta `tools/firewall.sh online` o un reinicio,
  solo afectan a lo lanzado con `offline`, y abrir la app normal desde Finder
  sigue teniendo internet. Si el bloqueo no alcanza al juego, el script lo
  cierra. `tools/firewall.sh test` comprueba el bloqueo con curl, sin lanzar
  ningún juego.
- Si el juego no abre, mira el log que indica `tools/status.sh` y prueba
  `tools/vcredist.sh` (falta de VC++ runtime es la causa más común) o cambia
  de renderer.
- Los datos del juego viven **dentro** de la app
  (`Contents/SharedSupport/prefix/drive_c/Games/...`). Los limpiadores no
  deben tocarlos; si usas [Mole](https://mole.fit), el instalador añade las
  exclusiones solo.

## Seguridad

- El template de Sikarugir y el motor Wine se descargan de sus releases
  oficiales en GitHub, con versión fijada y checksum SHA-256 verificado.
- Este proyecto no redistribuye nada de terceros: solo scripts.
- Ejecuta únicamente juegos e instaladores de origen confiable: bajo Wine un
  `.exe` tiene acceso a tus archivos del Mac (la unidad `Z:`). `--sandbox` lo
  limita, pero no sustituye el criterio sobre qué ejecutas.

## Créditos

Basado en el trabajo de [Sikarugir](https://github.com/Sikarugir-App) (Gcenx y
colaboradores), [CodeWeavers](https://www.codeweavers.com/) y el proyecto
[Wine](https://www.winehq.org/), [DXMT](https://github.com/3Shain/dxmt) de
3Shain, D3DMetal de Apple (Game Porting Toolkit) y MoltenVK de Khronos Group.
Scripts bajo licencia MIT ([LICENSE](LICENSE)); los componentes de terceros se
descargan de sus autores al instalar. Escrito con ayuda de
[Claude Code](https://claude.com/claude-code).
