-- Reads a zip held in memory: stored and deflated entries, each checked against its size and CRC-32.
local bit = require("bit")

local M = {}

local band, bor, bxor, lshift, rshift = bit.band, bit.bor, bit.bxor, bit.lshift, bit.rshift
local byte, char = string.byte, string.char

local CRC = {}
for i = 0, 255 do
  local c = i
  for _ = 1, 8 do c = band(c, 1) ~= 0 and bxor(rshift(c, 1), 0xEDB88320) or rshift(c, 1) end
  CRC[i] = c
end

function M.crc32(s)
  local c = -1
  for i = 1, #s do c = bxor(rshift(c, 8), CRC[band(bxor(c, byte(s, i)), 0xFF)]) end
  return bxor(c, -1) % 4294967296
end

local LENGTH_BASE = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 }
local LENGTH_EXTRA = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 }
local DIST_BASE = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 }
local DIST_EXTRA = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 }
local CODE_ORDER = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }

-- A canonical Huffman table from code lengths held at 0..n-1.
local function table_of(lengths, n)
  local count, offset, symbol = {}, {}, {}
  for len = 0, 15 do count[len] = 0 end
  for i = 0, n - 1 do count[lengths[i]] = count[lengths[i]] + 1 end
  local left = 1
  for len = 1, 15 do
    left = left * 2 - count[len]
    if left < 0 then error("over-subscribed code") end
  end
  offset[1] = 0
  for len = 1, 14 do offset[len + 1] = offset[len] + count[len] end
  for i = 0, n - 1 do
    local len = lengths[i]
    if len ~= 0 then
      symbol[offset[len]] = i
      offset[len] = offset[len] + 1
    end
  end
  return { count = count, symbol = symbol }
end

local fixed_lengths, fixed_distances

local function fixed()
  if not fixed_lengths then
    local l, d = {}, {}
    for i = 0, 143 do l[i] = 8 end
    for i = 144, 255 do l[i] = 9 end
    for i = 256, 279 do l[i] = 7 end
    for i = 280, 287 do l[i] = 8 end
    for i = 0, 29 do d[i] = 5 end
    fixed_lengths, fixed_distances = table_of(l, 288), table_of(d, 30)
  end
  return fixed_lengths, fixed_distances
end

