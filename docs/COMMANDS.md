# GameBridge from the terminal

[← Back to the README](../README.md)

You don't need any of this to play. The app's **Commands** page has the same commands already
filled in for the game you choose; one click copies them.

![The Commands page](img/gamebridge-commands.png)

The ones below run from the repository's `scripts` folder:

```bash
git clone https://github.com/jgptrd/gamebridge.git
cd gamebridge/scripts
```

## Add a game

**With an installer** (`.exe` or `.msi`). It opens in its own window; click through it as you
would on Windows:

```bash
./install.sh --name "My Game" --installer ~/Downloads/setup_my_game.exe
```

**From a folder** with the game already installed, for example copied from a PC:

```bash
./install.sh --name "My Game" --game-dir ~/path/to/game --exe MyGame.exe
```

Without `--exe`, the script looks for the game's program itself.

| Option | What it does |
|---|---|
| `--renderer d3dmetal` | Apple's D3DMetal (DirectX 11 and 12) instead of DXMT |
| `--renderer dxvk` | DXVK, when the others fail |
| `--sandbox` | Removes the `Z:` drive, so the game does not see the Mac's files |
| `--hud` | Shows macOS's FPS counter |
| `--args "-windowed"` | Command-line arguments for the game |
| `--skip-install` | Only builds the empty app |

`./install.sh --help` lists them all. **`Setup GameBridge.command`** does the same with macOS
dialogs: double-click it in Finder.

## Tools

Each one has `--help`. Those marked 🔑 ask for your password.

| Command | What it does |
|---|---|
| `tools/status.sh --name "My Game"` | Engine, graphics, program, size and logs |
| `tools/renderer.sh --name "My Game" d3dmetal` | Changes the graphics: `dxmt`, `d3dmetal` or `dxvk` |
| `tools/set-exe.sh --name "My Game"` | Lists or changes the `.exe` the app opens |
| `tools/vcredist.sh --name "My Game"` | Installs Microsoft's Visual C++ runtime |
| `tools/game-log.sh --name "My Game" show` | The game's own logs: `list`, `show` or `follow` |
| `tools/perf.sh --name "My Game"` | CPU and memory live; `--log FILE` keeps a history |
| `tools/hud.sh --name "My Game" on` | macOS's FPS counter |
| `tools/icon.sh --name "My Game" from-exe` | Icon from the `.exe`, or from an image |
| `tools/wine-cmd.sh --name "My Game" winecfg` | Runs `winecfg`, `regedit` and others |
| `tools/fan.sh status` | Whether GameBridge may control the fan |
| `tools/fan.sh allow` 🔑 | Gives that permission, once (build the app first) |
| `tools/fan.sh remove` 🔑 | Takes it back |
| `tools/firewall.sh --name "My Game" status` | Which network rules are in place |
| `tools/firewall.sh --name "My Game" allow` 🔑 | Always accepts incoming connections |
| `tools/firewall.sh --name "My Game" ask` 🔑 | Removes that rule |
| `tools/firewall.sh --name "My Game" offline` 🔑 | Opens the game without internet |
| `tools/firewall.sh online` 🔑 | Removes the block |
| `./uninstall.sh --name "My Game"` | Moves the game to the Trash; `--delete` erases it |

## Build the app

It needs Apple's Command Line Tools (`xcode-select --install`). From the repository's main
folder:

```bash
./app/build-app.sh    # dist/GameBridge.app
./app/build-dmg.sh    # the app and dist/GameBridge.dmg
```

| Folder | What is in it |
|---|---|
| `app/Sources` | The app (`App`), the fan service (`FanService`) and what both use (`Shared`) |
| `app/dmg` | The look of the `.dmg` window |
| `scripts` | Everything on this page; the app carries a copy inside |
| `docs` | The guides and pictures |
| `dist` | What you build; not in the repository |
