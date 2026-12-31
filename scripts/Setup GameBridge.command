#!/bin/bash
# Friendly setup: double-click this file in Finder and answer a few questions
# in normal macOS dialogs; it then runs ./install.sh in this Terminal window.
# Works for almost any Windows game or app: pick an installer (.exe/.msi) or
# the folder of an already-installed game. Speaks Spanish when the Mac is set
# to Spanish, English otherwise.
set -euo pipefail
cd "$(dirname "$0")"

ES=0
case "$(defaults read -g AppleLocale 2>/dev/null || echo en)" in es*) ES=1 ;; esac
t() { if [ "$ES" = 1 ]; then printf '%s' "$1"; else printf '%s' "$2"; fi; }

# Ask with an AppleScript dialog; prints the result, or fails if the user cancels.
dlg() { osascript -e "$1" 2>/dev/null; }
bye() { echo; echo "$(t 'Instalación cancelada. No se cambió nada.' 'Setup cancelled. Nothing was changed.')"; exit 0; }

TITLE=$(t 'GameBridge — Juegos de Windows en macOS' 'GameBridge — Windows games on macOS')

# 1. Welcome
dlg "display dialog \"$(t \
  'Este asistente crea una app de Mac que corre un juego o programa de Windows con Wine.\n\nPuedes partir de:\n• un instalador (.exe o .msi), o\n• la carpeta de un juego ya instalado (portable)\n\nSolo para Macs Apple Silicon (M1 o más nuevo). Usa únicamente software de origen confiable y que te pertenezca.' \
  'This assistant builds a Mac app that runs a Windows game or program with Wine.\n\nYou can start from:\n• an installer (.exe or .msi), or\n• the folder of an already-installed (portable) game\n\nApple Silicon Macs only (M1 or newer). Only use software you own, from sources you trust.')\" \
  with title \"$TITLE\" buttons {\"$(t 'Cancelar' 'Cancel')\", \"$(t 'Continuar' 'Continue')\"} \
  default button 2 with icon note" >/dev/null || bye

# 2. Installer or existing folder
BTN=$(dlg "button returned of (display dialog \"$(t \
  '¿De dónde partimos?\n\n• Instalador: un .exe o .msi que se ejecuta y se le da clic como en Windows.\n• Carpeta: un juego ya instalado que se copia tal cual.' \
  'What are we starting from?\n\n• Installer: a .exe or .msi that runs and you click through like on Windows.\n• Folder: an already-installed game, copied as is.')\" \
  with title \"$TITLE\" buttons {\"$(t 'Cancelar' 'Cancel')\", \"$(t 'Instalador' 'Installer')\", \"$(t 'Carpeta de juego' 'Game folder')\"} \
  default button 3)") || bye

MODE=folder
[ "$BTN" = "$(t 'Instalador' 'Installer')" ] && MODE=installer

INSTALLER=""
GAME_DIR=""
DEFAULT_NAME=""
if [ "$MODE" = "installer" ]; then
  INSTALLER=$(dlg "POSIX path of (choose file with prompt \"$(t \
    'Elige el instalador (.exe o .msi)' 'Pick the installer (.exe or .msi)')\" \
    default location (path to downloads folder))") || bye
  case "$INSTALLER" in
    *.exe|*.EXE|*.msi|*.MSI) ;;
    *) dlg "display dialog \"$(t \
         'Ese archivo no es un instalador de Windows (.exe o .msi).' \
         'That file is not a Windows installer (.exe or .msi).')\" \
         with title \"$TITLE\" buttons {\"OK\"} default button 1 with icon stop" >/dev/null || true
       bye ;;
  esac
  DEFAULT_NAME=$(basename "$INSTALLER")
  DEFAULT_NAME=${DEFAULT_NAME%.*}
else
  GAME_DIR=$(dlg "POSIX path of (choose folder with prompt \"$(t \
    'Elige la carpeta del juego (donde está su .exe)' \
    'Pick the game folder (where its .exe lives)')\" \
    default location (path to downloads folder))") || bye
  GAME_DIR=${GAME_DIR%/}
  DEFAULT_NAME=$(basename "$GAME_DIR")