-- Raw deflate data in `s` from `pos`, as text of at most `limit` bytes; throws on damaged data.
local function inflate(s, pos, limit)
  local out, n = {}, 0
  local hold, held = 0, 0

  local function bits(k)
    if k == 0 then return 0 end
    while held < k do
      local b = byte(s, pos)
      if not b then error("cut short") end
      pos = pos + 1
      hold = bor(hold, lshift(b, held))
      held = held + 8
    end
    local v = band(hold, lshift(1, k) - 1)
    hold = rshift(hold, k)
    held = held - k
    return v
  end

  local function decode(t)
    local count, symbol = t.count, t.symbol
    local code, first, index = 0, 0, 0
    for len = 1, 15 do
      if held == 0 then
        hold = byte(s, pos)
        if not hold then error("cut short") end
        pos = pos + 1
        held = 8
      end
      code = code + band(hold, 1)
      hold = rshift(hold, 1)
      held = held - 1
      local c = count[len]
      if code - c < first then return symbol[index + code - first] end
      index = index + c
      first = (first + c) * 2
      code = code * 2
    end
    error("bad code")
  end

  local function block(lengths, distances)
    while true do
      local sym = decode(lengths)
      if sym < 256 then
        n = n + 1
        out[n] = sym
      elseif sym == 256 then
        return
      else
        sym = sym - 256
        if sym > 29 then error("bad length") end
        local len = LENGTH_BASE[sym] + bits(LENGTH_EXTRA[sym])
        local d = decode(distances) + 1
        if d > 30 then error("bad distance") end
        local dist = DIST_BASE[d] + bits(DIST_EXTRA[d])
        if dist > n then error("distance before the start") end
        for _ = 1, len do
          n = n + 1
          out[n] = out[n - dist]
        end
      end
      if n > limit then error("too large") end
    end
  end

  while true do
    local last, kind = bits(1), bits(2)
    if kind == 0 then
      hold, held = 0, 0
      local a, b, c, d = byte(s, pos, pos + 3)
      if not d then error("cut short") end
      local len = a + b * 256
      if len + c + d * 256 ~= 0xFFFF then error("bad stored block") end
      pos = pos + 4
      if n + len > limit or pos + len - 1 > #s then error("bad stored block") end
      for i = pos, pos + len - 1 do
        n = n + 1
        out[n] = byte(s, i)
      end
      pos = pos + len
    elseif kind == 1 then
      block(fixed())
    elseif kind == 2 then
      local nlen, ndist, ncode = bits(5) + 257, bits(5) + 1, bits(4) + 4
      if nlen > 286 or ndist > 30 then error("bad counts") end
      local lengths = {}
      for i = 0, 18 do lengths[i] = 0 end
      for i = 1, ncode do lengths[CODE_ORDER[i]] = bits(3) end
      local codes = table_of(lengths, 19)
      lengths = {}
      local i = 0
      while i < nlen + ndist do
        local sym = decode(codes)
        if sym < 16 then
          lengths[i] = sym
          i = i + 1
        else
          local value, times = 0, 0
          if sym == 16 then
            if i == 0 then error("repeat with nothing before it") end
            value, times = lengths[i - 1], 3 + bits(2)
          elseif sym == 17 then
            times = 3 + bits(3)
          else
            times = 11 + bits(7)
          end
          if i + times > nlen + ndist then error("too many lengths") end
          for _ = 1, times do
            lengths[i] = value
            i = i + 1
          end
        end
      end
      if lengths[256] == 0 then error("no end of block") end
      local distances = {}
      for k = 0, ndist - 1 do distances[k] = lengths[nlen + k] end
      block(table_of(lengths, nlen), table_of(distances, ndist))
    else
      error("bad block")
    end
    if last == 1 then break end
  end

  local parts = {}
  for i = 1, n, 2048 do parts[#parts + 1] = char(unpack(out, i, math.min(i + 2047, n))) end
  return table.concat(parts)
end

local function u16(s, p)
  local a, b = byte(s, p, p + 1)
  return a + b * 256
end

local function u32(s, p)
  local a, b, c, d = byte(s, p, p + 3)
  return a + b * 256 + c * 65536 + d * 16777216
end

-- The files of a zip as { name, body }, or nil and "bad-zip"; `limit` is the most bytes they may unpack to.
function M.read(data, limit)
  local ok, files = pcall(function()
    local dir
    for p = #data - 21, math.max(1, #data - 65556), -1 do
      if u32(data, p) == 0x06054b50 then
        dir = p
        break
      end
    end
    if not dir then error("no directory") end
    local count, at = u16(data, dir + 10), u32(data, dir + 16) + 1
    local out, total = {}, 0
    for _ = 1, count do
      if u32(data, at) ~= 0x02014b50 then error("bad entry") end
      local flags, method = u16(data, at + 8), u16(data, at + 10)
      local crc, size = u32(data, at + 16), u32(data, at + 24)
      local name_len, extra_len, note_len = u16(data, at + 28), u16(data, at + 30), u16(data, at + 32)
      local header = u32(data, at + 42) + 1
      local name = data:sub(at + 46, at + 45 + name_len)
      at = at + 46 + name_len + extra_len + note_len
      -- A folder has an entry of its own in some zips.
      if name:sub(-1) ~= "/" then
        if band(flags, 1) ~= 0 then error("encrypted") end
        if u32(data, header) ~= 0x04034b50 then error("bad header") end
        local start = header + 30 + u16(data, header + 26) + u16(data, header + 28)
        total = total + size
        if total > limit then error("too large") end
        local body
        if method == 0 then
          body = data:sub(start, start + size - 1)
        elseif method == 8 then
          body = inflate(data, start, size)
        else
          error("unknown method")
        end
        if #body ~= size or M.crc32(body) ~= crc then error("damaged") end
        out[#out + 1] = { name = name, body = body }
      end
    end
    return out
  end)
  if not ok then return nil, "bad-zip" end
  return files
end

return M
