# MacMelSkin

**This is a prototype.**

[MelSkin](https://thunderstore.io/c/hades-ii/p/zerp/MelSkin/) by zerp lets you choose custom colors for Melinoë's dress, hair, and ghost arm. It uses a Windows program (`colormap.exe`) for this, so custom colors do not work on a Mac. This mod does the same job in Lua, in the game. It does not need a different program, and it does not change the files of MelSkin.

Use the MelSkin menu as usual: select the **Custom** dress, choose the colors, and select **Apply**.

On Windows, this mod does nothing unless you set `all_systems = true` in its config file.

## How it works

- `src/colormap.lua` reads the PNG layers of MelSkin, changes their colors, compresses the texture (BC7 mode 6), and makes the package. It does not use the game, so it can run in plain Lua 5.2.
- `src/reload_colors.lua` replaces one function of MelSkin in memory (`ReloadCustomTexture`). The work occurs in small steps, so the game does not stop.

## Differences from colormap.exe

- The colors are the same to within 1 of 255 before the texture is compressed. The compressed texture is a little less exact.
- It does not add other PNG files that you put in the `Custom` folder of MelSkin, and it does not write `Custom/custom.png`.

## Test without the game

Use a copy of the `plugins_data/zerp-MelSkin` folder, because `game_side.lua` replaces the color package in it.

```sh
lua5.2 tests/game_side.lua PATH-TO-COPY/zerp-MelSkin
lua5.2 tests/run.lua PATH-TO-COPY/zerp-MelSkin OUTPUT-FOLDER dress=200,30,30 hair=40,200,90 arm=120
```
