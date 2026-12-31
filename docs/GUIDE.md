# GameBridge guide

[← Back to the README](../README.md)

The `tools/…` commands here are explained in [GameBridge from the terminal](COMMANDS.md).

## If a game does not open or runs badly

- **It does not open.** The usual cause is a missing Visual C++ runtime: install it from the
  game's page, or with `tools/vcredist.sh`. If that is not it, try another graphics option,
  then look at the log.
- **It asks for "Microsoft Visual C++ Runtime" although it is installed** (Unreal Engine).
  The small launcher in the game's folder fails that check under Wine. GameBridge points the
  app at the real program (`…-Shipping.exe`) when it installs the game; you can also choose
  it with `tools/set-exe.sh`.
- **It stutters the first times you play.** DXMT and D3DMetal prepare the shaders as they
  appear and then keep them, so it gets better.
- **Exclusive full screen fails.** Use windowed or borderless in the game's own options.

## Graphics

| Option | For |
|---|---|
| **DXMT** (default) | DirectX 11 |
| **D3DMetal** | DirectX 11 and 12, by Apple |
| **DXVK** | Older games, or when the others fail |

The change applies the next time the game opens.

## Counter over the game

It appears when you open the game from GameBridge, which must stay open. **Choose data…** has
a preview, the position and the size. FPS counts the frames that reach the screen, so it does
not go above your display's refresh rate. If you open the game from Finder or the Dock you get
macOS's own counter (Metal HUD) instead. You can also turn it on or off and move it during the
game, from the overlay.

## In-game overlay

**Shift + Tab** opens it over the game, and the same keys, Esc or a click outside go back. It has
your notes, the Mac's temperatures, the fan and the FPS counter: what it shows, where and how
big. **Set up…**, on the game's page, has the same controls with a preview, and also changes the
shortcut and how dark the background is.

![Setting up the overlay](img/gamebridge-overlay-setup.png)

- GameBridge must be open while you play. The shortcut works only with one of your games in
  front, so other apps keep it.
- While the overlay is open the game is not the active app, so that it lets go of the mouse.
  Many games pause or mute themselves then, but an online game goes on.
- It may not appear over a game that takes over the whole display (exclusive full screen).
  Use windowed or borderless there.

## Notes

Each game has its own. They save themselves as you write and are there the next time you play;
you can also open them from the game's page.

| Format | Keys |
|---|---|
| Title | ⇧⌘H |
| Bold, italic, strikethrough | ⌘B, ⌘I, ⇧⌘X |
| List | `-` and a space |
| Checklist | ⇧⌘L, or `[]` and a space |

**Pin** keeps a note over the game while you play, like the FPS counter. You can pin several, and
choose their position, size and background. Clicks go through them to the game; to tick
something off, open the overlay.

![A pinned note and the FPS counter, here over a sample scene](img/gamebridge-pinned.png)

Notes are text files in `~/Library/Application Support/GameBridge/notes`. Uninstalling a game
does not delete them.

## Fan control

| Mode | What it does |
|---|---|
| **Auto** | macOS decides |
| **Performance** | Whatever is needed to stay around 80 °C |
| **Extreme** | Always at full speed |
| **Manual** | Holds the temperature or the speed you choose |

- **Permission, only once.** Changing the fan needs administrator rights, so GameBridge offers
  to install a small service the first time it opens. It asks for your password then, and not
  again. macOS lists it in **System Settings → General → Login Items**.
- **It always gives the fan back.** Quitting GameBridge returns the fan to macOS, and so does a
  crash. The app starts in Auto every time.
- **It stays within limits.** The speed never leaves the manufacturer's range, and a fixed
  speed goes up by itself if the Mac reaches 95 °C.
- **To remove the permission**, use the **GameBridge** menu or `tools/fan.sh remove`. Do it
  before you delete the app.
- Don't use it together with another fan app. Tested on a Mac mini M4.

## Internet and connections

- **Allowed or Blocked** is chosen for each game and remembered. Blocking works when you open
  the game **from GameBridge**, and macOS asks for your password. Opened from Finder or the
  Dock, the game has internet.
- **How blocking works.** macOS cannot block outgoing traffic for one app, so the game runs
  under its own group (`_gamebridge_offline`) and the system's packet filter drops that
  group's traffic. The rules last until you remove them or restart. If the block does not
  reach the game, GameBridge closes it.
- **Incoming connections** are other computers connecting to yours. macOS asks about them;
  **Always allow** adds a permanent firewall rule.

## Where things are

- Games are in `~/Applications/GameBridge`, each one inside its own app
  (`Contents/SharedSupport/prefix/drive_c`). Uninstalling moves the app to the Trash, with
  any saved games kept inside it.
- Cleaning apps should leave those folders alone. If you use [Mole](https://mole.fit),
  GameBridge adds the exclusions for you.

## Security

- The Sikarugir template and the Wine engine come from their official GitHub releases, with
  fixed versions and verified SHA-256 checksums. This repository contains only its own code.
- **Only run games and installers you trust.** Under Wine a `.exe` can reach your Mac's files
  through the `Z:` drive. `--sandbox` removes that drive, but it is not a full sandbox.
