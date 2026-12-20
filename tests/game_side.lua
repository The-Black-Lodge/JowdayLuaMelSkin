-- Tests src/main.lua and src/reload_colors.lua with a stand-in for the game: lua5.2 tests/game_side.lua MELSKIN-DATA-COPY
-- It replaces zerp-MelSkinCustom.pkg in that folder, so use a copy of MelSkin's plugins_data folder.
-- The folder must have the name zerp-MelSkin. The cache files go in the folder that contains it, and the test deletes them.
local data = arg[1]
assert(data:match("/zerp%-MelSkin$"), "the folder must have the name zerp-MelSkin")
local root = arg[0]:match("^(.*)/tests/[^/]*$") or "."
local package_file = data .. "/zerp-MelSkinCustom.pkg"

local parent = data:match("^(.*)/[^/]*$")

local function read(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local bytes = file:read("*a")
    file:close()
    return bytes
end
local function write(path, bytes)
    local file = assert(io.open(path, "wb"))
    file:write(bytes)
    file:close()
end
local function size() return #read(package_file) end
local function make_old() write(package_file, "old") end

-- Adler-32, in the simplest form.
local function sum(bytes)
    local a, b = 1, 0
    for i = 1, #bytes do
        a = (a + bytes:byte(i)) % 65521
        b = (b + a) % 65521
    end
    return ("%08x"):format(b * 65536 + a)
end

local PARTS = { "None", "dress", "dress-bright", "hair", "arm", "crown", "feet" }
local function cache_file(name) return parent .. "/" .. name .. ".cache" end
local function package_name(number) return ("package-%02d"):format(number) end
local function clear_cache()
    for _, name in ipairs(PARTS) do os.remove(cache_file(name)) end
    for number = 1, 21 do os.remove(cache_file(package_name(number))) end
end

-- As in the game, `table` is the one from ENVY. Its `unpack` is very slow for long lists, so the mod must not use it.
local envy_table = setmetatable({
    rawunpack = table.unpack,
    rawconcat = table.concat,
    unpack = function() error("the slow table.unpack of ENVY") end,
    concat = function() error("the slow table.concat of ENVY") end,
}, { __index = table })

-- Loads the mod again with a new stand-in. Returns the things that the tests look at.
local function start(change)
    local t = { events = {}, logs = {}, threads = {}, old_calls = 0 }
    local melskin = { ReloadCustomTexture = function() t.old_calls = t.old_calls + 1 end, PresetTable = {} }
    t.melskin_config = {
        custom_dress = true, custom_dress_color = true, dresscolor = { r = 200, g = 30, b = 30 }, custom_dress_base = "None",
        custom_hair_color = true, haircolor = { r = 40, g = 200, b = 90 }, custom_arm_color = false, arm_hue = 0, bright_dress = false,
        custom_crown_color = false, crown_hue = 0, custom_feet_color = false, feet_hue = 0,
    }
    local game = { ["zerp-MelSkin"] = melskin }
    function game.thread(work)
        local co = coroutine.create(work)
        t.threads[#t.threads + 1] = co
        assert(coroutine.resume(co))
    end
    function game.wait() coroutine.yield() end
    function game.waitUnmodified(_, tag, persist)
        assert(tag and persist == true, "the thread must continue when the map changes")
        coroutine.yield()
    end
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
    t.game, t.melskin, t.config = game, melskin, { enabled = true }
    t.folder, t.version = parent, "1.24.0"
    if change then change(t) end
    -- As in the game, the files of the mod share only globals. The local variables of main.lua are not in the other files.
    local env
    local mods = {
        ["zerp-MelSkin"] = { config = t.melskin_config, _PLUGIN = { version = t.version } },
        ["LuaENVY-ENVY"] = { auto = function() end },
        ["SGG_Modding-ModUtil"] = { once_loaded = { game = function(work) work() end } },
        ["SGG_Modding-Chalk"] = { auto = function() return t.config end },
        on_all_mods_loaded = function(work) work() end,
    }
    env = setmetatable({
        _PLUGIN = { guid = "Jowday-LuaMelSkin", plugins_data_mod_folder_path = t.data_folder or parent },
        io = t.io or io,
        public = {},
        table = envy_table,
        rom = { game = game, mods = mods, path = { combine = function(a, b) return a .. (t.separator or "/") .. b end, create_directory = function() end }, paths = { plugins_data = function() return t.folder end } },
        print = function(text) t.logs[#t.logs + 1] = text end,
        import = function(name) return assert(loadfile(root .. "/src/" .. name, "t", env))() end,
    }, { __index = _G })
    env.import("main.lua")
    t.log = function() return table.concat(t.logs, "\n") end
    t.apply = function()
        t.melskin.ReloadCustomTexture()
        t.run()
        return read(package_file)
    end
    return t
end

-- Apply builds the package in steps, then reloads it.
clear_cache()
make_old()
local t = start()
assert(size() == 3, "a start with no saved colors must not change the package")
t.melskin.ReloadCustomTexture()
assert(#t.events == 0 and size() == 3, "the work must not finish in the first frame")
local frames = t.run()
assert(size() == 350883 and t.old_calls == 0)
assert(table.concat(t.events, ",") == "unload zerp-MelSkinzerp-MelSkinCustom,load zerp-MelSkinzerp-MelSkinCustom")
assert(t.log():find("(new)", 1, true))
local red = read(package_file)
-- The first version of the mod made this package from the PNG files of MelSkin 1.23.0.
assert(sum(red) == "27367289", "the package is different from before")
print("apply: ok, " .. frames .. " frames. " .. t.logs[#t.logs])

local function blue(new) new.melskin_config.dresscolor = { r = 20, g = 30, b = 220 } end

-- A second Apply stops the first one. The package has the second colors, and is loaded one time.
t = start()
t.melskin_config.custom_hair_color = false
t.melskin.ReloadCustomTexture()
blue(t)
t.melskin.ReloadCustomTexture()
t.run()
assert(#t.events == 2 and not t.log():find("did not change"))
local blue_package = read(package_file)
t = start(function(new) blue(new) new.melskin_config.custom_hair_color = false end)
assert(t.apply() == blue_package and blue_package ~= red)
print("two fast changes: ok")

-- Cache: the same colors after a new start of the game.
t = start()
assert(t.apply() == red and #t.events == 2 and t.log():find("(from the cache)", 1, true))
print("cache hit: ok. " .. t.logs[#t.logs])

-- Cache: each option that changes the package gives a different key.
for name, change in pairs({
    dress = function(c) c.dresscolor.g = 31 end,
    hair = function(c) c.haircolor.b = 91 end,
    bright = function(c) c.bright_dress = true end,
    arm = function(c) c.custom_arm_color = true end,
    crown = function(c) c.custom_crown_color = true end,
    ["crown hue"] = function(c) c.custom_crown_color, c.crown_hue = true, 40 end,
    feet = function(c) c.custom_feet_color = true end,
    ["feet hue"] = function(c) c.custom_feet_color, c.feet_hue = true, 40 end,
    ["no hair"] = function(c) c.custom_hair_color = false end,
    ["base dress"] = function(c) c.custom_dress_color, c.custom_dress_base = false, "Azure" end,
}) do
    t = start(function(new) change(new.melskin_config) end)
    assert(t.apply() ~= red and t.log():find("(new)", 1, true), name)
end
os.remove(cache_file("Azure"))
print("cache miss: ok")

-- All the layers of MelSkin 1.24.0. Before compression, the pixels of this package are the same as the custom.png that
-- colormap.py of MelSkinHelper 0.3.0 makes with Pillow 11.3.0 (compared on 2026-12-17).
t = start(function(new)
    local c = new.melskin_config
    c.bright_dress, c.custom_arm_color, c.arm_hue = true, true, 90
    c.custom_crown_color, c.crown_hue, c.custom_feet_color, c.feet_hue = true, 200, true, 300
end)
assert(sum(t.apply()) == "368a9c0d", "the package with all the layers is different from before")
print("all layers: ok")

-- Cache: a damaged file is ignored and made again.
local function damage(bytes)
    local middle = math.floor(#bytes / 2)
    return bytes:sub(1, middle) .. string.char((bytes:byte(middle + 1) + 1) % 256) .. bytes:sub(middle + 2)
end
for name, change in pairs({
    ["one byte"] = damage,
    ["not complete"] = function(bytes) return bytes:sub(1, 1000) end,
    ["only the first line"] = function(bytes) return bytes:match("^[^\n]*\n") end,
    empty = function() return "" end,
}) do
    clear_cache()
    t = start()
    assert(t.apply() == red)
    local good = {}
    for _, part in ipairs(PARTS) do good[part] = read(cache_file(part)) end
    for number = 1, 20 do
        local bytes = read(cache_file(package_name(number)))
        if bytes then write(cache_file(package_name(number)), change(bytes)) end
    end
    for part, bytes in pairs(good) do write(cache_file(part), change(bytes)) end
    t = start()
    assert(t.apply() == red and t.log():find("(new)", 1, true), name)
    for part, bytes in pairs(good) do assert(read(cache_file(part)) == bytes, name .. ": " .. part .. " must be made again") end
    t = start()
    assert(t.apply() == red and t.log():find("(from the cache)", 1, true), name)
end
print("damaged cache: ok")

-- Cache: a new version of MelSkin makes the parts and the package again.
local old_part = read(cache_file("None"))
t = start(function(new) new.version = "1.25.0" end)
assert(t.apply() == red and t.log():find("(new)", 1, true) and read(cache_file("None")) ~= old_part)
print("new MelSkin version: ok")

-- Cache: the mod does not replace a file that it did not make, and the colors still work.
clear_cache()
write(cache_file("None"), "my file")
write(cache_file(package_name(1)), "my file")
t = start()
assert(t.apply() == red and t.apply() == red)
assert(read(cache_file("None")) == "my file" and read(cache_file(package_name(1))) == "my file")
assert(read(cache_file(package_name(2))), "the package must use the next name")
print("files of others: ok")

-- Cache: the number of packages has a limit, and the oldest one goes first.
clear_cache()
local cache_module = assert(loadfile(root .. "/src/cache.lua"))()
local no_pause = function() end
local cache = cache_module.open(parent, error)
for number = 1, cache_module.PACKAGES + 1 do assert(cache.save_package("key " .. number, "data " .. number, no_pause)) end
assert(not cache.load_package("key 1", no_pause) and not read(cache_file(package_name(cache_module.PACKAGES + 1))))
for number = 2, cache_module.PACKAGES + 1 do assert(cache.load_package("key " .. number, no_pause) == "data " .. number) end
print("cache limit: ok")

-- Cache: if the files cannot be written, there is one log line, and the result is nil.
local lines = {}
cache = cache_module.open(parent .. "/no-such-folder", function(text) lines[#lines + 1] = text end)
assert(not cache.save("a", "key", "data", no_pause) and not cache.save("b", "key", "data", no_pause))
assert(#lines == 1 and not cache.load("a", "key", no_pause))
print("no cache folder: ok")

-- After a MelSkin update, the saved colors are made again in steps, one time, and then loaded.
clear_cache()
make_old()
t = start(function(new) new.melskin.PresetTable.LastApplied = {} end)
assert(size() == 3 and #t.events == 0, "the start of the game must not wait for the colors")
t.run()
assert(read(package_file) == red and #t.events == 2)
t = start(function(new) new.melskin.PresetTable.LastApplied = {} end)
t.run()
assert(#t.events == 0, "a package that is ready must not be made again")
print("saved colors: ok")

-- A problem gives a log line, not an error, and does not change the package.
make_old()
t = start(function(new) new.melskin_config.custom_dress_color, new.melskin_config.custom_dress_base = false, "NoSuchDress" end)
t.melskin.ReloadCustomTexture()
t.run()
assert(size() == 3 and #t.events == 0 and t.log():find("cannot open the MelSkin file NoSuchDress.png", 1, true))
print("missing file: ok")

-- The mod works in the same way on Windows, and on Linux, where the game gets Windows paths from Proton.
clear_cache()
make_old()
local function windows(new)
    new.folder, new.data_folder, new.separator = "C:\\Mods", "C:\\Mods", "\\"
    new.io = setmetatable({ open = function(path, mode)
        assert(path:sub(1, 7) == "C:\\Mods" and mode:find("b", 1, true), "each file must be in the data folder and binary")
        return io.open(parent .. path:sub(8):gsub("\\", "/"), mode)
    end }, { __index = io })
end
t = start(windows)
assert(t.apply() == red and #t.events == 2 and t.old_calls == 0 and t.log():find("(new)", 1, true))
t = start(windows)
assert(t.apply() == red and t.log():find("(from the cache)", 1, true))
print("Windows paths: ok")

-- MelSkin 1.25.0 and later: after the package loads, the laurel cinders get the hue of the crown in the next frame.
local function cinders(new)
    new.melskin.OnRenderOnce = {}
    new.melskin.UpdateCustomLaurelHue = function() end
end
local function queued_hue(t)
    local calls = t.melskin.OnRenderOnce
    assert(#calls == 1 and calls[1][1] == t.melskin.UpdateCustomLaurelHue and calls[1].n == 2)
    return calls[1][2]
end
t = start(function(new) cinders(new) new.melskin_config.custom_crown_color, new.melskin_config.crown_hue = true, 90 end)
t.apply()
assert(queued_hue(t) == 0.25)
t = start(cinders)
assert(t.apply() == red and queued_hue(t) == 0)
t = start(function(new) cinders(new) new.melskin_config.custom_dress_color, new.melskin_config.custom_dress_base = false, "NoSuchDress" end)
t.apply()
assert(#t.melskin.OnRenderOnce == 0, "colors that did not change must not change the cinders")
print("laurel cinders: ok")

-- The mod does nothing if it is off, or with a different MelSkin.
t = start(function(new) new.config.enabled = false end)
t.melskin.ReloadCustomTexture()
assert(t.old_calls == 1)
t = start(function(new) new.melskin.ReloadCustomTexture = nil end)
assert(t.melskin.ReloadCustomTexture == nil and t.log():find("is different", 1, true))
print("off, and a different MelSkin: ok")
clear_cache()
