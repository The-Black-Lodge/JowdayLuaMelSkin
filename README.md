# LuaMelSkin

Allows zerp's [MelSkin](https://thunderstore.io/c/hades-ii/p/zerp/MelSkin/) mod to work on Linux and macOS. Depends on MelSkin. Verified in Windows, Linux (Steam Deck, Ubuntu), and macOS.

MelSkin calls a Windows executable to generate skins (which obviously won't work on Linux/macOS). This mod overrides the `ReloadCustomTexture` function to call a Lua-only implementation. This works in Windows as well, but if you're already on Windows and happy with MelSkin, this won't do much for you.

AI disclaimer:
- [x] Code/Boilerplate: Yes
- [x] Changelog: Yes
- [ ] Assets: No
- [ ] README: No
- [ ] Icon: No. It is my own human slop
