-- Defold's zlib.deflate emits an RFC 1950 stream. Gzip uses the same
-- RFC 1951 payload with an RFC 1952 header, CRC-32 and original byte count.
local crc_table

local function crc32(data)
    local bxor, rshift, band = bit.bxor, bit.rshift, bit.band
    if not crc_table then
        crc_table = {}
        for byte = 0, 255 do
            local crc = byte
            for _ = 1, 8 do
                local shifted = rshift(crc, 1)
                crc = band(crc, 1) == 0 and shifted or bxor(shifted, 0xedb88320)
            end
            crc_table[byte] = crc
        end
    end
    local crc = -1
    for index = 1, #data do
        local key = band(bxor(crc, data:byte(index)), 255)
        crc = bxor(rshift(crc, 8), crc_table[key])
    end
    return bit.bnot(crc)
end

local function little_endian(value)
    return string.char(value % 256, math.floor(value / 256) % 256,
        math.floor(value / 65536) % 256, math.floor(value / 16777216) % 256)
end

return function(data)
    local compressed = zlib.deflate(data)
    return "\031\139\008\000\000\000\000\000\000\255" .. compressed:sub(3, -5)
        .. little_endian(crc32(data)) .. little_endian(#data)
end
