<div align="center">

<img src="docs/img/logo.png" alt="GameBridge" width="128">

# GameBridge

**Play your Windows games on your Mac, as if they were Mac apps.**

Add a game, press Play. No terminal, no virtual machine, no Windows license.

[**Download**](https://github.com/jgptrd/gamebridge/releases/latest) · [Guide](docs/GUIDE.md) · [Commands](docs/COMMANDS.md)

![GameBridge](docs/img/gamebridge-app.png)

</div>

## Why GameBridge

- **Easy to start.** Drop in a Windows installer (`.exe`, `.msi`) or the folder of a game
  you already have. GameBridge sets up everything else.
- **Every game is a real Mac app**, with its own icon. Open it from GameBridge, Finder or
  the Dock, and delete it like any other app.
- **Graphics that fit the game.** Switch between DXMT, D3DMetal and DXVK with one click.
- **See how it runs.** Choose what to show over the game: FPS, temperatures, CPU, GPU,
  memory, fan and power.
- **An overlay with your notes.** Press Shift + Tab in the game to write with titles, bold
  and checklists, move the FPS counter or change the fan, then go back to playing.
- **Notes that stay in sight.** Pin one and it stays over the game while you play. Notes
  save themselves, and each game keeps its own.
- **Keep your Mac cool.** Let macOS run the fan, hold a temperature, or set the speed
  yourself. You give permission only once.
- **You decide what goes online.** Allow or block the internet for each game.
- **Private and open.** No accounts and no tracking, and the code is here to read.

![The overlay, here over a sample scene: notes, temperatures, fan and FPS counter](docs/img/gamebridge-overlay.png)

## Get started

1. Download `GameBridge.dmg` from the
   [latest release](https://github.com/jgptrd/gamebridge/releases/latest), open it and drag
   GameBridge to **Applications**.
2. Open GameBridge from Applications. The first time macOS blocks it, because the app is not notarized by Apple: go to
   **System Settings → Privacy & Security** and choose **Open Anyway**.
3. Press **Add game**, choose your installer or folder, and play.

**You need** a Mac with Apple Silicon (M1 or later), macOS 14.6 or later,
[Rosetta 2](https://support.apple.com/102527), and free space for the game plus about 3 GB.

## Good to know

Not every game works: those with kernel anti-cheat (Easy Anti-Cheat, BattlEye, Vanguard)
usually don't. GameBridge is unofficial and includes no games, so use it with games you own
or that are free from their official source. Fan control has been tested on a Mac mini M4.

If something goes wrong, the [guide](docs/GUIDE.md) has the usual fixes. Everything the app
does can also be done [from the terminal](docs/COMMANDS.md).

## Credits

GameBridge stands on [Wine](https://www.winehq.org/),
[CodeWeavers](https://www.codeweavers.com/)' open-source CrossOver,
[Sikarugir](https://github.com/Sikarugir-App), [DXMT](https://github.com/3Shain/dxmt),
DXVK, MoltenVK and Apple's D3DMetal. They are downloaded from their authors and keep their
own licenses. It grew out of
[warframe-macos-wrapper](https://github.com/jgptrd/warframe-macos-wrapper), and was written
with the help of [Claude Code](https://claude.com/claude-code).

[MIT License](LICENSE). Game names and logos in the pictures belong to their owners.
