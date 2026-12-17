---@meta _
---@diagnostic disable
-- Builds MelSkin's custom color package in plain Lua 5.2. It does the job of zerp's colormap.py and pkg_builder.py
-- (https://github.com/adi1998/MelSkinHelper, MIT) without a program or a library. This file does not use the game,
-- so tests/ can run it alone.

local byte, char, floor = string.byte, string.char, math.floor
-- In the game, ENVY replaces these two functions of `table` with versions in Lua. The time of its `unpack` grows with the
-- square of the number of values, which made the first build five times slower. The raw versions are the usual ones.
local concat, unpack = table.rawconcat or table.concat, table.rawunpack or table.unpack

local SIZE = 512
local MIPS = 6
-- Change this number when the same options give a different package, or when the data of a part changes. Then the files
-- in the cache are not used again.
local FORMAT = 2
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
    local out, n, next_pause = {}, 0, 0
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
                if n >= next_pause then
                    pause()
                    next_pause = n + 8192
                end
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
-- Returns the pixels of a 512 x 512 PNG file with 8 bits for each value: 4 bytes for each pixel (RGBA), or 1 byte if
-- `gray` is true. A gray image is only for a mask.
local function read_png(data, pause, gray)
    if data:sub(1, 8) ~= "\137PNG\r\n\26\n" then error("not a PNG file") end
    local at, parts = 9, {}
    local step = gray and 1 or 4
    while at < #data do
        local length, kind = be32(data, at), data:sub(at + 4, at + 7)
        if kind == "IHDR" then
            local depth, color, _, _, interlace = byte(data, at + 16, at + 20)
            if be32(data, at + 8) ~= SIZE or be32(data, at + 12) ~= SIZE or depth ~= 8 or color ~= (gray and 0 or 6)
                or interlace ~= 0 then
                error(gray and "the PNG is not a 512 x 512 gray image" or "the PNG is not a 512 x 512 RGBA image")
            end
        elseif kind == "IDAT" then
            parts[#parts + 1] = data:sub(at + 8, at + 7 + length)
        end
        at = at + 12 + length
    end

    local raw, count = inflate(concat(parts), 3, pause) -- 3: after the two zlib header bytes
    local stride = SIZE * step
    if count ~= (stride + 1) * SIZE then error("the PNG has an incorrect size") end
    local rows, above = {}, {}
    for i = -3, stride do above[i] = 0 end
    for y = 0, SIZE - 1 do
        local start = y * (stride + 1) + 1
        local filter, row = raw[start], { [-3] = 0, [-2] = 0, [-1] = 0, [0] = 0 }
        for i = 1, stride do
            local value = raw[start + i]
            if filter == 1 then
                value = value + row[i - step]
            elseif filter == 2 then
                value = value + above[i]
            elseif filter == 3 then
                value = value + floor((row[i - step] + above[i]) / 2)
            elseif filter == 4 then
                local a, b, c = row[i - step], above[i], above[i - step]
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
        if y % 4 == 3 then pause() end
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

-- Returns a function that moves the hue of a color. The steps are the same as colorsys.rgb_to_hsv and hsv_to_rgb in
-- Python, in the same order, so the floating point results are also the same. Each value is then cut to an integer, as
-- int() does. Thus a gray pixel can also change by 1.
local function hue_shift(degrees)
    degrees = degrees < 0 and -floor(-degrees) or floor(degrees)
    local shift = ((degrees + 360) % 360) / 360
    local max, min = math.max, math.min
    return function(red, green, blue)
        local r, g, b = red / 255, green / 255, blue / 255
        local high, low = max(r, g, b), min(r, g, b)
        if low == high then
            local v = floor(high * 255)
            return v, v, v
        end
        local range = high - low
        local s = range / high
        local rc, gc, bc = (high - r) / range, (high - g) / range, (high - b) / range
        local h
        if r == high then
            h = bc - gc
        elseif g == high then
            h = 2.0 + rc - bc
        else
            h = 4.0 + gc - rc
        end
        h = ((h / 6.0) % 1.0 + shift) % 1
        local i = floor(h * 6.0)
        local f = (h * 6.0) - i
        local p, q, t = high * (1.0 - s), high * (1.0 - s * f), high * (1.0 - s * (1.0 - f))
        i = i % 6
        if i == 0 then r, g, b = high, t, p
        elseif i == 1 then r, g, b = q, high, p
        elseif i == 2 then r, g, b = p, high, t
        elseif i == 3 then r, g, b = p, q, high
        elseif i == 4 then r, g, b = t, p, high
        else r, g, b = high, p, q end
        return floor(r * 255), floor(g * 255), floor(b * 255)
    end
end

-- ---- Texture ----

-- Compresses one block of 4 x 4 pixels as BC7 mode 6: two end colors, and for each pixel a step from 0 to 15 between
-- them. `p` has the 64 values of the block.
local function encode_block(p)
    -- The smallest and largest value of each channel.
    local r0, g0, b0, a0 = p[1], p[2], p[3], p[4]
    local r1, g1, b1, a1 = r0, g0, b0, a0
    for i = 5, 61, 4 do
        local r, g, b, a = p[i], p[i + 1], p[i + 2], p[i + 3]
        if r < r0 then r0 = r elseif r > r1 then r1 = r end
        if g < g0 then g0 = g elseif g > g1 then g1 = g end
        if b < b0 then b0 = b elseif b > b1 then b1 = b end
        if a < a0 then a0 = a elseif a > a1 then a1 = a end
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

-- ---- Blocks ----

-- A layer changes only about one of eight blocks of the texture. So the mod keeps the base dress with its blocks already
-- compressed, and for each new color it makes only the changed blocks. A block has a number: 0 is the top left block, and
-- the numbers go along each row.

-- Returns the 64 values of one block. `pixels` is an image as text, and `size` is its width.
local function read_block(pixels, size, number)
    local across = size / 4
    local stride = size * 4
    local at = floor(number / across) * 4 * stride + number % across * 16 + 1
    local p = { byte(pixels, at, at + 15) }
    for i = 16, 48, 16 do
        at = at + stride
        p[i + 1], p[i + 2], p[i + 3], p[i + 4], p[i + 5], p[i + 6], p[i + 7], p[i + 8], p[i + 9], p[i + 10], p[i + 11],
            p[i + 12], p[i + 13], p[i + 14], p[i + 15], p[i + 16] = byte(pixels, at, at + 15)
    end
    return p
end

-- Makes an image with half the width and height. Each pixel is the mean of four pixels.
local function half(pixels, size, pause)
    local rows, stride = {}, size * 4
    for y = 0, size - 2, 2 do
        local top = { byte(pixels, y * stride + 1, (y + 1) * stride) }
        local bottom = { byte(pixels, (y + 1) * stride + 1, (y + 2) * stride) }
        local out, n = {}, 0
        for at = 1, stride, 8 do
            for i = at, at + 3 do
                n = n + 1
                out[n] = floor((top[i] + top[i + 4] + bottom[i] + bottom[i + 4] + 2) / 4)
            end
        end
        rows[#rows + 1] = to_text(out, n)
        if y % 16 == 14 then pause() end
    end
    return concat(rows)
end

-- Makes the data of a base dress: the pixels of all the mips, then the compressed blocks of all the mips.
local function make_base(png, pause)
    local pixels, size = read_png(png, pause), SIZE
    local images, textures = {}, {}
    for mip = 1, MIPS do
        local blocks = {}
        for number = 0, (size / 4) ^ 2 - 1 do
            blocks[number + 1] = encode_block(read_block(pixels, size, number))
            if number % 32 == 31 then pause() end
        end
        images[mip], textures[mip] = pixels, concat(blocks)
        if mip < MIPS then pixels, size = half(pixels, size, pause), size / 2 end
    end
    return concat(images) .. concat(textures)
end

-- Makes the data of a layer: for each block that has a visible pixel, its number (2 bytes) and its pixels (64 bytes).
-- If there is a mask (a gray PNG), its values replace the alpha values of the layer, as putalpha does in Python.
local LAYER_STEP = 66
local function make_layer(png, pause, mask)
    local pixels, parts = read_png(png, pause), {}
    if mask then
        local alpha, mixed = read_png(mask, pause, true), {}
        for at = 1, SIZE * SIZE, 4096 do
            local values = { byte(pixels, at * 4 - 3, (at + 4095) * 4) }
            local a = { byte(alpha, at, at + 4095) }
            for i = 1, #a do values[i * 4] = a[i] end
            mixed[#mixed + 1] = to_text(values, #values)
            pause()
        end
        pixels = concat(mixed)
    end
    for number = 0, (SIZE / 4) ^ 2 - 1 do
        local p = read_block(pixels, SIZE, number)
        for i = 4, 64, 4 do
            if p[i] > 0 then
                parts[#parts + 1] = char(number % 256, floor(number / 256), unpack(p, 1, 64))
                break
            end
        end
        if number % 128 == 127 then pause() end
    end
    return concat(parts)
end

-- Divides the data of a base dress into the mips.
local function split_base(data)
    local base, at = { images = {}, textures = {} }, 1
    local function take(list, bytes_for_pixel)
        for mip = 1, MIPS do
            local length = (SIZE / POW[mip - 1]) ^ 2 * bytes_for_pixel
            list[mip] = data:sub(at, at + length - 1)
            at = at + length
        end
    end
    take(base.images, 4)
    take(base.textures, 1)
    return base
end

-- Divides by 255 as Pillow does: ((x >> 8) + x) >> 8.
local function div255(x)
    return floor((floor(x / 256) + x) / 256)
end

-- Puts a layer on the blocks. `recolor` changes each color of the layer first. `blocks` gets the blocks that change.
local function add_layer(blocks, base, layer, recolor, pause)
    for at = 1, #layer, LAYER_STEP do
        local low, high = byte(layer, at, at + 1)
        local number = low + high * 256
        local p, over_p = blocks[number], { byte(layer, at + 2, at + LAYER_STEP - 1) }
        if not p then
            p = read_block(base.images[1], SIZE, number)
            blocks[number] = p
        end
        for i = 1, 61, 4 do
            local a = over_p[i + 3]
            if a > 0 then
                -- The integer steps of alpha_composite in Pillow (libImaging/AlphaComposite.c), with 7 extra bits.
                local r, g, b = recolor(over_p[i], over_p[i + 1], over_p[i + 2])
                local total = a * 255 + p[i + 3] * (255 - a)
                local over = floor(a * 8323200 / total) -- 8323200 = 255 * 255 * 128
                local under = 32640 - over -- 32640 = 255 * 128
                p[i] = floor(div255(r * over + p[i] * under + 16384) / 128)
                p[i + 1] = floor(div255(g * over + p[i + 1] * under + 16384) / 128)
                p[i + 2] = floor(div255(b * over + p[i + 2] * under + 16384) / 128)
                p[i + 3] = div255(total + 128)
            end
        end
        if at % (LAYER_STEP * 64) == 1 then pause() end
    end
end

-- Returns the compressed mip of the base dress, with the changed blocks in place of the old ones.
local function replace_blocks(texture, blocks, numbers, pause)
    local parts, done = {}, 0
    for i, number in ipairs(numbers) do
        parts[#parts + 1] = texture:sub(done * 16 + 1, number * 16)
        parts[#parts + 1] = encode_block(blocks[number])
        done = number + 1
        if i % 32 == 0 then pause() end
    end
    parts[#parts + 1] = texture:sub(done * 16 + 1)
    return concat(parts)
end

-- Returns the changed blocks of the next mip. `size` is the width of the mip that `blocks` is from, and `next_image` has
-- the next mip of the base dress. A block becomes one quarter of a block.
local function half_blocks(blocks, numbers, size, next_image, pause)
    local out, across = {}, size / 4
    for i, number in ipairs(numbers) do
        local p, x, y = blocks[number], number % across, floor(number / across)
        local target = floor(y / 2) * across / 2 + floor(x / 2)
        local q = out[target]
        if not q then
            q = read_block(next_image, size / 2, target)
            out[target] = q
        end
        local corner = y % 2 * 32 + x % 2 * 8
        for row = 0, 1 do
            for column = 0, 1 do
                local from, to = row * 32 + column * 8, corner + row * 16 + column * 4
                for c = 1, 4 do
                    q[to + c] = floor((p[from + c] + p[from + c + 4] + p[from + c + 16] + p[from + c + 20] + 2) / 4)
                end
            end
        end
        if i % 64 == 0 then pause() end
    end
    return out
end

local function sorted_numbers(blocks)
    local numbers = {}
    for number in pairs(blocks) do numbers[#numbers + 1] = number end
    table.sort(numbers)
    return numbers
end

-- ---- The full job ----

-- read_file(name) returns the bytes of a MelSkin file. pause() is called often, so the caller can let the game run.
-- store (optional) keeps the parts between two starts of the game: store.load(name, pause) returns the data of a part or
-- nil, and store.save(name, data, pause) keeps it.
--
-- A part is the data that make_base or make_layer makes from one or two PNG files. It does not change with the colors.
-- The mod keeps each part in memory: 1.7 MB for a base dress, and 0.1 MB for a layer. store gets the list of the files
-- too, so it can find out if they changed.
local parts = {}
local function part(name, files, make, read_file, pause, store)
    if not parts[name] then
        local data = store and store.load(name, files, pause)
        if not data then
            data = make(read_file(files[1]), pause, files[2] and read_file(files[2]))
            if store then store.save(name, files, data, pause) end
        end
        parts[name] = make == make_base and split_base(data) or data
    end
    return parts[name]
end

-- The layers, in the order of MelSkin 1.24.0: the gradients (dress, hair), then the hue changes (arm, crown), then the
-- hue changes with a mask (feet). Each layer has the name of its part and its files.
local LAYERS = {
    dress = { "dress.png" },
    ["dress-bright"] = { "dress-bright.png" },
    hair = { "hair.png" },
    arm = { "arm.png" },
    crown = { "crown.png" },
    feet = { "None.png", "feet_mask.png" },
}

-- options: base (the name of a dress, or nil), dress and hair ({ r, g, b } or nil), bright, and arm, crown and feet
-- (degrees or nil). Returns the name of the base dress, and a list of layers with their names and colors.
local function plan(options)
    local layers = {}
    local function add(name, color, recolor)
        layers[#layers + 1] = { name = name, files = LAYERS[name], color = color, recolor = recolor }
    end
    if options.dress then
        local name, middle = "dress", 110
        if options.bright then name, middle = "dress-bright", 130 end
        add(name, concat(options.dress, ","), gradient(middle, options.dress))
    end
    if options.hair then add("hair", concat(options.hair, ","), gradient(166, options.hair)) end
    for _, name in ipairs({ "arm", "crown", "feet" }) do
        if options[name] then add(name, tostring(options[name]), hue_shift(options[name])) end
    end
    return options.base or "None", layers
end

-- Returns a text that is different for each different package. stamp(name) returns a text that changes with the PNG file.
local function key(options, stamp)
    local base, layers = plan(options)
    local words = { "package", FORMAT, base, stamp(base .. ".png") }
    for _, layer in ipairs(layers) do
        words[#words + 1] = layer.name .. "=" .. layer.color
        for _, file in ipairs(layer.files) do words[#words + 1] = stamp(file) end
    end
    return concat(words, " ")
end

-- Returns the bytes of the package. Also returns a function that gives all the pixels, for the tests.
local function build(options, read_file, pause, store)
    pause = pause or no_pause
    local base_name, layers = plan(options)
    local base, blocks = part(base_name, { base_name .. ".png" }, make_base, read_file, pause, store), {}
    for _, layer in ipairs(layers) do
        add_layer(blocks, base, part(layer.name, layer.files, make_layer, read_file, pause, store), layer.recolor, pause)
    end

    local full_size, textures, size = blocks, {}, SIZE
    for mip = 1, MIPS do
        local numbers = sorted_numbers(blocks)
        textures[mip] = replace_blocks(base.textures[mip], blocks, numbers, pause)
        if mip < MIPS then
            blocks, size = half_blocks(blocks, numbers, size, base.images[mip + 1], pause), size / 2
        end
    end
    return make_package("zerp-MelSkinCustom\\custom", concat(textures)), function()
        local rows = {}
        for number = 0, (SIZE / 4) ^ 2 - 1 do
            local p = full_size[number] or read_block(base.images[1], SIZE, number)
            local first = floor(number / (SIZE / 4)) * 4
            for row = 0, 3 do
                local line = first + row + 1
                rows[line] = (rows[line] or "") .. char(unpack(p, row * 16 + 1, row * 16 + 16))
            end
        end
        return concat(rows)
    end
end

-- Makes the parts before they are necessary, so the first change of color is quick.
local function prepare(read_file, pause, store)
    part("None", { "None.png" }, make_base, read_file, pause, store)
    for _, name in ipairs({ "dress", "dress-bright", "hair", "arm", "crown", "feet" }) do
        part(name, LAYERS[name], make_layer, read_file, pause, store)
    end
end

return { build = build, prepare = prepare, key = key, FORMAT = FORMAT, PACKAGE_SIZE = 350883 }
