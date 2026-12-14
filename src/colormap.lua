---@meta _
---@diagnostic disable
-- Builds MelSkin's custom color package in plain Lua 5.2. It does the job of zerp's colormap.py and pkg_builder.py
-- (https://github.com/adi1998/MelSkinHelper, MIT) without a program or a library. This file does not use the game,
-- so tests/ can run it alone.

local byte, char, floor, concat = string.byte, string.char, math.floor, table.concat
local unpack = table.unpack

local SIZE = 512
local MIPS = 6
local function no_pause() end

-- ---- Bytes ----

local function be32(text, at)
    local a, b, c, d = byte(text, at, at + 3)
    return ((a * 256 + b) * 256 + c) * 256 + d
end

local function le(n)
    return char(n % 256, floor(n / 256) % 256, floor(n / 65536) % 256, floor(n / 16777216) % 256)
end

-- Turns a long list of byte values into text, in parts, because a function can take only a limited number of values.
local function to_text(values, count)
    local parts = {}
    for at = 1, count, 4096 do
        parts[#parts + 1] = char(unpack(values, at, math.min(at + 4095, count)))
    end
    return concat(parts)
end

-- ---- Inflate (RFC 1951), for the PNG data ----

local POW = {}
for i = 0, 53 do POW[i] = 2 ^ i end

-- The first value and the number of extra bits of each length code and distance code.
local LEN_BASE, LEN_BITS, DIST_BASE, DIST_BITS = {}, {}, {}, {}
do
    local base = 3
    for i = 0, 27 do
        LEN_BITS[i] = i < 8 and 0 or floor(i / 4) - 1
        LEN_BASE[i] = base
        base = base + POW[LEN_BITS[i]]
    end
    LEN_BASE[28], LEN_BITS[28] = 258, 0
    base = 1
    for i = 0, 29 do
        DIST_BITS[i] = i < 4 and 0 or floor(i / 2) - 1
        DIST_BASE[i] = base
        base = base + POW[DIST_BITS[i]]
    end
end
local CODE_ORDER = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }

-- Makes a lookup table for a set of Huffman codes. The next `bits` bits of the data give the symbol and its length.
local function huffman(lengths, first, last)
    local bits = 1
    for i = first, last do bits = math.max(bits, lengths[i]) end
    local symbols, sizes, code, full = {}, {}, 0, POW[bits]
    for size = 1, bits do
        for i = first, last do
            if lengths[i] == size then
                local reversed, rest = 0, code
                for _ = 1, size do
                    reversed = reversed * 2 + rest % 2
                    rest = floor(rest / 2)
                end
                for at = reversed, full - 1, POW[size] do
                    symbols[at], sizes[at] = i - first, size
                end
                code = code + 1
            end
        end
        code = code * 2
    end
    return { symbols = symbols, sizes = sizes, full = full }
end

local function inflate(data, at, pause)
    local out, n = {}, 0
    local buffer, have = 0, 0 -- the bits that are read but not used, in a number with 53 exact bits

    local function fill()
        local a, b, c, d = byte(data, at, at + 3)
        buffer = buffer + ((a or 0) + (b or 0) * 256 + (c or 0) * 65536 + (d or 0) * 16777216) * POW[have]
        have, at = have + 32, at + 4
        if at > #data + 16 then error("the PNG data stops too soon") end
    end
    local function take(count)
        if have < count then fill() end
        local value = buffer % POW[count]
        buffer, have = (buffer - value) / POW[count], have - count
        return value
    end
    local function symbol(codes)
        if have < 15 then fill() end
        local key = buffer % codes.full
        local size = codes.sizes[key] or error("the PNG data has an unknown code")
        buffer, have = floor(buffer / POW[size]), have - size
        return codes.symbols[key]
    end

    local last
    repeat
        last = take(1)
        local kind = take(2)
        if kind == 0 then
            take(have % 8)
            local count = take(16)
            take(16)
            for _ = 1, count do
                n = n + 1
                out[n] = take(8)
            end
        else
            local lengths, literals, distances = {}, 288, 30
            if kind == 1 then
                for i = 1, 288 do lengths[i] = i <= 144 and 8 or i <= 256 and 9 or i <= 280 and 7 or 8 end
                for i = 289, 318 do lengths[i] = 5 end
            elseif kind == 2 then
                literals, distances = take(5) + 257, take(5) + 1
                local count, small = take(4) + 4, {}
                for i = 1, 19 do small[CODE_ORDER[i] + 1] = i <= count and take(3) or 0 end
                local codes = huffman(small, 1, 19)
                while #lengths < literals + distances do
                    local value, times = symbol(codes), 1
                    if value == 16 then
                        value, times = lengths[#lengths], 3 + take(2)
                    elseif value == 17 then
                        value, times = 0, 3 + take(3)
                    elseif value == 18 then
                        value, times = 0, 11 + take(7)
                    end
                    for _ = 1, times do lengths[#lengths + 1] = value end
                end
            else
                error("the PNG data has an unknown block")
            end
            local literal_codes = huffman(lengths, 1, literals)
            local distance_codes = huffman(lengths, literals + 1, literals + distances)
            while true do
                local value = symbol(literal_codes)
                if value < 256 then
                    n = n + 1
                    out[n] = value
                elseif value == 256 then
                    break
                else
                    local length = LEN_BASE[value - 257] + take(LEN_BITS[value - 257])
                    value = symbol(distance_codes)
                    local distance = DIST_BASE[value] + take(DIST_BITS[value])
                    for i = n + 1, n + length do out[i] = out[i - distance] end
                    n = n + length
                end
            end
        end
        pause()
    until last == 1
    return out, n
end

-- ---- PNG ----

-- Reads a 512 x 512 RGBA PNG, the only type that MelSkin has. Returns its pixels as text, four bytes for each pixel.
local function read_png(data, pause)
    if data:sub(1, 8) ~= "\137PNG\r\n\26\n" then error("not a PNG file") end
    local at, parts = 9, {}
    while at < #data do
        local length, kind = be32(data, at), data:sub(at + 4, at + 7)
        if kind == "IHDR" then
            local depth, color, _, _, interlace = byte(data, at + 16, at + 20)
            if be32(data, at + 8) ~= SIZE or be32(data, at + 12) ~= SIZE or depth ~= 8 or color ~= 6 or interlace ~= 0 then
                error("the PNG is not a 512 x 512 RGBA image")
            end
        elseif kind == "IDAT" then
            parts[#parts + 1] = data:sub(at + 8, at + 7 + length)
        end
        at = at + 12 + length
    end

    local raw, count = inflate(concat(parts), 3, pause) -- 3: after the two zlib header bytes
    local stride = SIZE * 4
    if count ~= (stride + 1) * SIZE then error("the PNG has an incorrect size") end
    local rows, above = {}, {}
    for i = -3, stride do above[i] = 0 end
    for y = 0, SIZE - 1 do
        local start = y * (stride + 1) + 1
        local filter, row = raw[start], { [-3] = 0, [-2] = 0, [-1] = 0, [0] = 0 }
        for i = 1, stride do
            local value = raw[start + i]
            if filter == 1 then
                value = value + row[i - 4]
            elseif filter == 2 then
                value = value + above[i]
            elseif filter == 3 then
                value = value + floor((row[i - 4] + above[i]) / 2)
            elseif filter == 4 then
                local a, b, c = row[i - 4], above[i], above[i - 4]
                local pa, pb, pc = b - c, a - c, a + b - c - c
                if pa < 0 then pa = -pa end
                if pb < 0 then pb = -pb end
                if pc < 0 then pc = -pc end
                value = value + (pa <= pb and pa <= pc and a or pb <= pc and b or c)
            end
            row[i] = value % 256
        end
        rows[y + 1] = to_text(row, stride)
        above = row
        if y % 32 == 31 then pause() end
    end
    return concat(rows)
end

-- ---- Colors (the same math as colormap.py) ----

-- Returns a function that gives a gray value a color: black, then the color at `middle`, then white.
local function gradient(middle, color)
    local r, g, b = color[1], color[2], color[3]
    local reds, greens, blues = {}, {}, {}
    for i = 0, 255 do
        local part = i < middle and i / middle or (i - middle) / (255 - middle)
        local function mix(value)
            return floor(i < middle and part * value or value + part * (255 - value))
        end
        reds[i], greens[i], blues[i] = mix(r), mix(g), mix(b)
    end
    return function(red, green, blue)
        local gray = floor((red + green + blue) / 3)
        return reds[gray], greens[gray], blues[gray]
    end
end

-- Returns a function that moves the hue of a color.
local function hue_shift(degrees)
    return function(r, g, b)
        local high, low = math.max(r, g, b), math.min(r, g, b)
        if high == low then return r, g, b end
        local range, hue = high - low
        if r == high then
            hue = (g - b) / range
        elseif g == high then
            hue = 2 + (b - r) / range
        else
            hue = 4 + (r - g) / range
        end
        hue = (hue + degrees / 60) % 6
        local step = floor(hue)
        local up = floor(low + range * (hue - step))
        local down = floor(high - range * (hue - step))
        if step == 0 then return high, up, low end
        if step == 1 then return down, high, low end
        if step == 2 then return low, high, up end
        if step == 3 then return low, down, high end
        if step == 4 then return up, low, high end
        return high, low, down
    end
end

-- Puts a layer on the image. `recolor` changes each color of the layer first.
local function add_layer(image, layer, recolor, pause)
    for at = 1, SIZE * SIZE * 4, 4 do
        local r, g, b, a = byte(layer, at, at + 3)
        if a > 0 then
            r, g, b = recolor(r, g, b)
            local below = image[at + 3] * (255 - a)
            local total = a * 255 + below
            local over, under = a * 255 / total, below / total
            image[at] = floor(r * over + image[at] * under + 0.5)
            image[at + 1] = floor(g * over + image[at + 1] * under + 0.5)
            image[at + 2] = floor(b * over + image[at + 2] * under + 0.5)
            image[at + 3] = floor(total / 255 + 0.5)
        end
        if at % 65536 == 1 then pause() end
    end
end

-- ---- Texture ----

-- Compresses one block of 4 x 4 pixels as BC7 mode 6: two end colors, and for each pixel a step from 0 to 15 between
-- them. `at` is the position of the first pixel, and `stride` is the length of a row.
local function encode_block(image, at, stride)
    -- The smallest and largest value of each channel.
    local r0, g0, b0, a0 = image[at], image[at + 1], image[at + 2], image[at + 3]
    local r1, g1, b1, a1 = r0, g0, b0, a0
    local p, n = {}, 0
    for row = at, at + stride * 3, stride do
        for i = row, row + 12, 4 do
            local r, g, b, a = image[i], image[i + 1], image[i + 2], image[i + 3]
            if r < r0 then r0 = r elseif r > r1 then r1 = r end
            if g < g0 then g0 = g elseif g > g1 then g1 = g end
            if b < b0 then b0 = b elseif b > b1 then b1 = b end
            if a < a0 then a0 = a elseif a > a1 then a1 = a end
            p[n + 1], p[n + 2], p[n + 3], p[n + 4] = r, g, b, a
            n = n + 4
        end
    end
    local low, high = { r0, g0, b0, a0 }, { r1, g1, b1, a1 }

    -- A channel that falls while the main channel rises needs its two ends exchanged.
    local main = 1
    for c = 2, 4 do
        if high[c] - low[c] > high[main] - low[main] then main = c end
    end
    local middle = (low[main] + high[main]) / 2
    for c = 1, 4 do
        if c ~= main and high[c] > low[c] then
            local center, sum = (low[c] + high[c]) / 2, 0
            for i = 0, 60, 4 do sum = sum + (p[i + main] - middle) * (p[i + c] - center) end
            if sum < 0 then low[c], high[c] = high[c], low[c] end
        end
    end

    -- Each end has 7 bits for each channel, and one more bit that all its channels use.
    local bit0, bit1 = low[4] >= 128 and 1 or 0, high[4] >= 128 and 1 or 0
    local e0, e1, d, square = {}, {}, {}, 0
    for c = 1, 4 do
        e0[c] = math.max(0, math.min(127, floor((low[c] - bit0) / 2 + 0.5)))
        e1[c] = math.max(0, math.min(127, floor((high[c] - bit1) / 2 + 0.5)))
        d[c] = (e1[c] * 2 + bit1) - (e0[c] * 2 + bit0)
        square = square + d[c] * d[c]
    end
    local steps = {}
    local x, y, z, w = e0[1] * 2 + bit0, e0[2] * 2 + bit0, e0[3] * 2 + bit0, e0[4] * 2 + bit0
    local dx, dy, dz, dw = d[1], d[2], d[3], d[4]
    local scale = square > 0 and 15 / square or 0
    for i = 0, 15 do
        local o = i * 4
        local step = floor(((p[o + 1] - x) * dx + (p[o + 2] - y) * dy + (p[o + 3] - z) * dz + (p[o + 4] - w) * dw) * scale + 0.5)
        steps[i] = step < 0 and 0 or step > 15 and 15 or step
    end
    -- The format stores only 3 bits for the first step, so it must be less than 8.
    if steps[0] > 7 then
        for i = 0, 15 do steps[i] = 15 - steps[i] end
        e0, e1, bit0, bit1 = e1, e0, bit1, bit0
    end

    -- Bits 0 to 6 are the mode (64). Then there are eight 7-bit values, the two extra bits, and the steps.
    local v = { 64, e0[1], e1[1], e0[2], e1[2], e0[3], e1[3], e0[4], e1[4] }
    local bytes = {}
    for k = 0, 6 do
        bytes[k + 1] = floor(v[k + 1] / POW[k]) + v[k + 2] % POW[k + 1] * POW[7 - k]
    end
    bytes[8] = v[9] + bit0 * 128
    bytes[9] = bit1 + steps[0] * 2 + steps[1] * 16
    for k = 1, 7 do bytes[k + 9] = steps[k * 2] + steps[k * 2 + 1] * 16 end
    return char(unpack(bytes))
end

-- Makes an image with half the width and height. Each pixel is the mean of four pixels.
local function half(image, size)
    local out, n, stride = {}, 0, size * 4
    for y = 0, size - 2, 2 do
        for at = y * stride + 1, y * stride + stride, 8 do
            for i = at, at + 3 do
                n = n + 1
                out[n] = floor((image[i] + image[i + 4] + image[i + stride] + image[i + stride + 4] + 2) / 4)
            end
        end
    end
    return out
end

local function encode_texture(image, pause)
    local parts, size = {}, SIZE
    for mip = 1, MIPS do
        for y = 0, size - 4, 4 do
            for x = 0, size - 4, 4 do
                parts[#parts + 1] = encode_block(image, (y * size + x) * 4 + 1, size * 4)
            end
            pause()
        end
        if mip < MIPS then
            image, size = half(image, size), size / 2
            pause()
        end
    end
    return concat(parts)
end

-- ---- Package ----

local function make_package(name, texture)
    local total = 30 + #texture -- the XNB header (10) and the texture header (20)
    local data = "\173" .. char(#name) .. name .. le(total):reverse()
        .. "XNBw\6\0" .. le(total)
        .. le(28) .. le(SIZE) .. le(SIZE) .. le(MIPS) .. le(#texture) -- 28: BC7
        .. texture .. "\255"
    -- LZ4 data can be one part that is not compressed: its length, then the bytes.
    local rest = #data - 15
    local lz4 = "\240" .. ("\255"):rep(floor(rest / 255)) .. char(rest % 255) .. data
    return le(0x20000007):reverse() .. "\1" .. le(#lz4):reverse() .. lz4
end

-- ---- The full job ----

-- options: base (the name of a dress, or nil), dress and hair ({ r, g, b } or nil), bright, arm (degrees or nil).
-- read_file(name) returns the bytes of a MelSkin file. pause() is called often, so the caller can let the game run.
-- Returns the bytes of the package, and the pixels for the tests.
local layers = {}
local function build(options, read_file, pause)
    pause = pause or no_pause
    local function layer(name)
        -- Keep each layer, because the next change of color uses it again. One layer is 1 MB.
        layers[name] = layers[name] or read_png(read_file(name), pause)
        return layers[name]
    end

    local base, image = layer((options.base or "None") .. ".png"), {}
    for at = 1, #base, 4096 do
        for i, value in ipairs({ byte(base, at, at + 4095) }) do image[at + i - 1] = value end
    end
    if options.dress then
        add_layer(image, layer(options.bright and "dress-bright.png" or "dress.png"), gradient(options.bright and 130 or 110, options.dress), pause)
    end
    if options.hair then add_layer(image, layer("hair.png"), gradient(166, options.hair), pause) end
    if options.arm then add_layer(image, layer("arm.png"), hue_shift(options.arm), pause) end
    return make_package("zerp-MelSkinCustom\\custom", encode_texture(image, pause)), image
end

return { build = build, to_text = to_text, PACKAGE_SIZE = 350883 }