fi
DEFAULT_NAME=${DEFAULT_NAME//[_]/ }

# 3. App name
NAME=$(dlg "text returned of (display dialog \"$(t \
  '¿Cómo se llamará la app?' 'What should the app be called?')\" \
  default answer \"$DEFAULT_NAME\" with title \"$TITLE\" \
  buttons {\"$(t 'Cancelar' 'Cancel')\", \"OK\"} default button 2)") || bye
NAME=${NAME//\//-}; [ -n "$NAME" ] || NAME="$DEFAULT_NAME"

# 4. Graphics backend
BTN=$(dlg "button returned of (display dialog \"$(t \
  '¿Qué gráficos usar?\n\n• DXMT: el más rápido para juegos DirectX 11 (Unity y la mayoría).\n• D3DMetal: el traductor de Apple, DirectX 11 y 12 (mejor para Unreal Engine y juegos DX12).\n\nSe puede cambiar después con tools/renderer.sh.' \
  'Which graphics backend?\n\n• DXMT: the fastest for DirectX 11 games (Unity and most others).\n• D3DMetal: the Apple translator, DirectX 11 and 12 (best for Unreal Engine and DX12 games).\n\nYou can switch later with tools/renderer.sh.')\" \
  with title \"$TITLE\" buttons {\"$(t 'Cancelar' 'Cancel')\", \"D3DMetal\", \"DXMT\"} \
  default button 3)") || bye
RENDERER=dxmt; case "$BTN" in D3DMetal) RENDERER=d3dmetal ;; esac

# 5. FPS counter
BTN=$(dlg "button returned of (display dialog \"$(t \
  '¿Mostrar el contador de FPS (Metal HUD) dentro del juego?\n\nSe puede cambiar después con tools/hud.sh.' \
  'Show the FPS counter (Metal HUD) in the game?\n\nYou can change this later with tools/hud.sh.')\" \
  with title \"$TITLE\" buttons {\"$(t 'Cancelar' 'Cancel')\", \"$(t 'Mostrar' 'Show')\", \"$(t 'Ocultar' 'Hide')\"} \
  default button 3)") || bye
HUD_FLAG=""; [ "$BTN" = "$(t 'Mostrar' 'Show')" ] && HUD_FLAG="--hud"
HUD_LABEL="$BTN"

# 6. Sandbox (hide the Mac's files from the game)
BTN=$(dlg "button returned of (display dialog \"$(t \
  '¿Aislar el juego de tus archivos del Mac?\n\nQuita la unidad Z: para que el juego solo vea su propio disco C:. Recomendado; algunos programas que abren archivos tuyos la necesitan.' \
  'Isolate the game from your Mac files?\n\nRemoves the Z: drive so the game only sees its own C: drive. Recommended; some programs that open your own files need it.')\" \
  with title \"$TITLE\" buttons {\"$(t 'Cancelar' 'Cancel')\", \"$(t 'No aislar' 'Keep Z:')\", \"$(t 'Aislar' 'Isolate')\"} \
  default button 3)") || bye
SANDBOX_FLAG=""; [ "$BTN" = "$(t 'Aislar' 'Isolate')" ] && SANDBOX_FLAG="--sandbox"
SANDBOX_LABEL="$BTN"

# 7. Confirm and run
SRC_LABEL="$(t 'Carpeta' 'Folder'): $(basename "${GAME_DIR:-/}")"
[ "$MODE" = "installer" ] && SRC_LABEL="$(t 'Instalador' 'Installer'): $(basename "$INSTALLER")"
EXTRA_NOTE="$(t 'La copia puede tardar según el tamaño del juego.' 'The copy can take a while depending on the game size.')"
[ "$MODE" = "installer" ] && EXTRA_NOTE="$(t \
  'Se abrirán las ventanas del instalador: dale clic como en Windows y ciérralo al terminar.' \
  'The installer windows will open: click through like on Windows and close it when it finishes.')"
dlg "display dialog \"$(t 'Listo para instalar:' 'Ready to install:')\n\n\
$(t 'Nombre' 'Name'): $NAME.app\n\
$(t 'Gráficos' 'Graphics'): $RENDERER\n\
FPS: $HUD_LABEL\n\
$(t 'Aislamiento' 'Isolation'): $SANDBOX_LABEL\n\
$SRC_LABEL\n\n$EXTRA_NOTE\" \
  with title \"$TITLE\" buttons {\"$(t 'Cancelar' 'Cancel')\", \"$(t 'Instalar' 'Install')\"} \
  default button 2 with icon caution" >/dev/null || bye

# shellcheck disable=SC2086  # HUD_FLAG/SANDBOX_FLAG are optional flags
if [ "$MODE" = "installer" ]; then
  ./install.sh --yes --name "$NAME" --renderer "$RENDERER" --installer "$INSTALLER" $HUD_FLAG $SANDBOX_FLAG
else
  ./install.sh --yes --name "$NAME" --renderer "$RENDERER" --game-dir "$GAME_DIR" $HUD_FLAG $SANDBOX_FLAG
fi

dlg "display dialog \"$(t \
  'Instalación terminada. Abre la app desde Finder → tu carpeta de usuario → Applications → GameBridge.' \
  'Setup finished. Open the app from Finder → your home folder → Applications → GameBridge.')\" \
  with title \"$TITLE\" buttons {\"OK\"} default button 1 with icon note" >/dev/null || true
