# Unwine

Free Steam Play for Windows games on Apple Silicon Macs. Install a Windows game in your normal
Mac Steam, and it runs through Unwine's free engine, like Proton on a Steam Deck.

<img src="Resources/AppIcon.png" width="96" alt="Unwine icon">

## What Unwine does

- Downloads Wine 11 (Gcenx's Sikarugir build, revision 2) and imports DXMT, DXVK and the
  KosmicKrisp Vulkan driver from your own Sikarugir Template archive.
- Downloads the open Steam bridge parts from [NotProton](https://github.com/NotProtonNot/NotProton)
  and Valve's Windows Steam files, and builds a compatibility tool Mac Steam can use. It never needs
  CrossOver.
- Imports Apple's D3DMetal (Game Porting Toolkit 4) from your own download from Apple, for DirectX 12.
- Reads each game's files to pick the graphics layer: D3DMetal for DirectX 12, DXMT for DirectX 10/11,
  DXVK for DirectX 9.
- Per-game advice: the best layer (from the DirectX version the game starts on, then tested Highball
  reports), a "Best speed" and a "Best battery" setting set, and tips such as resolution limits for 32-bit games.
- Per-game settings: graphics layer, msync, AVX, Metal HUD, MetalFX sharpening (DXMT, DirectX 10/11),
  MetalFX for DLSS games, GPTK 4 Metal 4 mode, frame cap, Low latency (DXVK's Reflex-like latency
  sleep, for DirectX 8/9 games and the DXVK layer), background shader building (DirectX 8/9) and a
  120 fps mode (DXMT, for games that ask for 60 Hz on a faster screen). Your own choices always win:
  the advisor only suggests, and nothing is locked.
- Frame rate cap: Off (the start value), always a cap you pick, or "60 fps on battery only". With the
  last one, games start with a 60 fps cap on battery (40 fps in Low Power Mode or when the Mac is hot)
  and without 120 fps mode. Plugged in, nothing changes. Games you start from Mac Steam get it too while
  Unwine is open.
- Add game: any Windows program outside Steam, by its .exe or its folder. Each one gets its own Wine
  bottle and the same per-game settings. Programs from one game folder (a launcher and its game)
  share one bottle, so the launcher's settings reach the game. Right-click a game to play, quit, rename
  or remove it.
- Launch options and mods on each game page: launch options for added games, extra NAME=value
  settings, DLL overrides for mod loaders (dinput8, version, winmm, dsound, winhttp) and a game
  language, so old games show Japanese or Chinese text. Steam's own launch options still apply, but
  Wine gets only the names NotProton passes on: CX_GRAPHICS*, D3DM_*, DXMT_*, DXVK_*, MTL_*,
  ROSETTA_*, Steam*, WINEDLLOVERRIDES, WINEDEBUG, WINEMSYNC and a few more. Unwine's Extra settings
  reach every name.
- Wine tools for each game's bottle: run an installer, a patch or a mod tool in it with the game's
  settings, open Wine settings, the registry editor, the task manager or the uninstaller, and show the
  bottle's C: drive, where many games keep their saves. After an installer ends, its entry can start
  the installed game from the same bottle.
- Fewer stutters: Unwine makes patched copies of DXVK's d3d9.dll (background shader building then also
  covers the screen's back buffers) and of the KosmicKrisp driver (the right memory budget under
  Rosetta). The downloaded files stay as they are.
- No crash and no black screen when a game shares a texture: some games decode videos with a
  DirectX 9 device and show them with DirectX 10/11 (Romance of the Three Kingdoms XIV). A Mac cannot
  share that picture, and DXVK then closed the game. Unwine's copies of DXVK's d3d9, d3d11 and dxgi
  DLLs carry on without the share, and the hidden DirectX 9 device no longer covers the game's window.
- No more DXMT freezes in 32-bit games: Unwine's copy of Wine lets the game's .exe decide DEP (Data
  Execution Prevention, a memory guard), as Windows does.
- Faster x87 math (experimental, a switch per 32-bit game, off at first):
  [x87sidecar](https://github.com/athei/x87sidecar) (MIT, by Lifeisawful and athei) makes Rosetta run
  the x87 math of old games much faster. Unwine downloads it (183 KB) only when you turn it on, checks
  its SHA-256 and checks it with this Mac's Rosetta. macOS asks for your password once after each login.
- PEAK, join friends at any time (a switch on PEAK's page, off at first): PEAK loads only its map pack
  of the day, so a room code of a friend who already plays on another map can end in a 200-second wait
  and an error, on Windows too. Unwine's small mod (Mods/PeakRoomFix) loads the friend's map first and
  shows your room code in the pause menu. It needs [BepInEx 5](https://github.com/BepInEx/BepInEx)
  (LGPL-2.1). Unwine downloads it (639 KB) only when you turn this on, checks its SHA-256, and takes it
  out again when you turn this off, unless another mod uses it.
- Font stand-ins: Windows fonts such as Palatino Linotype use the Mac's Palatino, so launchers do not
  show blank buttons. Chinese, Japanese and Korean fonts (MS UI Gothic, SimSun, PMingLiU, Gulim and
  others) use the Mac's PingFang, Hiragino, Songti and Apple SD Gothic Neo, so dialogs in those
  languages show text, not boxes.
- Online mode for Valve Anti-Cheat (VAC) games (experimental): Windows Steam runs inside Unwine's engine,
  like CrossOver. It sees only the Windows games that need it, never your Mac versions of games, and uses
  the same game files as Mac Steam. Mac Steam closes while it runs. High Resolution Mode gives sharp
  text on Retina screens, "Games fill the whole screen" covers the Dock and menu bar, and "Close now"
  quits Windows Steam at once.
- macOS Game Mode turns on for games in fullscreen: Steam Play games, added games, and Online mode
  games (a switch in Settings).
- Games come to the front when they open, also with Stage Manager on.
- One pointer in games: when macOS puts its own pointer over the game (for example after a notification),
  Unwine puts the game's pointer back. Sound and microphone follow the Mac when you plug in or pull out
  earphones. A small helper inside the game's Wine process does both. Online mode does not use it. To
  turn it off for one game, add `UNWINE_GAME_HELPER=0` to its extra settings.
- Storage in Settings shows what the engines, bottles, shader caches and downloads use, and cleans up
  safely: leftover downloads, the bottles of removed games (to the Trash), old GPTK copies and saved
  shaders. Each download is deleted once it is installed.
- Logs open inside Unwine, for each game and for Unwine itself, with "Copy details for a bug report"
  and "Report a problem". They stay quiet (only DXVK's and DXMT's warnings and errors) unless a game's
  Detailed logs is on.
- Checks for new Wine builds, Steam Play files and Unwine releases. Updates to Wine reuse the
  graphics files on your Mac. Choose **Update Steam Play** to change the add-on and bridge together.

## First setup

1. Open Unwine and click **Start setup**. Click **Get Template** to open
   [Sikarugir’s releases](https://github.com/Sikarugir-App/Template/releases).
2. Under **Assets**, download `Template-1.0.31.tar.xz` or newer. Leave it compressed.
   Click **Choose Template** and select the archive. Unwine verifies its checksum before
   extracting the graphics runtime. For a newer version, it checks the release with GitHub.
3. Unwine downloads Wine and the Steam bridge. Add your Apple toolkit if you need DirectX 12.
   You can skip the Steam step for games and apps outside Steam.

To change graphics versions later, use **Settings → Updates → Choose Template**. The same
compatibility checks and rollback options apply as for Wine updates.

## What it needs

- An Apple Silicon Mac with macOS 15 or newer, Rosetta, and Mac Steam for Steam games. Added games
  run without Steam.
- Steam Play in Mac Steam. Mac Steam has no switch for it, so Unwine turns it on when you press
  Turn on Steam Play (in setup, or in Settings): it adds the open add-on from the
  [NotProton project](https://github.com/NotProtonNot/NotProton) to Steam.app and signs Steam again for
  this Mac. It keeps a copy of Valve's Steam.app first, and Undo in Settings puts it back. Valve's terms
  do not allow changes to Steam. Valve has not acted against this add-on, but it can.

## Honest limits

- Games with a Mac version should use it. It has fewer layers, so less input lag and better battery.
- Online mode is not supported by Valve. VAC bans are permanent. No ban caused by Wine is known, but
  that is not a promise; try a spare account first if you worry. Unwine never changes game files and
  never uses insecure mode.
- There is no real NVIDIA Reflex on a Mac. DXMT and D3DMetal accept a game's Reflex calls but do
  nothing with them; Unwine's Low latency switch uses DXVK's own latency sleep instead.
- Games with kernel anti-cheat (Easy Anti-Cheat, BattlEye, Vanguard and others) do not run online on
  any Mac Wine tool, CrossOver included.
- A picture that a game shares between DirectX devices stays black, because the Mac's Vulkan driver
  cannot share it. In Romance of the Three Kingdoms XIV the videos are black (sound plays); Esc skips
  them, and the menus and the game itself draw normally.
- Some games run in CrossOver and not here: CodeWeavers has a paid team that fixes single games.
- GPTK 4 is an Apple beta. Rosetta 2 is fully supported through macOS 27 only.

## Build

Needs only the Xcode Command Line Tools.

```bash
bash scripts/build.sh      # builds dist/Unwine.app
bash scripts/make-dmg.sh   # packs dist/Unwine.dmg
```

`tools/steamplay` holds the Wine patch tools (from NotProton, GPL-3.0) and the generator for
`Sources/Unwine/SteamPlay/NtdllRecipes.swift`.

For an isolated setup test, put the original Wine and Template archives, `NotProton-1.3.3.zip`
and the two Valve archives named in `SteamPlayKit.swift` in one folder. Run
`scripts/test-setup.sh /path/to/folder`. The test uses a temporary home and leaves Steam.app alone.

## Licence

GPL-3.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE) for the parts Unwine uses and their licences.
