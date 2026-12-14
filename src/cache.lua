---@meta _
---@diagnostic disable
-- Keeps finished work in files in the data folder of this mod. This file does not use the game. If a file is damaged,
-- old, or not from this mod, the cache acts as if the file is not there, and the caller does the work again.
--
-- A cache file has three lines of text, then the data: MAGIC, the key, and "checksum length order". The names end in
-- .cache, because the mod loader registers each .pkg file that it finds in plugins_data.

local byte = string.byte

local MAGIC = "MacMelSkin cache 1"
local PACKAGES = 20 -- the number of complete packages to keep. One is 350 KB.

-- Adler-32. It finds a file that is damaged or not complete.
local function checksum(data, pause)
    local a, b, full = 1, 0, #data - #data % 8
    for at = 1, full, 8 do
        local c, d, e, f, g, h, i, j = byte(data, at, at + 7)
        b = b + 8 * a + 8 * c + 7 * d + 6 * e + 5 * f + 4 * g + 3 * h + 2 * i + j
        a = a + c + d + e + f + g + h + i + j
        if at % 32768 == 1 then
            a, b = a % 65521, b % 65521
            pause()
        end
    end
    for at = full + 1, #data do
        a = a + byte(data, at)
        b = b + a
    end
    return ("%08x"):format(b % 65521 * 65536 + a % 65521)
end

-- Returns the cache for a folder. log(text) writes a line in the log of the mod.
local function open_cache(folder, log)
    local cache = {}
    local told = false

    local function path(name)
        return folder .. "/" .. name .. ".cache"
    end

    -- Returns a table with the first lines of a file, or nil if there is no file. `ours` is false for a file that this
    -- mod did not make. If `with_data` is true, the table also has the data.
    local function read(name, with_data)
        local file = io.open(path(name), "rb")
        if not file then return nil end
        local head = { order = 0 }
        local first = file:read(#MAGIC + 1)
        head.ours = first == nil or first == MAGIC .. "\n" -- nil: an empty file, which has nothing to keep
        if head.ours and first then
            head.key = file:read("*l")
            local sum, length, order = (file:read("*l") or ""):match("^(%x+) (%d+) (%d+)$")
            head.sum, head.length, head.order = sum, tonumber(length), tonumber(order) or 0
            if with_data and head.length then head.data = file:read("*a") end
        end
        file:close()
        return head
    end

    -- Returns the data, or nil if the file does not have this key or is damaged.
    function cache.load(name, key, pause)
        local head = read(name, true)
        if head and head.key == key and head.data and #head.data == head.length and checksum(head.data, pause) == head.sum then
            return head.data
        end
    end

    -- Writes a file. It does not replace a file that this mod did not make.
    function cache.save(name, key, data, pause, order)
        local old = read(name)
        if old and not old.ours then return false end
        local sum = checksum(data, pause)
        local file, problem = io.open(path(name), "wb")
        local ok = false
        if file then
            ok, problem = file:write(MAGIC, "\n", key, "\n", ("%s %d %d\n"):format(sum, #data, order or 0), data)
            ok = file:close() and ok
        end
        if not ok and not told then
            told = true
            log("The cache does not work, so the mod makes the colors again each time: " .. tostring(problem))
        end
        return ok and true or false
    end

    -- The packages use a fixed set of names, so there are never more than PACKAGES files.
    local function slot(number)
        return ("package-%02d"):format(number)
    end

    function cache.load_package(key, pause)
        for number = 1, PACKAGES do
            local head = read(slot(number))
            if head and head.key == key then
                local data = cache.load(slot(number), key, pause)
                if data then return data end
            end
        end
    end

    -- Uses the file that has this key, then a name that is free, then the oldest file.
    function cache.save_package(key, data, pause)
        local best, best_order, newest = nil, math.huge, 0
        for number = 1, PACKAGES do
            local head = read(slot(number))
            local order = head and head.order or -1
            if head and head.key == key then order = -2 end
            if (not head or head.ours) and order < best_order then best, best_order = number, order end
            newest = math.max(newest, head and head.order or 0)
        end
        return best ~= nil and cache.save(slot(best), key, data, pause, newest + 1)
    end

    return cache
end

return { open = open_cache, PACKAGES = PACKAGES }
