-- Builds one package outside the game: lua5.2 tests/run.lua DATA-FOLDER OUTPUT-FOLDER [base=Azure] [dress=r,g,b] [hair=r,g,b] [arm=degrees] [crown=degrees] [feet=degrees] [bright=1]
local data, out = arg[1], arg[2]
local colormap = dofile((arg[0]:match("^(.*)/tests/[^/]*$") or ".") .. "/src/colormap.lua")
local options = {}
for i = 3, #arg do
    local key, value = arg[i]:match("^(%w+)=(.*)$")
    if key == "dress" or key == "hair" then
        local r, g, b = value:match("^(%d+),(%d+),(%d+)$")
        value = { tonumber(r), tonumber(g), tonumber(b) }
    elseif key == "arm" or key == "crown" or key == "feet" then
        value = tonumber(value)
    end
    options[key] = value
end
local function read_file(name)
    local file = assert(io.open(data .. "/" .. name, "rb"))
    local bytes = file:read("*a")
    file:close()
    return bytes
end
local function write_file(name, bytes)
    local file = assert(io.open(out .. "/" .. name, "wb"))
    file:write(bytes)
    file:close()
end
for pass = 1, 2 do
    local start, before, longest, pauses = os.clock(), os.clock(), 0, 0
    local package, pixels = colormap.build(options, read_file, function()
        local now = os.clock()
        longest, before, pauses = math.max(longest, now - before), now, pauses + 1
    end)
    print(("pass %d: %.2f s, longest step %.0f ms, %d steps, %d bytes"):format(pass, os.clock() - start, longest * 1000, pauses, #package))
    assert(#package == colormap.PACKAGE_SIZE)
    write_file("custom.pkg", package)
    write_file("custom.rgba", pixels())
end
print(("memory: %.0f MB"):format(collectgarbage("count") / 1024))
