---@meta _
---@diagnostic disable

---@diagnostic disable-next-line: undefined-global
local mods = rom.mods

---@module 'LuaENVY-ENVY-auto'
mods['LuaENVY-ENVY'].auto()

---@diagnostic disable: lowercase-global
---@diagnostic disable-next-line: undefined-global
rom = rom
---@diagnostic disable-next-line: undefined-global
_PLUGIN = _PLUGIN

game = rom.game
modutil = mods['SGG_Modding-ModUtil']
chalk = mods['SGG_Modding-Chalk']

config = chalk.auto 'config.lua'
public.config = config

import 'reload_colors.lua'

-- MelSkin makes its functions when the game's Lua is ready. It registers for that before all the mods are loaded, so
-- this always runs after it.
mods.on_all_mods_loaded(function()
    modutil.once_loaded.game(install)
end)
