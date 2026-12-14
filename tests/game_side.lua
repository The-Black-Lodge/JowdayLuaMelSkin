-- Tests src/main.lua and src/reload_colors.lua with a stand-in for the game: lua5.2 tests/game_side.lua MELSKIN-DATA-COPY
-- It replaces zerp-MelSkinCustom.pkg in that folder, so use a copy of MelSkin's plugins_data folder.
-- The folder must have the name zerp-MelSkin.
local data = arg[1]
assert(data:match("/zerp%-MelSkin$"), "the folder must have the name zerp-MelSkin")
local root = arg[0]:match("^(.*)/tests/[^/]*$") or "."
local package_file = data .. "/zerp-MelSkinCustom.pkg"

local function size()
    local file = io.open(package_file, "rb")
    local bytes = file:seek("end")
    file:close()
    return bytes
end
local function make_old()
    local file = io.open(package_file, "wb")
    file:write("old")
    file:close()
end

-- Loads the mod again with a new stand-in. Returns the things that the tests look at.
local function start(change)
    local t = { events = {}, logs = {}, threads = {}, old_calls = 0 }
    local melskin = { ReloadCustomTexture = function() t.old_calls = t.old_calls + 1 end, PresetTable = {} }
    t.melskin_config = {
        custom_dress = true, custom_dress_color = true, dresscolor = { r = 200, g = 30, b = 30 }, custom_dress_base = "None",
        custom_hair_color = true, haircolor = { r = 40, g = 200, b = 90 }, custom_arm_color = false, arm_hue = 0, bright_dress = false,
    }
    local game = { ["zerp-MelSkin"] = melskin }
    function game.thread(work)
        local co = coroutine.create(work)
        t.threads[#t.threads + 1] = co
        assert(coroutine.resume(co))
    end
    function game.wait() coroutine.yield() end
    function game.UnloadPackages(args) t.events[#t.events + 1] = "unload " .. args.Names[1] end
    function game.LoadPackages(args) t.events[#t.events + 1] = "load " .. args.Names[1] end
    function t.run()
        local frames, busy = 0, true
        while busy do
            busy = false
            for _, co in ipairs(t.threads) do
                if coroutine.status(co) ~= "dead" then
                    assert(coroutine.resume(co))
                    busy = true
                end
            end
            frames = frames + 1
        end
        return frames
    end
    t.game, t.melskin, t.config = game, melskin, { enabled = true, all_systems = false }
    t.folder = data:match("^(.*)/[^/]*$")
    if change then change(t) end
    -- As in the game, the files of the mod share only globals. The local variables of main.lua are not in the other files.
    local env
    local mods = {
        ["zerp-MelSkin"] = { config = t.melskin_config },
        ["LuaENVY-ENVY"] = { auto = function() end },
        ["SGG_Modding-ModUtil"] = { once_loaded = { game = function(work) work() end } },
        ["SGG_Modding-Chalk"] = { auto = function() return t.config end },
        on_all_mods_loaded = function(work) work() end,
    }
    env = setmetatable({
        _PLUGIN = { guid = "Jowday-MacMelSkin" },
        public = {},
        rom = { game = game, mods = mods, path = { combine = function(a, b) return a .. "/" .. b end }, paths = { plugins_data = function() return t.folder end } },
        print = function(text) t.logs[#t.logs + 1] = text end,
        import = function(name) return assert(loadfile(root .. "/src/" .. name, "t", env))() end,
    }, { __index = _G })
    env.import("main.lua")
    t.log = function() return table.concat(t.logs, "\n") end
    return t
end

-- Apply builds the package in steps, then reloads it.
make_old()
local t = start()
assert(size() == 3, "a start with no saved colors must not change the package")
t.melskin.ReloadCustomTexture()
assert(#t.events == 0 and size() == 3, "the work must not finish in the first frame")
local frames = t.run()
assert(size() == 350883 and t.old_calls == 0)
assert(table.concat(t.events, ",") == "unload zerp-MelSkinzerp-MelSkinCustom,load zerp-MelSkinzerp-MelSkinCustom")
print("apply: ok, " .. frames .. " frames. " .. t.logs[#t.logs])

-- A second Apply stops the first one, and the package is loaded one time.
t = start()
t.melskin.ReloadCustomTexture()
t.melskin.ReloadCustomTexture()
t.run()
assert(#t.events == 2 and not t.log():find("did not change"))
print("two fast changes: ok")

-- After a MelSkin update, the saved colors are made again, one time.
make_old()
t = start(function(new) new.melskin.PresetTable.LastApplied = {} end)
assert(size() == 350883 and #t.events == 0)
local before = #t.logs
t = start(function(new) new.melskin.PresetTable.LastApplied = {} end)
assert(#t.logs == before - 1, "a package that is ready must not be made again")
print("saved colors: ok")

-- A problem gives a log line, not an error, and does not change the package.
make_old()
t = start(function(new) new.melskin_config.custom_dress_color, new.melskin_config.custom_dress_base = false, "NoSuchDress" end)
t.melskin.ReloadCustomTexture()
t.run()
assert(size() == 3 and #t.events == 0 and t.log():find("cannot open the MelSkin file NoSuchDress.png", 1, true))
print("missing file: ok")

-- The mod does nothing if it is off, on Windows, or with a different MelSkin.
for name, change in pairs({
    off = function(new) new.config.enabled = false end,
    windows = function(new) new.folder = "C:/Mods" end,
}) do
    t = start(change)
    t.melskin.ReloadCustomTexture()
    assert(t.old_calls == 1, name)
end
t = start(function(new) new.melskin.ReloadCustomTexture = nil end)
assert(t.melskin.ReloadCustomTexture == nil and t.log():find("is different", 1, true))
print("off, Windows, and a different MelSkin: ok")
