---@meta _
---@diagnostic disable
-- Replaces MelSkin's ReloadCustomTexture, which starts colormap.exe, with a Lua version. No file of MelSkin changes,
-- except the color package that MelSkin itself replaces each time.

local colormap = import 'colormap.lua'
local open_cache = import('cache.lua').open

local MELSKIN = "zerp-MelSkin"
local PACKAGE = MELSKIN .. "zerp-MelSkinCustom"
local FRAME_TIME = 0.004 -- seconds of work for each frame

local folder = rom.path.combine(rom.paths.plugins_data(), MELSKIN)
local package_file = rom.path.combine(folder, "zerp-MelSkinCustom.pkg")

-- os.clock() counts the work of all the threads of the game, so it runs too fast. The mod loader includes LuaSocket,
-- which has a clock with the real time.
local socket = rom["socket.core"]
local now = socket and socket.gettime or os.clock

local function log(text)
    print("[" .. _PLUGIN.guid .. "] " .. text)
end

local function open_file(name)
    return io.open(rom.path.combine(folder, name), "rb") or error("cannot open the MelSkin file " .. name, 0)
end

local function read_file(name)
    local file = open_file(name)
    local bytes = file:read("*a")
    file:close()
    return bytes
end

local function write_package(bytes)
    local file, problem = io.open(package_file, "wb")
    if not file then error("cannot write the color package: " .. tostring(problem)) end
    local ok, write_problem = file:write(bytes)
    file:close()
    if not ok then error("cannot write the color package: " .. tostring(write_problem)) end
end

-- The same choices that MelSkin gives to colormap.exe.
local function current_options()
    local melskin = rom.mods[MELSKIN].config
    local function color(value)
        return { value.r, value.g, value.b }
    end
    return {
        base = melskin.custom_dress and not melskin.custom_dress_color and melskin.custom_dress_base or nil,
        dress = melskin.custom_dress and melskin.custom_dress_color and color(melskin.dresscolor) or nil,
        hair = melskin.custom_hair_color and color(melskin.haircolor) or nil,
        arm = melskin.custom_arm_color and melskin.arm_hue or nil,
        crown = melskin.custom_crown_color and melskin.crown_hue or nil,
        feet = melskin.custom_feet_color and melskin.feet_hue or nil,
        bright = melskin.bright_dress,
    }
end

-- MelSkin 1.25.0 and later give the laurel cinders the hue of the crown. MelSkin does this in the next frame, after it
-- loads the package. Older versions do not have these functions.
local function set_cinder_hue(crown)
    local melskin = game[MELSKIN]
    if type(melskin.OnRenderOnce) == "table" and type(melskin.UpdateCustomLaurelHue) == "function" then
        table.insert(melskin.OnRenderOnce, table.pack(melskin.UpdateCustomLaurelHue, (crown or 0) / 360))
    end
end

-- ---- Cache ----

local cache -- opened by install()

-- This text changes when MelSkin has a new version, or when the user replaces the PNG file with a different one.
local function stamp(name)
    local file = open_file(name)
    local size = file:seek("end")
    file:close()
    local plugin = rom.mods[MELSKIN]._PLUGIN
    return ("%s/%s/%d"):format(name, plugin and plugin.version or "?", size)
end

local function part_key(files)
    local words = { "part", colormap.FORMAT }
    for _, file in ipairs(files) do words[#words + 1] = stamp(file) end
    return (table.rawconcat or table.concat)(words, " ")
end
local store = {
    load = function(name, files, pause) return cache.load(name, part_key(files), pause) end,
    save = function(name, files, data, pause) return cache.save(name, part_key(files), data, pause) end,
}

-- ---- The work ----

local STOP = "newer colors"
local latest = 0

-- Works in small steps, so the game continues to run. If `change` is true, it makes the package with the current colors
-- and loads it. Then it prepares the parts that the next change needs. If the user changes the colors again before the
-- work is complete, the older work stops.
local function start(change)
    latest = latest + 1
    local mine = latest
    game.thread(function()
        local slice, work, longest = now(), 0, 0
        local began = slice
        local function count()
            local spent = now() - slice
            work, longest = work + spent, math.max(longest, spent)
        end
        local function pause()
            local spent = now() - slice
            if spent > FRAME_TIME or spent < 0 then -- less than 0: the clock of the computer changed
                count()
                -- This wait does not become slower when the game does. `true` keeps the thread when the map changes.
                game.waitUnmodified(0.001, "LuaMelSkin", true)
                if mine ~= latest then error(STOP, 0) end
                slice = now()
            end
        end

        if change then
            local key, bytes, made, options
            local ok, problem = pcall(function()
                options = current_options()
                key = colormap.key(options, stamp)
                bytes = cache.load_package(key, pause)
                if not bytes then
                    made = true
                    bytes = colormap.build(options, read_file, pause, store)
                end
                write_package(bytes)
            end)
            if ok then
                count()
                log(("The color package is ready (%s). Work: %.3f s. Real time: %.2f s. Longest step: %.1f ms."):format(
                    made and "new" or "from the cache", work, now() - began, longest * 1000))
                game.UnloadPackages({ Names = { PACKAGE } })
                game.LoadPackages({ Names = { PACKAGE } })
                set_cinder_hue(options.crown)
                slice = now()
                if made then pcall(cache.save_package, key, bytes, pause) end
            elseif problem ~= STOP then
                log("The colors did not change: " .. tostring(problem))
            end
        end

        if mine == latest then
            local ok, problem = pcall(colormap.prepare, read_file, pause, store)
            if not ok and problem ~= STOP then log("Cannot prepare the colors: " .. tostring(problem)) end
        end
    end)
end

-- True if the package is not from this mod, for example after an update of MelSkin.
local function package_is_old()
    local file = io.open(package_file, "rb")
    if not file then return true end
    local size = file:seek("end")
    file:close()
    return size ~= colormap.PACKAGE_SIZE
end

function install()
    if not config.enabled then return end
    local melskin = game[MELSKIN]
    if type(melskin) ~= "table" or type(melskin.ReloadCustomTexture) ~= "function" or not rom.mods[MELSKIN].config then
        log("This version of MelSkin is different. Custom colors are not available.")
        return
    end

    local data_folder = _PLUGIN.plugins_data_mod_folder_path
    rom.path.create_directory(data_folder)
    cache = open_cache(data_folder, log)

    melskin.ReloadCustomTexture = function() start(true) end
    log("MelSkin now makes its custom colors in Lua.")

    -- MelSkin makes the last colors again after an update, but it does that before this mod is ready. The old package
    -- stays in use until the new one is complete.
    start(melskin.PresetTable and melskin.PresetTable["LastApplied"] ~= nil and package_is_old())
end
