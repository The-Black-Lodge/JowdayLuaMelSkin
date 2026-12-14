---@meta _
---@diagnostic disable
-- Replaces MelSkin's ReloadCustomTexture, which starts colormap.exe, with a Lua version. No file of MelSkin changes,
-- except the color package that MelSkin itself replaces each time.

local colormap = import 'colormap.lua'

local MELSKIN = "zerp-MelSkin"
local PACKAGE = MELSKIN .. "zerp-MelSkinCustom"
local FRAME_TIME = 0.01 -- seconds of work for each frame

local folder = rom.path.combine(rom.paths.plugins_data(), MELSKIN)
local package_file = rom.path.combine(folder, "zerp-MelSkinCustom.pkg")

local function log(text)
    print("[" .. _PLUGIN.guid .. "] " .. text)
end

local function read_file(name)
    local file = io.open(rom.path.combine(folder, name), "rb") or error("cannot open the MelSkin file " .. name)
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
        bright = melskin.bright_dress,
    }
end

local function build(pause)
    local start = os.clock()
    write_package((colormap.build(current_options(), read_file, pause)))
    log(("The color package is ready. Work time: %.2f s."):format(os.clock() - start))
end

local latest = 0

-- Builds the package in small steps, so the game continues to run. If the user changes the colors again before it is
-- complete, the older build stops.
local function build_and_reload()
    latest = latest + 1
    local mine = latest
    game.thread(function()
        local slice = os.clock()
        local ok, problem = pcall(build, function()
            if os.clock() - slice > FRAME_TIME then
                game.wait(0.001, "MacMelSkin")
                if mine ~= latest then error("newer colors", 0) end
                slice = os.clock()
            end
        end)
        if ok then
            game.UnloadPackages({ Names = { PACKAGE } })
            game.LoadPackages({ Names = { PACKAGE } })
        elseif problem ~= "newer colors" then
            log("The colors did not change: " .. tostring(problem))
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
    -- A full path on a Mac starts with "/". On Windows it starts with a drive letter.
    if folder:sub(1, 1) ~= "/" and not config.all_systems then
        log("This is not a Mac, so MelSkin continues to use colormap.exe.")
        return
    end
    local melskin = game[MELSKIN]
    if type(melskin) ~= "table" or type(melskin.ReloadCustomTexture) ~= "function" or not rom.mods[MELSKIN].config then
        log("This version of MelSkin is different. Custom colors are not available.")
        return
    end

    -- MelSkin uses `true` when it needs the package now and will load it later itself.
    melskin.ReloadCustomTexture = function(last_applied)
        if last_applied == true then
            local ok, problem = pcall(build)
            if not ok then log("The colors did not change: " .. tostring(problem)) end
        else
            build_and_reload()
        end
    end
    log("MelSkin now makes its custom colors in Lua.")

    -- MelSkin makes the last colors again after an update, but it does that before this mod is ready.
    if melskin.PresetTable and melskin.PresetTable["LastApplied"] and package_is_old() then
        melskin.ReloadCustomTexture(true)
    end
end
