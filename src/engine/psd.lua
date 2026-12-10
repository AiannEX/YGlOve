--[[
  psd.lua — load, display and edit Photoshop (.psd / .psb) files in LÖVE 11.x

  Quick start:
      local psd = require("psd")
      local doc = psd.load("card.psd")

      doc:toggle("Attribute/DARK")                -- show/hide a layer (by name or "Group/Layer" path)
      doc:setText("Card Name", "Dark Magician")   -- replace the text of a text layer
      doc:draw(0, 0)                              -- in love.draw (same args as love.graphics.draw)

  See README.md for the full API.
]]

local ffi  = require("ffi")
local bit  = require("bit")
local utf8 = require("utf8")

local lg = love.graphics
local floor, ceil, max, min, sqrt, abs = math.floor, math.ceil, math.max, math.min, math.sqrt, math.abs
local band, rshift = bit.band, bit.rshift

local psd = { _VERSION = "1.0.0" }

-- Options --------------------------------------------------------------------
psd.searchSystemFonts = true   -- look in the OS font folders for fonts used by text layers
psd.fontDirs = { "fonts" }     -- love.filesystem folders scanned for .ttf/.otf files
psd.fallbackFont = nil         -- path to a font used when a text layer's font can't be found
psd.verbose = true             -- print warnings (missing fonts, unsupported features)

local function warn(...)
  if psd.verbose then print("[psd] " .. string.format(...)) end
end

-------------------------------------------------------------------------------
-- String helpers
-------------------------------------------------------------------------------
local function safeChar(cp)
  if cp >= 0xD800 and cp <= 0xDFFF or cp > 0x10FFFF then cp = 0xFFFD end
  return utf8.char(cp)
end

local function utf16be(s)
  local out, n, i = {}, #s, 1
  while i + 1 <= n do
    local c = s:byte(i) * 256 + s:byte(i + 1)
    i = i + 2
    if c >= 0xD800 and c <= 0xDBFF and i + 1 <= n then
      local c2 = s:byte(i) * 256 + s:byte(i + 1)
      if c2 >= 0xDC00 and c2 <= 0xDFFF then
        c = 0x10000 + (c - 0xD800) * 0x400 + (c2 - 0xDC00)
        i = i + 2
      end
    end
    out[#out + 1] = safeChar(c)
  end
  return table.concat(out)
end

local function latin1(s)
  return (s:gsub("[\128-\255]", function(ch) return utf8.char(ch:byte()) end))
end

local function be16(s, i) local a, b = s:byte(i, i + 1); return a * 256 + b end
local function be32(s, i) local a, b, c, d = s:byte(i, i + 3); return ((a * 256 + b) * 256 + c) * 256 + d end

-------------------------------------------------------------------------------
-- Binary reader (big-endian, 0-based positions over a Lua string)
-------------------------------------------------------------------------------
local Reader = {}
Reader.__index = Reader

local function newReader(str)
  return setmetatable({ s = str, p = ffi.cast("const uint8_t*", str), pos = 0, len = #str }, Reader)
end

function Reader:need(n)
  if n < 0 or self.pos + n > self.len then
    error(("psd: unexpected end of data (wanted %d bytes at offset %d of %d)"):format(n, self.pos, self.len), 0)
  end
end
function Reader:u8() self:need(1); local v = self.p[self.pos]; self.pos = self.pos + 1; return v end
function Reader:u16() self:need(2); local p, i = self.p, self.pos; self.pos = i + 2; return p[i] * 256 + p[i + 1] end
function Reader:i16() local v = self:u16(); return v >= 32768 and v - 65536 or v end
function Reader:u32()
  self:need(4); local p, i = self.p, self.pos; self.pos = i + 4
  return ((p[i] * 256 + p[i + 1]) * 256 + p[i + 2]) * 256 + p[i + 3]
end
function Reader:i32() local v = self:u32(); return v >= 2147483648 and v - 4294967296 or v end
function Reader:u64() local hi = self:u32(); return hi * 4294967296 + self:u32() end
function Reader:i64()
  local hi = self:u32(); local lo = self:u32()
  if hi >= 2147483648 then hi = hi - 4294967296 end
  return hi * 4294967296 + lo
end
local dbuf = ffi.new("uint8_t[8]")
local dptr = ffi.cast("double*", dbuf)
function Reader:f64()
  self:need(8); local p, i = self.p, self.pos
  for k = 0, 7 do dbuf[k] = p[i + 7 - k] end
  self.pos = i + 8
  return dptr[0]
end
function Reader:bytes(n)
  self:need(n)
  local s = self.s:sub(self.pos + 1, self.pos + n)
  self.pos = self.pos + n
  return s
end
function Reader:peek(n) return self.s:sub(self.pos + 1, self.pos + n) end
function Reader:skip(n) self:need(n); self.pos = self.pos + n end

-------------------------------------------------------------------------------
-- Action descriptors (used by text layers)
-------------------------------------------------------------------------------
local function readUnicode(r)
  local n = r:u32()
  return (utf16be(r:bytes(n * 2)):gsub("%z+$", ""))
end
local function readKey(r)
  local n = r:u32()
  return r:bytes(n == 0 and 4 or n)
end

local readDescriptor
local function readValue(r, t)
  if t == "Objc" or t == "GlbO" then return readDescriptor(r)
  elseif t == "VlLs" then
    local n, l = r:u32(), {}
    for k = 1, n do l[k] = readValue(r, r:bytes(4)) end
    return l
  elseif t == "doub" then return r:f64()
  elseif t == "UntF" then r:skip(4); return r:f64()
  elseif t == "UnFl" then
    r:skip(4); local n, l = r:u32(), {}
    for k = 1, n do l[k] = r:f64() end
    return l
  elseif t == "TEXT" then return readUnicode(r)
  elseif t == "enum" then local ty = readKey(r); return { type = ty, value = readKey(r) }
  elseif t == "long" then return r:i32()
  elseif t == "comp" then return r:i64()
  elseif t == "bool" then return r:u8() ~= 0
  elseif t == "type" or t == "GlbC" then local nm = readUnicode(r); return { name = nm, class = readKey(r) }
  elseif t == "alis" or t == "tdta" or t == "Pth " then return r:bytes(r:u32())
  elseif t == "obj " then
    local n, l = r:u32(), {}
    for k = 1, n do
      local it = r:bytes(4)
      local e = { form = it }
      if it == "prop" then e.name = readUnicode(r); e.class = readKey(r); e.key = readKey(r)
      elseif it == "Clss" then e.name = readUnicode(r); e.class = readKey(r)
      elseif it == "Enmr" then e.name = readUnicode(r); e.class = readKey(r); e.type = readKey(r); e.value = readKey(r)
      elseif it == "rele" then e.name = readUnicode(r); e.class = readKey(r); e.value = r:u32()
      elseif it == "Idnt" or it == "indx" then e.value = r:u32()
      elseif it == "name" then e.name = readUnicode(r); e.class = readKey(r); e.value = readUnicode(r)
      else error("psd: unknown reference type " .. it) end
      l[k] = e
    end
    return l
  end
  error("psd: unknown descriptor value type '" .. tostring(t) .. "'")
end

function readDescriptor(r)
  local d = { _name = readUnicode(r), _class = readKey(r) }
  local n = r:u32()
  for _ = 1, n do
    local key = readKey(r)
    d[key] = readValue(r, r:bytes(4))
  end
  return d
end

-------------------------------------------------------------------------------
-- EngineData (the PostScript-like text engine blob inside text layers)
-------------------------------------------------------------------------------
local function parseEngineData(s)
  local pos, n = 1, #s
  local function ws() pos = s:find("[^%s]", pos) or n + 1 end
  local value
  local function str()
    pos = pos + 1
    local buf = {}
    while pos <= n do
      local q = s:find("[\\)]", pos)
      if not q then buf[#buf + 1] = s:sub(pos); pos = n + 1; break end
      buf[#buf + 1] = s:sub(pos, q - 1)
      if s:sub(q, q) == "\\" then buf[#buf + 1] = s:sub(q + 1, q + 1); pos = q + 2
      else pos = q + 1; break end
    end
    local raw = table.concat(buf)
    if raw:sub(1, 2) == "\254\255" then return utf16be(raw:sub(3)) end
    return latin1(raw)
  end
  function value()
    ws()
    if pos > n then return nil end
    local c = s:sub(pos, pos)
    if c == "<" and s:sub(pos, pos + 1) == "<<" then
      pos = pos + 2
      local d = {}
      while true do
        ws()
        if pos > n then break end
        if s:sub(pos, pos + 1) == ">>" then pos = pos + 2; break end
        if s:sub(pos, pos) == "/" then
          local name = s:match("^/([^%s%[%]<>%(%)/]*)", pos)
          pos = pos + 1 + #name
          d[name] = value()
        else
          pos = pos + 1
        end
      end
      return d
    elseif c == "[" then
      pos = pos + 1
      local a = {}
      while true do
        ws()
        if pos > n then break end
        if s:sub(pos, pos) == "]" then pos = pos + 1; break end
        local before = pos
        a[#a + 1] = value()
        if pos == before then pos = pos + 1 end
      end
      return a
    elseif c == "(" then
      return str()
    elseif c == "/" then
      local name = s:match("^/([^%s%[%]<>%(%)/]*)", pos)
      pos = pos + 1 + #name
      return name
    else
      local tok = s:match("^[^%s%[%]<>%(%)/]+", pos)
      if not tok then pos = pos + 1; return nil end
      pos = pos + #tok
      if tok == "true" then return true elseif tok == "false" then return false end
      return tonumber(tok) or tok
    end
  end
  return value()
end

-------------------------------------------------------------------------------
-- Pixel decoding
-------------------------------------------------------------------------------
local function unpackbits(p, pos, srcEnd, out, outLen)
  local o = 0
  while o < outLen and pos < srcEnd do
    local n = p[pos]; pos = pos + 1
    if n < 128 then
      local cnt = n + 1
      if cnt > outLen - o then cnt = outLen - o end
      if pos + cnt > srcEnd then cnt = srcEnd - pos end
      if cnt <= 0 then break end
      ffi.copy(out + o, p + pos, cnt)
      pos = pos + n + 1; o = o + cnt
    elseif n > 128 then
      if pos >= srcEnd then break end
      local cnt = 257 - n
      if cnt > outLen - o then cnt = outLen - o end
      ffi.fill(out + o, cnt, p[pos])
      pos = pos + 1; o = o + cnt
    end
  end
  if o < outLen then ffi.fill(out + o, outLen - o, 0) end
end

local fbuf = ffi.new("uint8_t[4]")
local fptr = ffi.cast("float*", fbuf)

-- Convert one decoded row (any depth) into 8-bit samples at out[o .. o+w-1]
local function emitRow(depth, src, out, o, w)
  if depth == 8 then
    ffi.copy(out + o, src, w)
  elseif depth == 16 then
    for x = 0, w - 1 do out[o + x] = src[x * 2] end
  elseif depth == 32 then
    for x = 0, w - 1 do
      local i = x * 4
      fbuf[3], fbuf[2], fbuf[1], fbuf[0] = src[i], src[i + 1], src[i + 2], src[i + 3]
      local v = fptr[0]
      v = v <= 0 and 0 or (v >= 1 and 1 or v ^ (1 / 2.2))
      out[o + x] = floor(v * 255 + 0.5)
    end
  elseif depth == 1 then
    for x = 0, w - 1 do
      out[o + x] = band(src[rshift(x, 3)], rshift(0x80, band(x, 7))) ~= 0 and 0 or 255
    end
  end
end

-- Decode one channel plane. `r.p + pos` points at its compression marker
-- (unless `comp` is given, for the merged image where compression is shared).
local function decodePlane(doc, r, pos, len, w, h, comp, rleCounts)
  local out = ffi.new("uint8_t[?]", max(1, w * h))
  if w <= 0 or h <= 0 then return out end
  local p, depth = r.p, doc.depth
  local dpos, dend = pos, min(pos + len, r.len)
  if not comp then
    if dpos + 2 > dend then return out end
    comp = p[dpos] * 256 + p[dpos + 1]
    dpos = dpos + 2
  end
  local rowBytes = depth == 1 and ceil(w / 8) or w * (depth / 8)
  local row = ffi.new("uint8_t[?]", rowBytes)

  if comp == 0 then
    for y = 0, h - 1 do
      local s = dpos + y * rowBytes
      if s + rowBytes > dend then break end
      emitRow(depth, p + s, out, y * w, w)
    end
  elseif comp == 1 then
    local cs = doc.psb and 4 or 2
    local counts = rleCounts or dpos
    local data = rleCounts and dpos or dpos + h * cs
    for y = 0, h - 1 do
      local ci = counts + y * cs
      if ci + cs > r.len then break end
      local c = cs == 2 and (p[ci] * 256 + p[ci + 1])
        or (((p[ci] * 256 + p[ci + 1]) * 256 + p[ci + 2]) * 256 + p[ci + 3])
      unpackbits(p, data, min(data + c, r.len), row, rowBytes)
      data = data + c
      emitRow(depth, row, out, y * w, w)
    end
  elseif comp == 2 or comp == 3 then
    local ok, raw = pcall(love.data.decompress, "string", "zlib", r.s:sub(dpos + 1, dend))
    if not ok then warn("zip decompression failed: %s", tostring(raw)); return out end
    local rp = ffi.cast("const uint8_t*", raw)
    local tmp = ffi.new("uint8_t[?]", rowBytes)
    for y = 0, h - 1 do
      local s = y * rowBytes
      if s + rowBytes > #raw then break end
      ffi.copy(row, rp + s, rowBytes)
      if comp == 3 then
        if depth == 16 then
          local prev = row[0] * 256 + row[1]
          for x = 1, w - 1 do
            local v = band(row[x * 2] * 256 + row[x * 2 + 1] + prev, 0xFFFF)
            row[x * 2], row[x * 2 + 1] = rshift(v, 8), band(v, 255)
            prev = v
          end
        else
          for x = 1, rowBytes - 1 do row[x] = band(row[x] + row[x - 1], 255) end
          if depth == 32 then -- bytes are stored as 4 planes per row
            for x = 0, w - 1 do
              tmp[x * 4], tmp[x * 4 + 1], tmp[x * 4 + 2], tmp[x * 4 + 3] = row[x], row[w + x], row[2 * w + x], row[3 * w + x]
            end
            ffi.copy(row, tmp, rowBytes)
          end
        end
      end
      emitRow(depth, row, out, y * w, w)
    end
    raw = nil
  else
    warn("unknown compression type %d", comp)
  end
  return out
end

local function imageDataPtr(id)
  if id.getFFIPointer then return ffi.cast("uint8_t*", id:getFFIPointer()) end
  return ffi.cast("uint8_t*", id:getPointer())
end

-- planes: [0..n] color planes, [-1] alpha (ffi uint8 arrays of w*h)
local function planesToImageData(doc, planes, w, h)
  local id = love.image.newImageData(w, h, "rgba8")
  local d = imageDataPtr(id)
  local n = w * h
  local function put(plane, k, const)
    if plane then for i = 0, n - 1 do d[i * 4 + k] = plane[i] end
    else for i = 0, n - 1 do d[i * 4 + k] = const end end
  end
  local mode = doc.colorMode
  if mode == 3 then
    put(planes[0], 0, 0); put(planes[1], 1, 0); put(planes[2], 2, 0)
  elseif mode == 4 then
    local C, M, Y, K = planes[0], planes[1], planes[2], planes[3]
    for i = 0, n - 1 do
      local k = K and K[i] or 255 -- stored inverted: 255 = no ink
      d[i * 4]     = floor((C and C[i] or 255) * k / 255)
      d[i * 4 + 1] = floor((M and M[i] or 255) * k / 255)
      d[i * 4 + 2] = floor((Y and Y[i] or 255) * k / 255)
    end
  elseif mode == 2 and doc.palette then
    local pal, P = doc.palette, planes[0]
    for i = 0, n - 1 do
      local v = P and P[i] or 0
      d[i * 4], d[i * 4 + 1], d[i * 4 + 2] = pal[v * 3], pal[v * 3 + 1], pal[v * 3 + 2]
    end
  else -- grayscale, duotone, bitmap
    put(planes[0], 0, 0); put(planes[0], 1, 0); put(planes[0], 2, 0)
  end
  put(planes[-1], 3, 255)
  return id
end

local function maskImageData(plane, w, h)
  local id = love.image.newImageData(w, h, "rgba8")
  local d = imageDataPtr(id)
  for i = 0, w * h - 1 do
    local v = plane[i]
    d[i * 4], d[i * 4 + 1], d[i * 4 + 2], d[i * 4 + 3] = v, v, v, 255
  end
  return id
end

-------------------------------------------------------------------------------
-- Blend modes
-------------------------------------------------------------------------------
local BLEND_KEYS = {
  ["norm"] = "normal", ["diss"] = "dissolve", ["dark"] = "darken", ["mul "] = "multiply",
  ["idiv"] = "colorBurn", ["lbrn"] = "linearBurn", ["dkCl"] = "darkerColor", ["lite"] = "lighten",
  ["scrn"] = "screen", ["div "] = "colorDodge", ["lddg"] = "linearDodge", ["lgCl"] = "lighterColor",
  ["over"] = "overlay", ["sLit"] = "softLight", ["hLit"] = "hardLight", ["vLit"] = "vividLight",
  ["lLit"] = "linearLight", ["pLit"] = "pinLight", ["hMix"] = "hardMix", ["diff"] = "difference",
  ["smud"] = "exclusion", ["fsub"] = "subtract", ["fdiv"] = "divide", ["hue "] = "hue",
  ["sat "] = "saturation", ["colr"] = "color", ["lum "] = "luminosity", ["pass"] = "passThrough",
}
local BLEND_INDEX = {
  normal = 0, dissolve = 0, multiply = 1, screen = 2, overlay = 3, darken = 4, lighten = 5,
  colorDodge = 6, colorBurn = 7, hardLight = 8, softLight = 9, difference = 10, exclusion = 11,
  linearDodge = 12, linearBurn = 13, vividLight = 14, linearLight = 15, pinLight = 16, hardMix = 17,
  subtract = 18, divide = 19, hue = 20, saturation = 21, color = 22, luminosity = 23,
  darkerColor = 24, lighterColor = 25, passThrough = 0,
}
psd.blendModes = BLEND_INDEX

local SHADER_SRC = [[
extern Image src;
extern vec4 srcRect;
extern vec2 docSize;
extern float opacity;
extern float mode;
extern float clipMode;
extern float srcPremul;
extern Image maskTex;
extern vec4 maskRect;
extern float maskDefault;
extern float hasMask;

float lum(vec3 c) { return dot(c, vec3(0.3, 0.59, 0.11)); }
vec3 clipColor(vec3 c) {
  float l = lum(c);
  float n = min(min(c.r, c.g), c.b);
  float x = max(max(c.r, c.g), c.b);
  if (n < 0.0) c = l + (c - l) * l / (l - n);
  if (x > 1.0) c = l + (c - l) * (1.0 - l) / (x - l);
  return c;
}
vec3 setLum(vec3 c, float l) { return clipColor(c + (l - lum(c))); }
float satOf(vec3 c) { return max(max(c.r, c.g), c.b) - min(min(c.r, c.g), c.b); }
vec3 setSat(vec3 c, float s) {
  float mx = max(max(c.r, c.g), c.b);
  float mn = min(min(c.r, c.g), c.b);
  if (mx > mn) return (c - mn) * s / (mx - mn);
  return vec3(0.0);
}
float dodge(float b, float s) { if (b <= 0.0) return 0.0; if (s >= 1.0) return 1.0; return min(1.0, b / (1.0 - s)); }
float burn(float b, float s) { if (b >= 1.0) return 1.0; if (s <= 0.0) return 0.0; return 1.0 - min(1.0, (1.0 - b) / s); }
float hardl(float b, float s) { return s <= 0.5 ? b * 2.0 * s : 1.0 - (1.0 - b) * (1.0 - (2.0 * s - 1.0)); }
float softl(float b, float s) {
  if (s <= 0.5) return b - (1.0 - 2.0 * s) * b * (1.0 - b);
  float d = b <= 0.25 ? ((16.0 * b - 12.0) * b + 4.0) * b : sqrt(b);
  return b + (2.0 * s - 1.0) * (d - b);
}
float vivid(float b, float s) { return s <= 0.5 ? burn(b, 2.0 * s) : dodge(b, 2.0 * (s - 0.5)); }
float pinl(float b, float s) { return s <= 0.5 ? min(b, 2.0 * s) : max(b, 2.0 * s - 1.0); }
float divi(float b, float s) { if (s <= 0.0) return b <= 0.0 ? 0.0 : 1.0; return min(1.0, b / s); }
#define PER(f) vec3(f(b.r, s.r), f(b.g, s.g), f(b.b, s.b))

vec3 blendFn(vec3 b, vec3 s) {
  if (mode < 0.5) return s;
  if (mode < 1.5) return b * s;
  if (mode < 2.5) return b + s - b * s;
  if (mode < 3.5) return vec3(hardl(s.r, b.r), hardl(s.g, b.g), hardl(s.b, b.b));
  if (mode < 4.5) return min(b, s);
  if (mode < 5.5) return max(b, s);
  if (mode < 6.5) return PER(dodge);
  if (mode < 7.5) return PER(burn);
  if (mode < 8.5) return PER(hardl);
  if (mode < 9.5) return PER(softl);
  if (mode < 10.5) return abs(b - s);
  if (mode < 11.5) return b + s - 2.0 * b * s;
  if (mode < 12.5) return min(vec3(1.0), b + s);
  if (mode < 13.5) return max(vec3(0.0), b + s - 1.0);
  if (mode < 14.5) return PER(vivid);
  if (mode < 15.5) return clamp(b + 2.0 * s - 1.0, 0.0, 1.0);
  if (mode < 16.5) return PER(pinl);
  if (mode < 17.5) return step(1.0, b + s);
  if (mode < 18.5) return max(vec3(0.0), b - s);
  if (mode < 19.5) return PER(divi);
  if (mode < 20.5) return setLum(setSat(s, satOf(b)), lum(b));
  if (mode < 21.5) return setLum(setSat(b, satOf(s)), lum(b));
  if (mode < 22.5) return setLum(s, lum(b));
  if (mode < 23.5) return setLum(b, lum(s));
  if (mode < 24.5) return (s.r + s.g + s.b) < (b.r + b.g + b.b) ? s : b;
  return (s.r + s.g + s.b) > (b.r + b.g + b.b) ? s : b;
}

vec4 effect(vec4 vcolor, Image dst, vec2 uv, vec2 sc) {
  vec4 b = Texel(dst, uv);
  vec2 p = uv * docSize;
  vec2 suv = (p - srcRect.xy) / srcRect.zw;
  vec4 s = vec4(0.0);
  if (suv.x >= 0.0 && suv.y >= 0.0 && suv.x < 1.0 && suv.y < 1.0) {
    s = Texel(src, suv);
    if (srcPremul > 0.5 && s.a > 0.0) s.rgb /= s.a;
  }
  float m = 1.0;
  if (hasMask > 0.5) {
    vec2 muv = (p - maskRect.xy) / maskRect.zw;
    if (muv.x >= 0.0 && muv.y >= 0.0 && muv.x < 1.0 && muv.y < 1.0) m = Texel(maskTex, muv).r;
    else m = maskDefault;
  }
  float as = s.a * opacity * m;
  vec3 cs = mix(s.rgb, clamp(blendFn(b.rgb, s.rgb), 0.0, 1.0), b.a);
  float ao;
  vec3 co;
  if (clipMode > 0.5) {
    ao = b.a;
    co = as * cs + (1.0 - as) * b.rgb;
  } else {
    ao = as + b.a * (1.0 - as);
    co = as * cs + (1.0 - as) * b.a * b.rgb;
    co = ao > 0.0 ? co / ao : vec3(0.0);
  }
  return vec4(co, ao);
}
]]

-------------------------------------------------------------------------------
-- Fonts
-------------------------------------------------------------------------------
local fontRegistry = {}   -- normalized name -> path (string) or FileData
local fontFileData = {}   -- path -> FileData
local fontCache, fontCacheCount = {}, 0
local systemScanned, gameDirsScanned = false, false
local warnedFonts = {}

local function normFontName(n) return (tostring(n):lower():gsub("[%s%-_,]", "")) end

local function sfntNames(readAt)
  local hdr = readAt(0, 12)
  if not hdr or #hdr < 12 then return nil end
  local base = 0
  if hdr:sub(1, 4) == "ttcf" then
    base = be32(hdr, 9) -- offset of first font (after tag, version)
    local o = readAt(12, 4); if not o or #o < 4 then return nil end
    base = be32(o, 1)
    hdr = readAt(base, 12)
    if not hdr or #hdr < 12 then return nil end
  end
  local numTables = be16(hdr, 5)
  local dir = readAt(base + 12, numTables * 16)
  if not dir or #dir < numTables * 16 then return nil end
  for i = 0, numTables - 1 do
    if dir:sub(i * 16 + 1, i * 16 + 4) == "name" then
      local off, len = be32(dir, i * 16 + 9), be32(dir, i * 16 + 13)
      local t = readAt(off, len)
      if not t or #t < 6 then return nil end
      local count, strOff = be16(t, 3), be16(t, 5)
      local names = {}
      for k = 0, count - 1 do
        local o = 7 + k * 12
        if o + 11 > #t then break end
        local plat, lang, nid = be16(t, o), be16(t, o + 4), be16(t, o + 6)
        local l, so = be16(t, o + 8), be16(t, o + 10)
        if nid == 1 or nid == 2 or nid == 4 or nid == 6 or nid == 16 or nid == 17 then
          local raw = t:sub(strOff + so + 1, strOff + so + l)
          local str = (plat == 0 or plat == 3) and utf16be(raw) or latin1(raw)
          local english = (plat == 3 and lang == 0x409) or (plat == 1 and lang == 0)
          if english or not names[nid] then names[nid] = str end
        end
      end
      return names
    end
  end
end

local fontAliases = {}     -- full names / family+style names -> path (lower priority than PostScript names)

local function registerNames(names, path)
  if not names then return false end
  local function alias(n) if n and n ~= "" then local k = normFontName(n); fontAliases[k] = fontAliases[k] or path end end
  if names[6] and names[6] ~= "" then
    local k = normFontName(names[6])
    fontRegistry[k] = fontRegistry[k] or path
  end
  alias(names[4])
  if names[1] then alias(names[1] .. (names[2] or "")); if (names[2] or "Regular") == "Regular" then alias(names[1]) end end
  if names[16] then alias(names[16] .. (names[17] or "")) end
  return true
end

local function isFontFile(p) local e = p:lower():match("%.(%w+)$"); return e == "ttf" or e == "otf" or e == "ttc" end

--- Register a font file under its internal names (PostScript name, full name, family+style).
-- `path` may be a love.filesystem path or an absolute OS path.
function psd.addFontFile(path)
  local ok, res = pcall(function()
    if love.filesystem.getInfo(path, "file") then
      local f = love.filesystem.newFile(path, "r")
      local names = sfntNames(function(o, n) f:seek(o); return f:read(n) end)
      f:close()
      return registerNames(names, path)
    end
    local f = io.open(path, "rb")
    if not f then return false end
    local names = sfntNames(function(o, n) f:seek("set", o); return f:read(n) end)
    f:close()
    return registerNames(names, path)
  end)
  -- also register by file name
  local base = path:match("([^/\\]+)%.%w+$")
  if base then fontAliases[normFontName(base)] = fontAliases[normFontName(base)] or path end
  return ok and res
end

--- Register every font in a love.filesystem folder (recursively).
function psd.addFontDir(dir)
  local items = love.filesystem.getDirectoryItems(dir)
  for _, it in ipairs(items) do
    local p = dir .. "/" .. it
    local info = love.filesystem.getInfo(p)
    if info and info.type == "directory" then psd.addFontDir(p)
    elseif isFontFile(p) then psd.addFontFile(p) end
  end
end

--- Explicitly map a font name used in the PSD (e.g. "MatrixSmallCaps") to a font file.
function psd.setFont(name, path) fontRegistry[normFontName(name)] = path end

local function scanSystemFonts()
  systemScanned = true
  local files = {}
  local function collect(cmd)
    local ok, h = pcall(io.popen, cmd)
    if not ok or not h then return end
    for line in h:lines() do
      line = line:gsub("[\r\n]+$", "")
      if isFontFile(line) then files[#files + 1] = line end
    end
    h:close()
  end
  if love.system.getOS() == "Windows" then
    local win = os.getenv("WINDIR") or "C:\\Windows"
    collect('dir /b /s "' .. win .. '\\Fonts\\*.*" 2>nul')
    local la = os.getenv("LOCALAPPDATA")
    if la then collect('dir /b /s "' .. la .. '\\Microsoft\\Windows\\Fonts\\*.*" 2>nul') end
  elseif love.system.getOS() == "OS X" then
    collect('find /Library/Fonts /System/Library/Fonts ~/Library/Fonts -type f 2>/dev/null')
  else
    collect('find /usr/share/fonts /usr/local/share/fonts ~/.fonts ~/.local/share/fonts -type f 2>/dev/null')
  end
  for _, f in ipairs(files) do psd.addFontFile(f) end
end

local function resolveFontPath(name)
  if not gameDirsScanned then
    gameDirsScanned = true
    for _, d in ipairs(psd.fontDirs) do
      if love.filesystem.getInfo(d, "directory") then psd.addFontDir(d) end
    end
  end
  if not name then return nil end
  -- a font file path given directly (e.g. setTextStyle{font = "fonts/x.ttf"})
  if isFontFile(name) then
    if love.filesystem.getInfo(name, "file") then return name end
    local f = io.open(name, "rb")
    if f then f:close(); return name end
  end
  local key = normFontName(name)
  if fontRegistry[key] or fontAliases[key] then return fontRegistry[key] or fontAliases[key] end
  if psd.searchSystemFonts and not systemScanned then scanSystemFonts() end
  return fontRegistry[key] or fontAliases[key]
end

-- something love.graphics.newFont / love.font.newRasterizer accept
local function fontSource(path)
  if type(path) ~= "string" or love.filesystem.getInfo(path, "file") then return path end
  local fd = fontFileData[path]
  if not fd then
    local f = assert(io.open(path, "rb"))
    local s = f:read("*a"); f:close()
    fd = love.filesystem.newFileData(s, path:match("[^/\\]+$") or "font.ttf")
    fontFileData[path] = fd
  end
  return fd
end

local function loadFont(path, px) return lg.newFont(fontSource(path), px) end

-- Height of the letter "d" as a fraction of the font size. Photoshop places the first
-- line of paragraph text so that this height touches the top of the text box.
local inkAscentCache = {}
local function inkAscent(name)
  local path = resolveFontPath(name) or psd.fallbackFont
  local key = tostring(path or "__default")
  local v = inkAscentCache[key]
  if v then return v end
  local ok, res = pcall(function()
    local rast = path and love.font.newRasterizer(fontSource(path), 200) or love.font.newRasterizer(200)
    local _, by = rast:getGlyphData("d"):getBearing()
    rast:release()
    return by / 200
  end)
  v = (ok and res and res > 0.2 and res < 1.5) and res or 0.75
  inkAscentCache[key] = v
  return v
end

-- returns font, found(bool)
local function getFont(name, px)
  px = max(1, min(2048, floor(px + 0.5)))
  local path = resolveFontPath(name)
  local key = tostring(path or psd.fallbackFont or "__default") .. "@" .. px
  local f = fontCache[key]
  if f then return f, path ~= nil end
  if path then
    local ok, res = pcall(loadFont, path, px)
    if ok then f = res else warn("could not load font %s (%s)", tostring(path), tostring(res)); path = nil end
  end
  if not path and name and not warnedFonts[name] then
    warnedFonts[name] = true
    warn("font '%s' not found - using fallback. Use psd.setFont(%q, 'path/to/font.ttf') or put it in a fonts/ folder.", name, name)
  end
  if not f then
    if psd.fallbackFont then
      local ok, res = pcall(loadFont, psd.fallbackFont, px)
      if ok then f = res end
    end
    f = f or lg.newFont(px)
  end
  if fontCacheCount > 96 then fontCache, fontCacheCount = {}, 0 end
  fontCache[key] = f
  fontCacheCount = fontCacheCount + 1
  return f, path ~= nil
end

-------------------------------------------------------------------------------
-- Text: style runs
-------------------------------------------------------------------------------
local JUSTIFY = { [0] = "left", "right", "center", "justify", "justify", "justify", "justify" }
local SMALL_CAPS_SCALE = 0.7

local function merge(dst, src) if type(src) == "table" then for k, v in pairs(src) do dst[k] = v end end return dst end

local function dig(t, ...)
  for i = 1, select("#", ...) do
    if type(t) ~= "table" then return nil end
    t = t[select(i, ...)]
  end
  return t
end

local function splitChars(s)
  local t = {}
  local ok = pcall(function() for _, cp in utf8.codes(s) do t[#t + 1] = utf8.char(cp) end end)
  if not ok then
    t = {}
    for i = 1, #s do t[i] = latin1(s:sub(i, i)) end
  end
  return t
end

-- Style in "text units" (Photoshop's type coordinate space, before the layer transform)
local function toStyle(d, fonts, para)
  local st = {
    font = fonts[d.Font or 0],
    size = d.FontSize or 12,
    autoLeading = d.AutoLeading ~= false,
    autoLeadingFactor = para.AutoLeading or 1.2,
    leading = d.Leading or 0,
    hscale = d.HorizontalScale or 1,
    vscale = d.VerticalScale or 1,
    tracking = d.Tracking or 0,
    caps = d.FontCaps or 0,           -- 0 normal, 1 small caps, 2 all caps
    fauxBold = d.FauxBold == true,
    baselineShift = d.BaselineShift or 0,
    color = { 0, 0, 0, 1 },
  }
  if d.FontBaseline == 1 or d.FontBaseline == 2 then -- superscript / subscript
    st.baselineShift = st.baselineShift + (d.FontBaseline == 1 and 1 or -1) * st.size * 0.333
    st.size = st.size * 0.583
  end
  local fc = dig(d, "FillColor", "Values")
  if type(fc) == "table" and #fc >= 4 then st.color = { fc[2], fc[3], fc[4], fc[1] } end
  return st
end

local function buildTextInfo(transform, desc)
  local info = {
    transform = transform,
    text = ((desc["Txt "] or ""):gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("\3", "\n")),
    align = "left", lastLineAlign = "left", wordSpacing = { 0.8, 1, 1.33 },
  }
  local fonts, para, normal = {}, {}, {}
  local ok, ed = pcall(parseEngineData, desc.EngineData or "")
  if ok and type(ed) == "table" then
    info.engine = ed
    local E = ed.EngineDict or {}
    local R = ed.ResourceDict or ed.DocumentResources or {}
    for i, f in ipairs(R.FontSet or {}) do fonts[i - 1] = f.Name end
    local sss = R.StyleSheetSet
    if type(sss) == "table" then
      merge(normal, dig(sss[(R.TheNormalStyleSheet or 0) + 1] or sss[1], "StyleSheetData"))
    end
    local pss = R.ParagraphSheetSet
    if type(pss) == "table" then
      merge(para, dig(pss[(R.TheNormalParagraphSheet or 0) + 1] or pss[1], "Properties"))
    end
    merge(para, dig(E, "ParagraphRun", "RunArray", 1, "ParagraphSheet", "Properties"))

    info.runs = {}
    local lengths = dig(E, "StyleRun", "RunLengthArray") or {}
    for i, ra in ipairs(dig(E, "StyleRun", "RunArray") or {}) do
      local d = merge(merge({}, normal), dig(ra, "StyleSheet", "StyleSheetData"))
      info.runs[i] = { length = lengths[i] or 0, style = toStyle(d, fonts, para) }
    end

    local just = para.Justification or 0
    info.align = JUSTIFY[just] or "left"
    info.lastLineAlign = (just == 4 and "right") or (just == 5 and "center") or (just == 6 and "justify") or "left"
    if type(para.WordSpacing) == "table" and #para.WordSpacing >= 3 then info.wordSpacing = para.WordSpacing end

    local shape = dig(E, "Rendered", "Shapes", "Children", 1)
    if shape and shape.ShapeType == 1 then
      local bb = dig(shape, "Cookie", "Photoshop", "BoxBounds")
      if type(bb) == "table" and #bb >= 4 then
        info.box = { x = bb[1], y = bb[2], w = bb[3] - bb[1], h = bb[4] - bb[2] }
      elseif type(desc.bounds) == "table" then
        local b = desc.bounds
        info.box = { x = b.Left or 0, y = b["Top "] or 0, w = (b.Rght or 0) - (b.Left or 0), h = (b.Btom or 0) - (b["Top "] or 0) }
      end
    end
  elseif not ok then
    warn("could not parse text engine data: %s", tostring(ed))
  end
  if not info.runs or #info.runs == 0 then
    info.runs = { { length = math.huge, style = toStyle(normal, fonts, para) } }
  end

  -- style run of every character (run lengths count UTF-16 code units)
  local chars = splitChars(info.text)
  local idx, run, runEnd, pos = {}, 1, info.runs[1].length, 0
  for i, ch in ipairs(chars) do
    while pos >= runEnd and run < #info.runs do run = run + 1; runEnd = runEnd + info.runs[run].length end
    idx[i] = run
    pos = pos + (#ch == 4 and 2 or 1)
  end
  info.chars, info.charRun = chars, idx

  -- the run covering most visible characters
  local count, best = {}, idx[1] or 1
  for i, r in ipairs(idx) do
    if not chars[i]:match("^%s$") then count[r] = (count[r] or 0) + 1 end
  end
  for r, c in pairs(count) do if c > (count[best] or 0) then best = r end end
  info.dominant = best
  info.style = info.runs[best].style
  return info
end

local function isLetter(c) return c:match("^%a$") ~= nil or #c > 1 end

-- Character classes used to carry styles over to edited text.
local function charKeys(chars, i)
  local c = chars[i]
  if c == "\n" then return { "nl", "space" } end
  if c == " " or c == "\t" or c == "\194\160" then return { "space" } end
  if c:match("^%d$") then return { "digit", "letter", "initial" } end
  if isLetter(c) then
    local p = chars[i - 1]
    if not p or not (isLetter(p) or p:match("^%d$") or p == "'" or p == "\226\128\153") then
      return { "initial", "letter" }
    end
    return { "letter", "initial" }
  end
  return { "p:" .. c, "punct", "letter" }
end

-- Map the original style runs onto new text.
--   "auto":  each new character takes the style of the nearest original character of the same kind
--            (word-initial letter, other letter, digit, the same punctuation, space...)
--   "index": by character position;  "first": first run;  "dominant": the most used run
local function mapRuns(info, chars, mode)
  local out, oc, orun = {}, info.chars, info.charRun
  local n, m = #oc, #chars
  if #info.runs == 1 or n == 0 or mode == "first" or mode == "dominant" then
    local r = (mode == "first" and orun[1]) or info.dominant
    for j = 1, m do out[j] = r end
    return out
  end
  if mode == "index" then
    for j = 1, m do out[j] = orun[min(j, n)] end
    return out
  end
  local lists = {}
  local function add(k, p, r)
    local l = lists[k]
    if not l then l = {}; lists[k] = l end
    l[#l + 1] = { p, r }
  end
  for i = 1, n do
    local keys = charKeys(oc, i)
    local p = n > 1 and (i - 1) / (n - 1) or 0
    add(keys[1], p, orun[i])
    if keys[2] == "punct" then add("punct", p, orun[i]) end
  end
  for j = 1, m do
    local p = m > 1 and (j - 1) / (m - 1) or 0
    local r
    for _, k in ipairs(charKeys(chars, j)) do
      local l = lists[k]
      if l then
        local bestD = math.huge
        for _, e in ipairs(l) do
          local d = abs(e[1] - p)
          if d < bestD then bestD, r = d, e[2] end
        end
        break
      end
    end
    out[j] = r or info.dominant
  end
  return out
end

-------------------------------------------------------------------------------
-- Text: layout & drawing
-------------------------------------------------------------------------------
local function measurePart(F, str, n)
  if str == "" then return 0 end
  return (F.font:getWidth(str) + F.track * n) * F.sx
end

local function isSpaceChar(c) return c == " " or c == "\t" or c == "\194\160" end

-- chars: array of display characters; Fs: array of resolved font-styles (one per char)
-- o: { box = {x,y,w,h} | nil, wrap = bool, align, lastAlign, wsMin, fallbackF }
local function layoutRich(chars, Fs, o)
  local box = o.box
  local W = box and box.w or math.huge
  local wsMin = o.wsMin or 1
  local lines = {}

  -- split into paragraphs of char indices
  local paras, cur = {}, { }
  for j = 1, #chars do
    if chars[j] == "\n" then
      cur.nlF = Fs[j]
      paras[#paras + 1] = cur
      cur = {}
    else
      cur[#cur + 1] = j
    end
  end
  paras[#paras + 1] = cur

  for _, para in ipairs(paras) do
    -- tokens: runs of spaces / non-spaces, each made of parts with one style
    local tokens, j = {}, 1
    while j <= #para do
      local sp = isSpaceChar(chars[para[j]])
      local tok = { space = sp, parts = {}, w = 0 }
      while j <= #para and isSpaceChar(chars[para[j]]) == sp do
        local ci = para[j]
        local F = Fs[ci]
        local last = tok.parts[#tok.parts]
        if last and last.F == F then
          last.str = last.str .. chars[ci]; last.n = last.n + 1
        else
          tok.parts[#tok.parts + 1] = { str = chars[ci], F = F, n = 1 }
        end
        j = j + 1
      end
      for _, p in ipairs(tok.parts) do p.w = measurePart(p.F, p.str, p.n); tok.w = tok.w + p.w end
      tokens[#tokens + 1] = tok
    end

    local lineF = Fs[para[1] or 0] or para.nlF or o.fallbackF
    local line = { tokens = {}, wordsW = 0, spaceW = 0, F = lineF }
    local pending = {}
    local function flush(last)
      line.last = last
      lines[#lines + 1] = line
      line = { tokens = {}, wordsW = 0, spaceW = 0, F = lineF }
    end
    for _, tok in ipairs(tokens) do
      if tok.space then
        pending[#pending + 1] = tok
      else
        local pw = 0
        for _, p in ipairs(pending) do pw = pw + p.w end
        if o.wrap and #line.tokens > 0 and line.wordsW + (line.spaceW + pw) * wsMin + tok.w > W + 0.01 then
          flush(false)
          pending = {}
        end
        for _, p in ipairs(pending) do line.tokens[#line.tokens + 1] = p; line.spaceW = line.spaceW + p.w end
        pending = {}
        line.tokens[#line.tokens + 1] = tok
        line.wordsW = line.wordsW + tok.w
      end
    end
    flush(true)
  end

  -- vertical metrics & placement
  local placed = {}
  local x0b, y0b, x1b, y1b = math.huge, math.huge, -math.huge, -math.huge
  local maxW, y, lastDescent = 0, 0, 0
  for k, ln in ipairs(lines) do
    local asc, desc, lead = 0, 0, 0
    for _, tok in ipairs(ln.tokens) do
      for _, p in ipairs(tok.parts) do
        asc = max(asc, p.F.inkAscent + p.F.shift)
        desc = max(desc, p.F.descent - p.F.shift)
        lead = max(lead, p.F.leading)
      end
    end
    if lead == 0 and ln.F then asc, desc, lead = ln.F.inkAscent, ln.F.descent, ln.F.leading end
    if k == 1 then y = box and (box.y + asc) or 0 else y = y + lead end
    lastDescent = desc

    local align = ln.last and (o.align == "justify" and o.lastAlign or o.align) or o.align
    if not box and align == "justify" then align = "left" end
    maxW = max(maxW, ln.wordsW + ln.spaceW * wsMin)
    local spaceScale = 1
    if box then
      if align == "justify" and ln.spaceW > 0 then
        spaceScale = (box.w - ln.wordsW) / ln.spaceW
      elseif ln.wordsW + ln.spaceW > box.w and ln.spaceW > 0 then
        spaceScale = max(wsMin, (box.w - ln.wordsW) / ln.spaceW)
      end
    end
    local width = ln.wordsW + ln.spaceW * spaceScale
    local bx, bw = box and box.x or 0, box and box.w or 0
    local x
    if align == "center" then x = bx + (bw - width) / 2
    elseif align == "right" then x = bx + bw - width
    else x = bx end
    for _, tok in ipairs(ln.tokens) do
      for _, p in ipairs(tok.parts) do
        if tok.space then
          x = x + p.w * spaceScale
        else
          local py = y - p.F.shift
          placed[#placed + 1] = { str = p.str, F = p.F, x = x, y = py }
          x0b, x1b = min(x0b, x), max(x1b, x + p.w)
          y0b, y1b = min(y0b, py - p.F.ascent), max(y1b, py + p.F.descent)
          x = x + p.w
        end
      end
    end
  end
  if #placed == 0 then x0b, y0b, x1b, y1b = 0, 0, 1, 1 end
  local top = box and box.y or y0b
  local height = (y + lastDescent) - top
  if box then x0b, y0b, x1b, y1b = min(x0b, box.x), min(y0b, box.y), max(x1b, box.x + box.w), max(y1b, box.y + box.h) end
  return { placed = placed, bounds = { x0b, y0b, x1b, y1b }, maxWidth = maxW, height = height, lines = #lines }
end

local function drawPart(F, str, x, y)
  local f = F.font
  local bl = f:getBaseline()
  local passes = F.fauxBold and 2 or 1
  for pass = 1, passes do
    local dx = pass == 2 and F.boldOffset or 0
    if F.track == 0 then
      lg.print(str, x + dx, y, 0, F.sx, F.sy, 0, bl)
    else
      local cx, prev = x + dx, nil
      for _, cp in utf8.codes(str) do
        local ch = utf8.char(cp)
        if prev and f.getKerning then cx = cx + f:getKerning(prev, ch) * F.sx end
        lg.print(ch, cx, y, 0, F.sx, F.sy, 0, bl)
        cx = cx + (f:getWidth(ch) + F.track) * F.sx
        prev = ch
      end
    end
  end
end

local function drawPlaced(layout)
  local curFont, curColor
  for _, p in ipairs(layout.placed) do
    if p.F.font ~= curFont then lg.setFont(p.F.font); curFont = p.F.font end
    if p.F.color ~= curColor then
      local c = p.F.color
      lg.setColor(c[1], c[2], c[3], c[4] or 1)
      curColor = c
    end
    drawPart(p.F, p.str, p.x, p.y)
  end
end

local mipmapsSupported
local function canMipmap()
  if mipmapsSupported == nil then
    mipmapsSupported = pcall(function() lg.newCanvas(3, 3, { mipmaps = "auto" }):release() end)
  end
  return mipmapsSupported
end

-------------------------------------------------------------------------------
-- Layer
-------------------------------------------------------------------------------
local Layer = {}
Layer.__index = Layer
psd.Layer = Layer

function Layer:isGroup() return self.kind == "group" end
function Layer:isText() return self.kind == "text" end
function Layer:isVisible() return self.visible end

--- True if this layer and all its parent groups are visible.
function Layer:isEffectivelyVisible()
  local n = self
  while n and not n.isRoot do
    if not n.visible then return false end
    n = n.parent
  end
  return true
end

function Layer:setVisible(v)
  v = not not v
  if self.visible ~= v then self.visible = v; self.doc:_invalidate() end
  return self
end
function Layer:show() return self:setVisible(true) end
function Layer:hide() return self:setVisible(false) end
function Layer:toggle() return self:setVisible(not self.visible) end

function Layer:setOpacity(o) self.opacity = max(0, min(1, o)); self.doc:_invalidate(); return self end
function Layer:getOpacity() return self.opacity end

function Layer:setBlendMode(name)
  assert(BLEND_INDEX[name], "psd: unknown blend mode '" .. tostring(name) .. "'")
  self.blendMode = name; self.doc:_invalidate(); return self
end

function Layer:setMaskEnabled(v)
  if self.mask then self.mask.enabled = not not v; self.doc:_invalidate() end
  return self
end

--- "Group/Sub/Layer"
function Layer:getPath()
  local parts, n = {}, self
  while n and not n.isRoot do table.insert(parts, 1, n.name); n = n.parent end
  return table.concat(parts, "/")
end

--- Children in Photoshop panel order (top first). Only for groups.
function Layer:getChildren()
  local out = {}
  for i = #(self.children or {}), 1, -1 do out[#out + 1] = self.children[i] end
  return out
end

--- Find a descendant of this group (same rules as doc:find).
function Layer:find(query) return self.doc:_find(query, self) end

-- Text ----------------------------------------------------------------------
function Layer:getText() return self.text end
function Layer:getOriginalText() return self.textInfo and self.textInfo.text end

--- Replace the text of a text layer.
-- text: a string, or rich text: { "plain ", { text = "red", color = {1,0,0} }, ... }
--       (segment fields: font, size (document px), color, tracking, hscale, vscale, caps, fauxBold, baselineShift)
-- opts (optional, remembered for later setText calls):
--   fit       = "none" | "shrink" | "squeeze"
--               shrink:  reduce the font size until the text fits maxWidth/maxHeight (box text: the box)
--               squeeze: compress horizontally to maxWidth, no wrapping (good for card names)
--   maxWidth  = width in document pixels (default: the text box, or the layer's original width)
--   maxHeight = height in document pixels (default: the text box height)
--   minScale  = smallest shrink/squeeze factor (default 0.25)
--   runs      = how the original character styles carry over to new text:
--               "auto" (default) | "index" | "first" | "dominant"
--   force     = true to re-render even if the text equals the original
function Layer:setText(text, opts)
  assert(self.kind == "text", "psd: layer '" .. self.name .. "' is not a text layer")
  local segs
  if type(text) == "table" then
    local buf = {}
    segs = {}
    for _, seg in ipairs(text) do
      local str = type(seg) == "table" and tostring(seg.text or seg[1] or "") or tostring(seg)
      str = str:gsub("\r\n", "\n"):gsub("\r", "\n")
      buf[#buf + 1] = str
      segs[#segs + 1] = { n = #splitChars(str), style = type(seg) == "table" and seg or nil }
    end
    text = table.concat(buf)
  else
    text = tostring(text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  end
  if opts then self._opts = merge(merge({}, self._opts), opts) end
  self.text = text
  self._segments = segs
  self._textDirty = true
  self._fxDirty = true
  self._forceText = (opts and opts.force) or self._forceText
  self.doc:_invalidate()
  return self
end

--- Override the text style for the whole layer (all fields optional):
--   font (font name or file path), size (document px; other runs scale proportionally),
--   color {r,g,b[,a]} 0..1, align ("left","center","right","justify"), hscale, vscale,
--   tracking (1/1000 em), leading (document px), caps (0/1/2), fauxBold
function Layer:setTextStyle(style)
  assert(self.kind == "text", "psd: layer '" .. self.name .. "' is not a text layer")
  self._style = merge(self._style or {}, style)
  self._textDirty = true
  self._fxDirty = true
  self._forceText = true
  self.doc:_invalidate()
  return self
end

--- The layer's main text style (sizes in document pixels).
function Layer:getTextStyle()
  if self.kind ~= "text" then return nil end
  local info = self.textInfo
  local st = merge({}, info.style)
  local s = self:_textScale()
  st.size = st.size * s
  st.leading = (st.autoLeading and info.style.size * st.autoLeadingFactor or st.leading) * s
  st.baselineShift = st.baselineShift * s
  st.align = info.align
  st.color = { unpack(st.color) }
  st.box = info.box and { x = info.box.x * s, y = info.box.y * s, w = info.box.w * s, h = info.box.h * s }
  st.runs = #info.runs
  return merge(st, self._style)
end

--- Go back to the original text and the original Photoshop rendering.
function Layer:resetText()
  if self.kind ~= "text" then return self end
  self.text = self.textInfo.text
  self._style, self._opts, self._forceText, self._segments = nil, nil, nil, nil
  if self._textCanvas then self._textCanvas:release(); self._textCanvas = nil end
  self._textDirty = false
  self._fxDirty = true
  self.doc:_invalidate()
  return self
end

function Layer:_textScale()
  local M = self.textInfo.transform
  local s = sqrt(abs(M.xx * M.yy - M.xy * M.yx))
  return s > 1e-6 and s or 1
end

function Layer:_isTextEdited()
  return self.kind == "text" and (self._forceText or self.text ~= self.textInfo.text or not self.image)
end

-- per-character styles (text units) for the current text, with overrides applied
function Layer:_charStyles(chars)
  local info = self.textInfo
  local s = self:_textScale()
  local runIdx
  if self.text == info.text and not self._segments then runIdx = info.charRun
  else runIdx = mapRuns(info, chars, self._opts and self._opts.runs or "auto") end

  local o = self._style
  local domSize = info.style.size
  local cache = {}
  local function resolved(run, seg)
    local key = run .. ":" .. tostring(seg or 0)
    local st = cache[key]
    if st then return st end
    local base = info.runs[run] and info.runs[run].style or info.style
    st = merge({}, base)
    if o then
      if o.font then st.font = o.font end
      if o.size then st.size = base.size * (o.size / s) / domSize end
      if o.color then st.color = o.color end
      if o.hscale then st.hscale = o.hscale end
      if o.vscale then st.vscale = o.vscale end
      if o.tracking then st.tracking = o.tracking end
      if o.caps then st.caps = o.caps end
      if o.fauxBold ~= nil then st.fauxBold = o.fauxBold end
      if o.leading then st.autoLeading = false; st.leading = o.leading / s end
    end
    if seg and seg.style then
      local g = seg.style
      if g.font then st.font = g.font end
      if g.size then st.size = g.size / s end
      if g.color then st.color = g.color end
      if g.hscale then st.hscale = g.hscale end
      if g.vscale then st.vscale = g.vscale end
      if g.tracking then st.tracking = g.tracking end
      if g.caps then st.caps = g.caps end
      if g.fauxBold ~= nil then st.fauxBold = g.fauxBold end
      if g.baselineShift then st.baselineShift = g.baselineShift / s end
    end
    cache[key] = st
    return st
  end

  local styles = {}
  local segs, si, left = self._segments, 1, nil
  if segs then left = segs[1] and segs[1].n or 0 end
  for j = 1, #chars do
    local seg
    if segs then
      while segs[si] and left <= 0 do si = si + 1; left = segs[si] and segs[si].n or 0 end
      seg = segs[si]
      left = left - 1
    end
    styles[j] = resolved(runIdx[j] or info.dominant, seg)
  end
  return styles
end

function Layer:_renderText()
  self._textDirty = false
  local info = self.textInfo
  local M = info.transform
  local s = self:_textScale()
  local o = self._style or {}
  local opts = self._opts or {}

  local chars = splitChars(self.text)
  local styles = self:_charStyles(chars)

  -- apply caps: all caps -> upper; small caps -> lowercase letters become smaller capitals
  local smallVariant = {}
  local disp, dstyles = {}, {}
  for j, c in ipairs(chars) do
    local st = styles[j]
    if st.caps == 2 then c = c:upper()
    elseif st.caps == 1 and c:match("^%l$") then
      c = c:upper()
      local sv = smallVariant[st]
      if not sv then sv = merge({}, st); sv.size = st.size * SMALL_CAPS_SCALE; smallVariant[st] = sv end
      st = sv
    end
    disp[j], dstyles[j] = c, st
  end

  local box = info.box and { x = info.box.x * s, y = info.box.y * s, w = info.box.w * s, h = info.box.h * s }
  local mode = opts.fit or "none"
  local maxW = opts.maxWidth or (box and box.w) or (mode ~= "none" and self.width > 0 and self.width) or nil
  local maxH = opts.maxHeight or (box and box.h) or nil
  local minScale = opts.minScale or 0.25
  local align = o.align or info.align

  -- supersample small text, then let mipmapping downsample it (closer to Photoshop's anti-aliasing)
  local domPx = info.style.size * s * (o.size and o.size / (info.style.size * s) or 1)
  local K = 1
  if canMipmap() then K = max(1, min(4, ceil(48 / max(1, domPx)))) end

  local function build(scale, squeeze)
    local Fcache = {}
    local function getF(st)
      local F = Fcache[st]
      if F then return F end
      local px = st.size * s * scale
      local pxBig = max(1, floor(px * K + 0.5))
      local font = getFont(st.font, pxBig)
      local k = px / pxBig
      F = {
        font = font, sx = st.hscale * k * squeeze, sy = st.vscale * k,
        track = st.tracking / 1000 * pxBig, color = st.color,
        shift = st.baselineShift * s * scale,
        leading = (st.autoLeading and st.size * st.autoLeadingFactor or st.leading) * s * scale,
        ascent = font:getAscent() * st.vscale * k, descent = -font:getDescent() * st.vscale * k,
        inkAscent = inkAscent(st.font) * px * st.vscale,
        fauxBold = st.fauxBold, boldOffset = max(0.4, px * 0.03),
      }
      Fcache[st] = F
      return F
    end
    local Fs = {}
    for j = 1, #disp do Fs[j] = getF(dstyles[j]) end
    local fallbackF = getF(info.style)
    return layoutRich(disp, Fs, {
      box = box, wrap = mode ~= "squeeze", align = align, lastAlign = info.lastLineAlign,
      wsMin = (align == "justify") and info.wordSpacing[1] or 1, fallbackF = fallbackF,
    })
  end

  local function fits(lay)
    if maxW and lay.maxWidth > maxW + 0.5 then return false end
    if maxH and lay.height > maxH + 0.5 then return false end
    return true
  end

  local layout = build(1, 1)
  if mode == "shrink" and not fits(layout) then
    local lo, hi = minScale, 1
    layout = build(lo, 1)
    for _ = 1, 9 do
      local mid = (lo + hi) / 2
      local lay2 = build(mid, 1)
      if fits(lay2) then lo, layout = mid, lay2 else hi = mid end
    end
  elseif mode == "squeeze" and maxW and layout.maxWidth > maxW then
    layout = build(1, max(minScale, maxW / layout.maxWidth))
  end
  self._lastLayout = layout

  -- bounding box in document coordinates
  local b = layout.bounds
  local pad = 3
  local cxs = { b[1] - pad, b[3] + pad, b[3] + pad, b[1] - pad }
  local cys = { b[2] - pad, b[2] - pad, b[4] + pad, b[4] + pad }
  local a, bb, c, d, tx, ty = M.xx / s, M.yx / s, M.xy / s, M.yy / s, M.tx, M.ty
  local dx0, dy0, dx1, dy1 = math.huge, math.huge, -math.huge, -math.huge
  for i = 1, 4 do
    local X = a * cxs[i] + bb * cys[i] + tx
    local Y = c * cxs[i] + d * cys[i] + ty
    dx0, dy0, dx1, dy1 = min(dx0, X), min(dy0, Y), max(dx1, X), max(dy1, Y)
  end
  dx0, dy0 = floor(dx0), floor(dy0)
  local cw = max(1, min(4096, ceil(dx1) - dx0))
  local ch = max(1, min(4096, ceil(dy1) - dy0))

  local cv = self._textCanvas
  if not cv or cv:getWidth() ~= cw * K or cv:getHeight() ~= ch * K then
    if cv then cv:release() end
    if K > 1 then
      cv = lg.newCanvas(cw * K, ch * K, { mipmaps = "auto" })
      cv:setMipmapFilter("linear")
    else
      cv = lg.newCanvas(cw, ch)
    end
    cv:setFilter("linear", "linear")
    self._textCanvas = cv
  end
  self._textRect = { dx0, dy0, cw, ch }

  lg.push("all")
  lg.setCanvas(cv)
  lg.clear(0, 0, 0, 0)
  lg.origin()
  lg.setShader()
  lg.setBlendMode("alpha", "alphamultiply")
  lg.scale(K)
  lg.translate(-dx0, -dy0)
  lg.applyTransform(love.math.newTransform():setMatrix(a, bb, 0, tx, c, d, 0, ty, 0, 0, 1, 0, 0, 0, 0, 1))
  drawPlaced(layout)
  lg.pop()
end
-- Images --------------------------------------------------------------------

--- Replace the layer's pixels with an image (Image/Canvas/any Drawable, or a file path).
-- fit = "cover" (default) | "contain" | "stretch" | "none"
-- rect = {x, y, w, h} area in document pixels (default: the layer's original bounds)
function Layer:setImage(img, fit, rect)
  if type(img) == "string" then img = lg.newImage(img) end
  self._replace = { img = img, fit = fit or "cover", rect = rect }
  self._imageDirty = true
  self._fxDirty = true
  self.doc:_invalidate()
  return self
end

function Layer:resetImage()
  if self._replaceCanvas then self._replaceCanvas:release() end
  self._replace, self._replaceCanvas, self._imageDirty = nil, nil, false
  self._fxDirty = true
  self.doc:_invalidate()
  return self
end

function Layer:_renderImage()
  self._imageDirty = false
  local R = self._replace
  local rect = R.rect or { self.x, self.y, self.width, self.height }
  if rect[3] <= 0 or rect[4] <= 0 then rect = { 0, 0, self.doc.width, self.doc.height } end
  local w, h = max(1, floor(rect[3] + 0.5)), max(1, floor(rect[4] + 0.5))
  local cv = self._replaceCanvas
  if not cv or cv:getWidth() ~= w or cv:getHeight() ~= h then
    if cv then cv:release() end
    cv = lg.newCanvas(w, h)
    self._replaceCanvas = cv
  end
  self._replaceRect = { rect[1], rect[2], w, h }
  local iw, ih = R.img:getDimensions()
  local sx, sy = 1, 1
  if R.fit == "stretch" then sx, sy = w / iw, h / ih
  elseif R.fit == "contain" then sx = min(w / iw, h / ih); sy = sx
  elseif R.fit == "cover" then sx = max(w / iw, h / ih); sy = sx end
  lg.push("all")
  lg.setCanvas(cv)
  lg.clear(0, 0, 0, 0)
  lg.origin()
  lg.setShader()
  lg.setColor(1, 1, 1, 1)
  lg.setBlendMode("alpha", "alphamultiply")
  lg.draw(R.img, w / 2, h / 2, 0, sx, sy, iw / 2, ih / 2)
  lg.pop()
end

-- returns texture, x, y, w, h, premultiplied
function Layer:_getSource()
  if self._replace then
    if self._imageDirty or not self._replaceCanvas then self:_renderImage() end
    local r = self._replaceRect
    return self._replaceCanvas, r[1], r[2], r[3], r[4], true
  end
  if self.kind == "text" and self:_isTextEdited() then
    if self._textDirty or not self._textCanvas then self:_renderText() end
    local r = self._textRect
    return self._textCanvas, r[1], r[2], r[3], r[4], true
  end
  if self.image then return self.image, self.x, self.y, self.width, self.height, false end
  return nil
end

-- Structure -------------------------------------------------------------------

local function insertLayer(doc, parent, opts)
  opts = opts or {}
  assert(parent and parent.children, "psd: new layers can only be added to a group")
  local rect = opts.rect or { 0, 0, doc.width, doc.height }
  local L = setmetatable({
    doc = doc, parent = parent, name = opts.name or "Layer", kind = "pixel",
    visible = opts.visible ~= false, opacity = opts.opacity or 1, fillOpacity = 1,
    clipping = not not opts.clipping, blendMode = opts.blendMode or "normal",
    x = rect[1], y = rect[2], width = rect[3], height = rect[4],
    effectsEnabled = true, _fxDirty = true, added = true,
  }, Layer)
  assert(BLEND_INDEX[L.blendMode], "psd: unknown blend mode '" .. tostring(L.blendMode) .. "'")

  -- children are stored bottom -> top, so "above" a sibling is the next index
  local ch = parent.children
  local at = #ch + 1
  local ref = opts.above or opts.below
  if ref then
    if type(ref) ~= "table" then ref = doc:_find(ref, parent) end
    for i, c in ipairs(ch) do
      if c == ref then at = opts.above and i + 1 or i; break end
    end
  end
  table.insert(ch, at, L)
  if opts.image then L:setImage(opts.image, opts.fit or "stretch", rect) end
  doc:_invalidate()
  return L
end

--- Add a new pixel layer to this group (see Doc:newLayer for opts).
function Layer:newLayer(opts)
  assert(self.kind == "group", "psd: layer '" .. self.name .. "' is not a group")
  return insertLayer(self.doc, self, opts)
end

--- Clip this layer to the layer below it (Photoshop "Create Clipping Mask"), or release it.
function Layer:setClipping(v)
  v = not not v
  if self.clipping ~= v then self.clipping = v; self.doc:_invalidate() end
  return self
end

--- Remove this layer (or group) from the document.
function Layer:remove()
  local p = self.parent
  if p and p.children then
    for i, c in ipairs(p.children) do
      if c == self then table.remove(p.children, i); break end
    end
  end
  if self.added then
    if self._replaceCanvas then self._replaceCanvas:release() end
    if self._fxCanvas then self._fxCanvas:release() end
  end
  self.parent = nil
  self.doc:_invalidate()
  return self
end

function Layer:__tostring()
  return ("psd.Layer(%s %q%s)"):format(self.kind, self.name, self.visible and "" or ", hidden")
end

-------------------------------------------------------------------------------
-- Document
-------------------------------------------------------------------------------
local Doc = {}
Doc.__index = Doc
psd.Document = Doc

function Doc:_invalidate() self.dirty = true end

local function iterNodes(node, fn)
  -- top-to-bottom (Photoshop panel order), depth-first
  local ch = node.children
  if not ch then return end
  for i = #ch, 1, -1 do
    if fn(ch[i]) == false then return false end
    if iterNodes(ch[i], fn) == false then return false end
  end
end

--- All layers and groups, top-to-bottom (as in the Photoshop layers panel).
function Doc:getLayers()
  local out = {}
  iterNodes(self.root, function(n) out[#out + 1] = n end)
  return out
end

--- Top-level layers and groups, top first.
function Doc:getChildren()
  local out, ch = {}, self.root.children
  for i = #ch, 1, -1 do out[#out + 1] = ch[i] end
  return out
end

--- Iterator: for layer in doc:eachLayer() do ... end
function Doc:eachLayer()
  local list, i = self:getLayers(), 0
  return function() i = i + 1; return list[i] end
end

function Doc:getTextLayers()
  local out = {}
  iterNodes(self.root, function(n) if n.kind == "text" then out[#out + 1] = n end end)
  return out
end

function Doc:_find(query, from)
  from = from or self.root
  if type(query) == "table" and getmetatable(query) == Layer then return query end
  if type(query) == "number" then
    local found
    iterNodes(from, function(n) if n.id == query then found = n; return false end end)
    return found
  end
  query = tostring(query)
  local found
  -- exact name
  iterNodes(from, function(n) if n.name == query then found = n; return false end end)
  if found then return found end
  -- path "Group/Sub/Layer". Layer names may themselves contain "/", so match names as prefixes.
  -- The first segment may be at any depth; following segments must be direct children.
  if query:find("/", 1, true) then
    local function matchFrom(node, q)
      local ch = node.children
      if not ch then return nil end
      for i = #ch, 1, -1 do
        local n = ch[i]
        if q == n.name then return n end
        if n.children and q:sub(1, #n.name + 1) == n.name .. "/" then
          local r = matchFrom(n, q:sub(#n.name + 2))
          if r then return r end
        end
      end
    end
    found = matchFrom(from, query)
    if not found then
      iterNodes(from, function(n)
        if n.children then
          local r = matchFrom(n, query)
          if r then found = r; return false end
        end
      end)
    end
    if found then return found end
  end
  -- case-insensitive
  local lq = query:lower()
  iterNodes(from, function(n) if n.name:lower() == lq then found = n; return false end end)
  return found
end

--- Find a layer by name, "Group/Layer" path or numeric layer id. Returns nil if not found.
function Doc:find(query) return self:_find(query) end

--- Like find, but raises an error if the layer doesn't exist.
function Doc:get(query)
  local l = self:_find(query)
  if not l then error(("psd: no layer named '%s' in %s"):format(tostring(query), self.filename or "document"), 2) end
  return l
end

--- All layers whose name matches a Lua pattern.
function Doc:findAll(pattern, plain)
  local out = {}
  iterNodes(self.root, function(n)
    if n.name:find(pattern, 1, plain) then out[#out + 1] = n end
  end)
  return out
end

function Doc:setVisible(q, v) return self:get(q):setVisible(v) end
function Doc:show(q) return self:get(q):show() end
function Doc:hide(q) return self:get(q):hide() end
function Doc:toggle(q) return self:get(q):toggle() end
function Doc:isVisible(q) return self:get(q).visible end
function Doc:setText(q, text, opts) return self:get(q):setText(text, opts) end
function Doc:getText(q) return self:get(q):getText() end
function Doc:setImage(q, img, fit, rect) return self:get(q):setImage(img, fit, rect) end

--- Add a new pixel layer. opts (all optional):
--   parent   = group layer or its name/path (default: the top level of the document)
--   name     = layer name (default "Layer")
--   image    = Image/Canvas/any Drawable, or a file path
--   fit      = how the image fills rect: "stretch" (default) | "cover" | "contain" | "none"
--   rect     = {x, y, w, h} in document pixels (default: the whole document)
--   above / below = sibling layer (or its name) to place the new layer next to (default: top of the group)
--   clipping = true to clip it to the layer below (Photoshop clipping mask)
--   visible, opacity, blendMode
function Doc:newLayer(opts)
  opts = opts or {}
  local parent = opts.parent and self:get(opts.parent) or self.root
  return insertLayer(self, parent, opts)
end

--- Show exactly one layer of a group and hide its siblings (handy for "pick one of" groups).
function Doc:solo(q)
  local l = self:get(q)
  for _, sib in ipairs(l.parent.children) do sib:setVisible(sib == l) end
  l:setVisible(true)
  return l
end

--- Fonts used by text layers: { {name=..., found=bool}, ... }
function Doc:getFonts()
  local seen, out = {}, {}
  for _, l in ipairs(self:getTextLayers()) do
    for _, run in ipairs(l.textInfo.runs) do
      local f = run.style.font
      if f and not seen[f] then
        seen[f] = true
        local path = resolveFontPath(f)
        out[#out + 1] = { name = f, found = path ~= nil, path = path }
      end
    end
  end
  return out
end

--- Print the layer tree to the console.
function Doc:printTree()
  local function rec(node, depth)
    local ch = node.children
    for i = #ch, 1, -1 do
      local n = ch[i]
      local extra = ""
      if n.kind == "text" then extra = "  \"" .. n.text:gsub("\n", "\\n"):sub(1, 50) .. "\"" end
      if n.blendMode ~= "normal" and n.blendMode ~= "passThrough" then extra = extra .. "  [" .. n.blendMode .. "]" end
      if n.opacity < 1 then extra = extra .. ("  %d%%"):format(n.opacity * 100 + 0.5) end
      print(("%s%s %s%s %s%s"):format(string.rep("  ", depth), n.visible and "[x]" or "[ ]",
        n.clipping and "↳ " or "", n.kind, n.name, extra))
      if n.children then rec(n, depth + 1) end
    end
  end
  print(("%s  %dx%d  %d-bit  mode %d"):format(self.filename or "?", self.width, self.height, self.depth, self.colorMode))
  rec(self.root, 0)
end

local function getShader(doc)
  if not doc._shader then
    doc._shader = lg.newShader(SHADER_SRC)
    doc._dummy = lg.newImage(love.image.newImageData(1, 1))
  end
  return doc._shader
end

local function acquire(doc)
  local c = table.remove(doc._pool) or lg.newCanvas(doc.width, doc.height)
  lg.setCanvas(c)
  lg.clear(0, 0, 0, 0)
  return c
end
local function newPair(doc) return { front = acquire(doc), back = acquire(doc), w = doc.width, h = doc.height } end
local function freePair(doc, p) table.insert(doc._pool, p.front); table.insert(doc._pool, p.back) end

local function blendOnto(doc, pair, tex, x, y, w, h, premul, opacity, mode, clip, mask)
  local sh = doc._shader
  sh:send("docSize", { pair.w, pair.h })
  sh:send("src", tex)
  sh:send("srcRect", { x, y, w, h })
  sh:send("opacity", opacity)
  sh:send("mode", mode)
  sh:send("clipMode", clip and 1 or 0)
  sh:send("srcPremul", premul and 1 or 0)
  if mask and mask.enabled then
    sh:send("hasMask", 1)
    sh:send("maskTex", mask.image or doc._dummy)
    if mask.image then sh:send("maskRect", { mask.x, mask.y, mask.w, mask.h })
    else sh:send("maskRect", { -10, -10, 1, 1 }) end
    sh:send("maskDefault", mask.default / 255)
  else
    sh:send("hasMask", 0)
    sh:send("maskTex", doc._dummy)
  end
  lg.setCanvas(pair.back)
  lg.draw(pair.front, 0, 0)
  pair.front, pair.back = pair.back, pair.front
end

local composeChildren

local function drawNode(doc, pair, node, clip, ovOpacity, ovMode)
  local opacity = ovOpacity or node.opacity
  local mode = ovMode or BLEND_INDEX[node.blendMode] or 0
  if node.kind == "group" then
    if node.blendMode == "passThrough" and not clip and not ovMode and opacity >= 1
      and not (node.mask and node.mask.enabled) then
      composeChildren(doc, node.children, pair)
      return
    end
    local tmp = newPair(doc)
    composeChildren(doc, node.children, tmp)
    blendOnto(doc, pair, tmp.front, 0, 0, doc.width, doc.height, false, opacity, mode, clip, node.mask)
    freePair(doc, tmp)
  else
    local tex, x, y, w, h, premul, withFx = node:_getFinalSource()
    if not tex then return end
    -- fill opacity is already applied inside the effects canvas
    blendOnto(doc, pair, tex, x, y, w, h, premul, withFx and opacity or opacity * node.fillOpacity, mode, clip, node.mask)
  end
end

function composeChildren(doc, children, pair)
  local i, n = 1, #children
  while i <= n do
    local base = children[i]
    local j = i + 1
    while j <= n and children[j].clipping do j = j + 1 end
    if base.visible and base.kind ~= "adjustment" then
      local anyClip = false
      for k = i + 1, j - 1 do if children[k].visible then anyClip = true; break end end
      if not anyClip then
        drawNode(doc, pair, base)
      else
        local tmp = newPair(doc)
        drawNode(doc, tmp, base, false, 1, 0)
        for k = i + 1, j - 1 do
          if children[k].visible and children[k].kind ~= "adjustment" then drawNode(doc, tmp, children[k], true) end
        end
        local m = BLEND_INDEX[base.blendMode] or 0
        blendOnto(doc, pair, tmp.front, 0, 0, doc.width, doc.height, false, base.opacity, m, false, nil)
        freePair(doc, tmp)
      end
    end
    i = j
  end
end

-------------------------------------------------------------------------------
-- Layer effects (drop shadow, outer glow, stroke, color overlay, gradient overlay)
-------------------------------------------------------------------------------
local FX_SHADER_SRC = [[
extern vec2 texSize;
extern float fxMode;
extern float radius;
extern vec2 dir;
extern vec2 offset;
extern vec4 fxColor;
extern float spread;
extern Image gradTex;
extern vec4 gradBox;
extern vec4 gradParams; // angle (rad), scale, type (0 linear, 1 radial, 2 reflected, 3 angle, 4 diamond), reverse

float A(Image t, vec2 p) {
  vec2 uv = p / texSize;
  if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) return 0.0;
  return Texel(t, uv).a;
}

vec4 effect(vec4 vc, Image tex, vec2 uv, vec2 sc) {
  vec2 p = uv * texSize;
  if (fxMode < 0.5) {            // dilate: max alpha within a disk (outside stroke)
    float m = 0.0;
    for (int y = -16; y <= 16; y++) {
      for (int x = -16; x <= 16; x++) {
        float d = length(vec2(float(x), float(y)));
        if (d > radius + 0.5) continue;
        m = max(m, A(tex, p + vec2(float(x), float(y))) * clamp(radius + 0.5 - d, 0.0, 1.0));
      }
    }
    return vec4(fxColor.rgb, m * fxColor.a);
  } else if (fxMode < 1.5) {     // erode (inside stroke): alpha * (1 - min alpha within disk)
    float m = 1.0;
    for (int y = -16; y <= 16; y++) {
      for (int x = -16; x <= 16; x++) {
        float d = length(vec2(float(x), float(y)));
        if (d > radius + 0.5) continue;
        m = min(m, mix(1.0, A(tex, p + vec2(float(x), float(y))), clamp(radius + 0.5 - d, 0.0, 1.0)));
      }
    }
    return vec4(fxColor.rgb, A(tex, p) * (1.0 - m) * fxColor.a);
  } else if (fxMode < 2.5) {     // 1D gaussian blur of alpha (with offset)
    float sigma = max(radius / 2.0, 0.5);
    float sum = 0.0;
    float wsum = 0.0;
    for (int i = -64; i <= 64; i++) {
      float fi = float(i);
      if (abs(fi) > radius) continue;
      float w = exp(-fi * fi / (2.0 * sigma * sigma));
      sum += A(tex, p - offset + dir * fi) * w;
      wsum += w;
    }
    return vec4(1.0, 1.0, 1.0, sum / wsum);
  } else if (fxMode < 3.5) {     // colorize alpha, with spread
    float a = A(tex, p);
    a = spread < 0.999 ? clamp(a / (1.0 - spread), 0.0, 1.0) : step(0.004, a);
    return vec4(fxColor.rgb, a * fxColor.a);
  } else {                       // gradient fill, shaped by alpha
    vec2 c = gradBox.xy + gradBox.zw * 0.5;
    vec2 d = vec2(cos(gradParams.x), -sin(gradParams.x));
    vec2 q = p - c;
    float t;
    if (gradParams.z < 0.5) {
      float L = (abs(gradBox.z * d.x) + abs(gradBox.w * d.y)) * 0.5 * gradParams.y;
      t = dot(q, d) / max(2.0 * L, 0.001) + 0.5;
    } else if (gradParams.z < 1.5) {
      float R = max(gradBox.z, gradBox.w) * 0.5 * gradParams.y;
      t = length(q) / max(R, 0.001);
    } else if (gradParams.z < 2.5) {
      float L = (abs(gradBox.z * d.x) + abs(gradBox.w * d.y)) * 0.5 * gradParams.y;
      t = abs(dot(q, d)) / max(L, 0.001);
    } else if (gradParams.z < 3.5) {
      t = fract((atan(-q.y, q.x) - gradParams.x) / 6.2831853);
    } else {
      float R = max(gradBox.z, gradBox.w) * 0.5 * gradParams.y;
      vec2 r = vec2(dot(q, d), dot(q, vec2(-d.y, d.x)));
      t = (abs(r.x) + abs(r.y)) / max(R, 0.001);
    }
    t = clamp(t, 0.0, 1.0);
    if (gradParams.w > 0.5) t = 1.0 - t;
    vec4 g = Texel(gradTex, vec2(t * (255.0 / 256.0) + 0.5 / 256.0, 0.5));
    return vec4(g.rgb, g.a * A(tex, p) * fxColor.a);
  }
}
]]

local fxShader
local function getFxShader()
  if not fxShader then fxShader = lg.newShader(FX_SHADER_SRC) end
  return fxShader
end

function Layer:_hasActiveEffects()
  if not (self.effects and self.effectsEnabled) then return false end
  for _, e in ipairs(self.effects) do if e.enabled then return true end end
  return false
end

--- List of this layer's effects: { {type=..., enabled=..., blendMode=..., opacity=..., ...}, ... }
-- types: "dropShadow", "outerGlow", "stroke", "colorOverlay", "gradientOverlay"
function Layer:getEffects() return self.effects or {} end

--- Turn all effects of this layer on/off (like the eye icon next to "Effects" in Photoshop).
function Layer:setEffectsEnabled(v)
  self.effectsEnabled = not not v
  self._fxDirty = true
  self.doc:_invalidate()
  return self
end

--- Turn a single effect on/off, e.g. layer:setEffectEnabled("stroke", false)
function Layer:setEffectEnabled(fxType, v)
  for _, e in ipairs(self.effects or {}) do if e.type == fxType then e.enabled = not not v end end
  self._fxDirty = true
  self.doc:_invalidate()
  return self
end

--- Change effect parameters, e.g. layer:setEffect("colorOverlay", { color = {1,0,0} })
function Layer:setEffect(fxType, params)
  for _, e in ipairs(self.effects or {}) do
    if e.type == fxType then
      for k, v in pairs(params) do e[k] = v end
      if params.stops then e.gradient = nil end
    end
  end
  self._fxDirty = true
  self.doc:_invalidate()
  return self
end

local function gradientImage(stops, alphaStops)
  local id = love.image.newImageData(256, 1, "rgba8")
  local function sample(list, t, n)
    if #list == 0 then return nil end
    if t <= list[1].pos then return list[1].v end
    if t >= list[#list].pos then return list[#list].v end
    for i = 1, #list - 1 do
      local a, b = list[i], list[i + 1]
      if t >= a.pos and t <= b.pos then
        local lt = (b.pos > a.pos) and (t - a.pos) / (b.pos - a.pos) or 0
        local m = b.mid or 0.5
        if m > 0 and m < 1 then lt = lt < m and 0.5 * lt / m or 0.5 + 0.5 * (lt - m) / (1 - m) end
        if n == 1 then return a.v + (b.v - a.v) * lt end
        return { a.v[1] + (b.v[1] - a.v[1]) * lt, a.v[2] + (b.v[2] - a.v[2]) * lt, a.v[3] + (b.v[3] - a.v[3]) * lt }
      end
    end
    return list[#list].v
  end
  for i = 0, 255 do
    local t = i / 255
    local c = sample(stops, t, 3) or { 0, 0, 0 }
    local a = sample(alphaStops, t, 1) or 1
    id:setPixel(i, 0, c[1], c[2], c[3], a)
  end
  local img = lg.newImage(id)
  img:setFilter("linear", "linear")
  return img
end

local function fxPass(src, dst, mode, params)
  local sh = getFxShader()
  lg.setShader(sh)
  lg.setCanvas(dst)
  lg.clear(0, 0, 0, 0)
  sh:send("texSize", { dst:getWidth(), dst:getHeight() })
  sh:send("fxMode", mode)
  sh:send("radius", params.radius or 0)
  sh:send("dir", params.dir or { 1, 0 })
  sh:send("offset", params.offset or { 0, 0 })
  sh:send("fxColor", params.color or { 0, 0, 0, 1 })
  sh:send("spread", params.spread or 0)
  if mode == 4 then
    sh:send("gradTex", params.grad)
    sh:send("gradBox", params.box)
    sh:send("gradParams", params.gparams)
  end
  lg.draw(src, 0, 0)
end

function Layer:_renderFx()
  self._fxDirty = false
  local doc = self.doc
  local tex, x, y, w, h, premul = self:_getSource()
  if not tex then return end
  getShader(doc)

  -- padding needed around the layer
  local P = 2
  for _, e in ipairs(self.effects) do
    if e.enabled then
      if e.type == "stroke" then P = max(P, (e.size or 0) + 2)
      elseif e.type == "dropShadow" then P = max(P, (e.distance or 0) + (e.size or 0) + 2)
      elseif e.type == "outerGlow" then P = max(P, (e.size or 0) + 2) end
    end
  end
  P = ceil(P)
  local ex, ey = floor(x) - P, floor(y) - P
  local ew, eh = ceil(w) + 2 * P + 1, ceil(h) + 2 * P + 1

  lg.push("all")
  lg.origin()
  lg.setColor(1, 1, 1, 1)
  local function newC() return lg.newCanvas(ew, eh) end
  local function pairC() return { front = newC(), back = newC(), w = ew, h = eh } end
  local function compose(pair, src, opacity, mode, clip)
    lg.setShader(doc._shader)
    lg.setBlendMode("replace", "premultiplied")
    blendOnto(doc, pair, src, 0, 0, ew, eh, false, opacity, BLEND_INDEX[mode] or 0, clip, nil)
  end

  -- content (straight alpha) in effect space
  local content = pairC()
  for _, c in ipairs({ content.front, content.back }) do lg.setCanvas(c); lg.clear(0, 0, 0, 0) end
  lg.setShader(doc._shader)
  lg.setBlendMode("replace", "premultiplied")
  blendOnto(doc, content, tex, x - ex, y - ey, w, h, premul, 1, 0, false, nil)
  local shape = content.front

  local out = pairC()
  for _, c in ipairs({ out.front, out.back }) do lg.setCanvas(c); lg.clear(0, 0, 0, 0) end
  local t1, t2 = newC(), newC()
  lg.setBlendMode("replace", "premultiplied")

  local function blurred(radius, offset, color, spread)
    fxPass(shape, t1, 2, { radius = min(64, radius), dir = { 1, 0 }, offset = offset })
    fxPass(t1, t2, 2, { radius = min(64, radius), dir = { 0, 1 } })
    fxPass(t2, t1, 3, { color = color, spread = spread })
    return t1
  end

  local fx = {}
  for _, e in ipairs(self.effects) do if e.enabled then fx[e.type] = fx[e.type] or {}; table.insert(fx[e.type], e) end end

  -- below the content: drop shadow, outer glow, outside stroke
  for _, e in ipairs(fx.dropShadow or {}) do
    local ang = math.rad(e.useGlobalAngle and (doc.globalAngle or 120) or (e.angle or 120))
    local off = { -math.cos(ang) * (e.distance or 0), math.sin(ang) * (e.distance or 0) }
    local c = e.color
    blurred(e.size or 0, off, { c[1], c[2], c[3], 1 }, (e.spread or 0) / 100)
    compose(out, t1, (e.opacity or 75) / 100, e.blendMode or "multiply", false)
    lg.setBlendMode("replace", "premultiplied")
  end
  for _, e in ipairs(fx.outerGlow or {}) do
    local c = e.color
    blurred(e.size or 0, { 0, 0 }, { c[1], c[2], c[3], 1 }, (e.spread or 0) / 100)
    compose(out, t1, (e.opacity or 75) / 100, e.blendMode or "screen", false)
    lg.setBlendMode("replace", "premultiplied")
  end
  local strokes = fx.stroke or {}
  for _, e in ipairs(strokes) do
    if e.position ~= "inside" then
      local r = e.position == "center" and (e.size or 3) / 2 or (e.size or 3)
      local c = e.color
      fxPass(shape, t1, 0, { radius = min(16, r), color = { c[1], c[2], c[3], 1 } })
      compose(out, t1, (e.opacity or 100) / 100, e.blendMode or "normal", false)
      lg.setBlendMode("replace", "premultiplied")
    end
  end

  -- interior: content with fill opacity, then overlays (shaped by the content's alpha)
  local interior = pairC()
  for _, c in ipairs({ interior.front, interior.back }) do lg.setCanvas(c); lg.clear(0, 0, 0, 0) end
  compose(interior, shape, self.fillOpacity, "normal", false)
  for _, e in ipairs(fx.gradientOverlay or {}) do
    if not e.gradient then e.gradient = gradientImage(e.stops or {}, e.alphaStops or {}) end
    lg.setBlendMode("replace", "premultiplied")
    fxPass(shape, t1, 4, {
      grad = e.gradient, color = { 1, 1, 1, 1 },
      box = { x - ex, y - ey, w, h },
      gparams = { math.rad(e.angle or 90), (e.scale or 100) / 100, e.styleIndex or 0, e.reverse and 1 or 0 },
    })
    compose(interior, t1, (e.opacity or 100) / 100, e.blendMode or "normal", false)
  end
  for _, e in ipairs(fx.colorOverlay or {}) do
    local c = e.color
    lg.setBlendMode("replace", "premultiplied")
    fxPass(shape, t1, 3, { color = { c[1], c[2], c[3], 1 }, spread = 0 })
    compose(interior, t1, (e.opacity or 100) / 100, e.blendMode or "normal", false)
  end
  compose(out, interior.front, 1, "normal", false)

  -- above: inside (and the inner half of center) strokes
  for _, e in ipairs(strokes) do
    if e.position == "inside" or e.position == "center" then
      local r = e.position == "center" and (e.size or 3) / 2 or (e.size or 3)
      local c = e.color
      lg.setBlendMode("replace", "premultiplied")
      fxPass(shape, t1, 1, { radius = min(16, r), color = { c[1], c[2], c[3], 1 } })
      compose(out, t1, (e.opacity or 100) / 100, e.blendMode or "normal", false)
    end
  end
  lg.pop()

  if self._fxCanvas then self._fxCanvas:release() end
  self._fxCanvas = out.front
  self._fxRect = { ex, ey, ew, eh }
  for _, c in ipairs({ out.back, content.front, content.back, interior.front, interior.back, t1, t2 }) do c:release() end
end

-- source including layer effects: texture, x, y, w, h, premultiplied, withEffects
function Layer:_getFinalSource()
  if self:_hasActiveEffects() then
    if self._fxDirty or not self._fxCanvas then self:_renderFx() end
    if self._fxCanvas then
      local r = self._fxRect
      return self._fxCanvas, r[1], r[2], r[3], r[4], false, true
    end
  end
  return self:_getSource()
end

local function prepareSources(node)
  for _, c in ipairs(node.children) do
    if c.visible then
      if c.children then prepareSources(c)
      else
        if c._replace and (c._imageDirty or not c._replaceCanvas) then c:_renderImage()
        elseif c.kind == "text" and c:_isTextEdited() and (c._textDirty or not c._textCanvas) then c:_renderText() end
        if c:_hasActiveEffects() and (c._fxDirty or not c._fxCanvas) then c:_renderFx() end
      end
    end
  end
end

--- Re-composite the document now (normally done automatically by draw/getCanvas).
function Doc:render()
  lg.push("all")
  lg.origin()
  lg.setScissor()
  lg.setColor(1, 1, 1, 1)
  prepareSources(self.root)
  local sh = getShader(self)
  if not self._rootPair then
    self._rootPair = { front = lg.newCanvas(self.width, self.height), back = lg.newCanvas(self.width, self.height),
                       w = self.width, h = self.height }
  end
  local pair = self._rootPair
  lg.setCanvas(pair.front)
  lg.clear(0, 0, 0, 0)
  lg.setShader(sh)
  lg.setBlendMode("replace", "premultiplied")
  composeChildren(self, self.root.children, pair)
  lg.pop()
  self.canvas = pair.front
  self.dirty = false
  return self.canvas
end

--- The composited document as a Canvas (straight alpha). Re-renders if something changed.
function Doc:getCanvas()
  if self.dirty or not self.canvas then self:render() end
  return self.canvas
end

--- Draw the document. Same arguments as love.graphics.draw (x, y, r, sx, sy, ox, oy, kx, ky).
function Doc:draw(...)
  local cv = self:getCanvas()
  local bm, am = lg.getBlendMode()
  lg.setBlendMode("alpha", "alphamultiply")
  lg.draw(cv, ...)
  lg.setBlendMode(bm, am)
end

function Doc:getDimensions() return self.width, self.height end
function Doc:getWidth() return self.width end
function Doc:getHeight() return self.height end

--- The composited document as ImageData.
function Doc:toImageData() return self:getCanvas():newImageData() end

--- Save the composited document as PNG into the LÖVE save directory.
function Doc:savePNG(filename) return self:toImageData():encode("png", filename) end

--- The flattened image Photoshop stored in the file (only if loaded with {merged = true}).
function Doc:getMergedImage() return self.merged end

--- Free GPU resources.
function Doc:release()
  local function rel(o) if o and o.release then o:release() end end
  for _, l in ipairs(self:getLayers()) do
    rel(l.image); rel(l._textCanvas); rel(l._replaceCanvas)
    if l.mask then rel(l.mask.image) end
  end
  for _, c in ipairs(self._pool) do rel(c) end
  if self._rootPair then rel(self._rootPair.front); rel(self._rootPair.back) end
  rel(self._shader); rel(self._dummy); rel(self.merged)
  self._pool, self._rootPair, self.canvas = {}, nil, nil
end

-------------------------------------------------------------------------------
-- Parsing
-------------------------------------------------------------------------------
local LONG_KEYS = { LMsk = true, Lr16 = true, Lr32 = true, Layr = true, Mt16 = true, Mt32 = true, Mtrn = true,
  Alph = true, FMsk = true, lnk2 = true, FEid = true, FXid = true, PxSD = true, lnkE = true, cinf = true }

local ADJUSTMENT_KEYS = { levl = 1, curv = 1, brit = 1, blnc = 1, hue2 = 1, ["hue "] = 1, vibA = 1, expA = 1,
  selc = 1, mixr = 1, grdm = 1, phfl = 1, post = 1, thrs = 1, nvrt = 1, clrL = 1, blwh = 1 }
local FILL_KEYS = { SoCo = 1, GdFl = 1, PtFl = 1 }

local function isSig(s) return s == "8BIM" or s == "8B64" end

local function readTaggedBlocks(r, endPos, psb, handler)
  while r.pos + 12 <= endPos do
    local sig = r:peek(4)
    if not isSig(sig) then
      -- tolerate padding between blocks
      local found = false
      for k = 1, 3 do
        if isSig(r.s:sub(r.pos + 1 + k, r.pos + 4 + k)) then r.pos = r.pos + k; found = true; break end
      end
      if not found then break end
    end
    r:skip(4)
    local key = r:bytes(4)
    local len = (psb and LONG_KEYS[key]) and r:u64() or r:u32()
    local start = r.pos
    if start + len > endPos then break end
    local ok, err = pcall(handler, key, len, start)
    if not ok then warn("error reading '%s' block: %s", key, tostring(err)) end
    r.pos = start + len
  end
  r.pos = endPos
end

local function parseRecord(r, doc)
  local rec = {}
  rec.top, rec.left, rec.bottom, rec.right = r:i32(), r:i32(), r:i32(), r:i32()
  local nch = r:u16()
  rec.channels = {}
  for i = 1, nch do
    rec.channels[i] = { id = r:i16(), length = doc.psb and r:u64() or r:u32() }
  end
  local sig = r:bytes(4)
  if sig ~= "8BIM" then error("psd: bad layer record signature") end
  rec.blendKey = r:bytes(4)
  rec.opacity = r:u8()
  rec.clipping = r:u8()
  rec.flags = r:u8()
  r:skip(1)
  local extraLen = r:u32()
  local extraEnd = r.pos + extraLen

  -- layer mask
  local maskLen = r:u32()
  local maskEnd = r.pos + maskLen
  if maskLen >= 18 then
    local m = {}
    m.top, m.left, m.bottom, m.right = r:i32(), r:i32(), r:i32(), r:i32()
    m.default, m.flags = r:u8(), r:u8()
    if band(m.flags, 0x10) ~= 0 and r.pos < maskEnd then
      local pf = r:u8()
      if band(pf, 1) ~= 0 then r:skip(1) end
      if band(pf, 2) ~= 0 then r:skip(8) end
      if band(pf, 4) ~= 0 then r:skip(1) end
      if band(pf, 8) ~= 0 then r:skip(8) end
    end
    if maskEnd - r.pos >= 18 then
      m.realFlags, m.realDefault = r:u8(), r:u8()
      m.rtop, m.rleft, m.rbottom, m.rright = r:i32(), r:i32(), r:i32(), r:i32()
    end
    rec.mask = m
  end
  r.pos = maskEnd
  r:skip(r:u32()) -- blending ranges
  local nlen = r:u8()
  rec.name = latin1(r:bytes(nlen))
  local padded = (nlen + 1 + 3) - (nlen + 1 + 3) % 4
  r.pos = r.pos + (padded - nlen - 1)

  rec.blocks = {}
  readTaggedBlocks(r, extraEnd, doc.psb, function(key, len, start)
    rec.blocks[key] = true
    if key == "luni" then
      rec.name = readUnicode(r)
    elseif key == "lsct" or key == "lsdk" then
      rec.sectionType = r:u32()
      if len >= 12 then
        r:skip(4)
        rec.sectionBlend = r:bytes(4)
      end
    elseif key == "lyid" then
      rec.id = r:u32()
    elseif key == "iOpa" then
      rec.fillOpacity = r:u8()
    elseif key == "lfx2" then
      r:u32(); r:u32() -- object effects version, descriptor version
      rec.effects = readDescriptor(r)
    elseif key == "TySh" then
      r:u16() -- version
      local t = {}
      t.xx, t.xy, t.yx, t.yy, t.tx, t.ty = r:f64(), r:f64(), r:f64(), r:f64(), r:f64(), r:f64()
      r:u16(); r:u32()
      rec.textTransform = t
      rec.textDesc = readDescriptor(r)
    end
  end)
  r.pos = extraEnd
  return rec
end

local FX_BLEND = {
  Nrml = "normal", Dslv = "normal", Drkn = "darken", Mltp = "multiply", CBrn = "colorBurn",
  linearBurn = "linearBurn", darkerColor = "darkerColor", Lghn = "lighten", Scrn = "screen",
  CDdg = "colorDodge", linearDodge = "linearDodge", lighterColor = "lighterColor", Ovrl = "overlay",
  SftL = "softLight", HrdL = "hardLight", vividLight = "vividLight", linearLight = "linearLight",
  pinLight = "pinLight", hardMix = "hardMix", Dfrn = "difference", Xclu = "exclusion",
  blendSubtraction = "subtract", blendDivide = "divide", ["H   "] = "hue", Strt = "saturation",
  ["Clr "] = "color", Lmns = "luminosity",
}
local GRAD_TYPES = { ["Lnr "] = 0, Rdl = 1, ["Rdl "] = 1, Rflc = 2, Angl = 3, Dmnd = 4 }

local function hsvToRgb(h, s, v)
  h = (h % 360) / 60
  local i = floor(h)
  local f = h - i
  local p, q, t = v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
  if i == 0 then return v, t, p elseif i == 1 then return q, v, p elseif i == 2 then return p, v, t
  elseif i == 3 then return p, q, v elseif i == 4 then return t, p, v end
  return v, p, q
end

local function descColor(c)
  if type(c) ~= "table" then return { 0, 0, 0 } end
  if c._class == "RGBC" then return { (c["Rd  "] or 0) / 255, (c["Grn "] or 0) / 255, (c["Bl  "] or 0) / 255 } end
  if c._class == "Grsc" then local g = 1 - (c["Gry "] or 0) / 100; return { g, g, g } end
  if c._class == "HSBC" then return { hsvToRgb(c["H   "] or 0, (c.Strt or 0) / 100, (c.Brgh or 0) / 100) } end
  if c._class == "CMYC" then
    local k = 1 - (c["Blck"] or 0) / 100
    return { (1 - (c["Cyn "] or 0) / 100) * k, (1 - (c.Mgnt or 0) / 100) * k, (1 - (c["Ylw "] or 0) / 100) * k }
  end
  return { 0, 0, 0 }
end

local function enumVal(e) return type(e) == "table" and e.value or e end

local function parseGradient(g)
  local stops, alpha = {}, {}
  if type(g) ~= "table" then return stops, alpha end
  for _, s in ipairs(g.Clrs or {}) do
    stops[#stops + 1] = { pos = (s.Lctn or 0) / 4096, mid = (s.Mdpn or 50) / 100, v = descColor(s["Clr "]) }
  end
  for _, s in ipairs(g.Trns or {}) do
    alpha[#alpha + 1] = { pos = (s.Lctn or 0) / 4096, mid = (s.Mdpn or 50) / 100, v = (s.Opct or 100) / 100 }
  end
  table.sort(stops, function(a, b) return a.pos < b.pos end)
  table.sort(alpha, function(a, b) return a.pos < b.pos end)
  return stops, alpha
end

local function parseEffects(d, doc)
  if type(d) ~= "table" then return nil end
  local list = {}
  local master = d.masterFXSwitch ~= false
  local function each(single, multi, fn)
    local m = d[multi]
    if type(m) == "table" and #m > 0 then for _, e in ipairs(m) do fn(e) end
    elseif type(d[single]) == "table" then fn(d[single]) end
  end
  local function base(e, ty)
    return { type = ty, enabled = master and e.enab ~= false, blendMode = FX_BLEND[enumVal(e["Md  "])] or "normal",
             opacity = e.Opct or 100, color = descColor(e["Clr "]) }
  end
  each("DrSh", "dropShadowMulti", function(e)
    local f = base(e, "dropShadow")
    f.angle, f.useGlobalAngle = e.lagl or 120, e.uglg == true
    f.distance, f.size, f.spread = e.Dstn or 5, e.blur or 5, e.Ckmt or 0
    list[#list + 1] = f
  end)
  each("OrGl", "outerGlowMulti", function(e)
    local f = base(e, "outerGlow")
    if not e["Clr "] and e.Grad then
      local stops = parseGradient(e.Grad)
      if stops[1] then f.color = stops[1].v end
    end
    f.size, f.spread = e.blur or 5, e.Ckmt or 0
    list[#list + 1] = f
  end)
  each("FrFX", "frameFXMulti", function(e)
    local f = base(e, "stroke")
    local st = enumVal(e.Styl)
    f.position = (st == "InsF" and "inside") or (st == "CtrF" and "center") or "outside"
    f.size = e["Sz  "] or 3
    if enumVal(e.PntT) == "GrFl" and e.Grad then
      local stops = parseGradient(e.Grad)
      if stops[1] then f.color = stops[1].v end
    end
    list[#list + 1] = f
  end)
  each("SoFi", "solidFillMulti", function(e)
    list[#list + 1] = base(e, "colorOverlay")
  end)
  each("GrFl", "gradientFillMulti", function(e)
    local f = base(e, "gradientOverlay")
    f.stops, f.alphaStops = parseGradient(e.Grad)
    f.angle = e.Angl or 90
    f.scale = e["Scl "] or 100
    f.reverse = e.Rvrs == true
    f.style = enumVal(e.Type) or "Lnr "
    f.styleIndex = GRAD_TYPES[f.style] or 0
    list[#list + 1] = f
  end)
  local supported = { dropShadow = 1, outerGlow = 1, stroke = 1, colorOverlay = 1, gradientOverlay = 1 }
  for _, k in ipairs({ "IrSh", "IrGl", "ChFX", "ebbl", "patternFill" }) do
    if type(d[k]) == "table" and d[k].enab and master then
      warn("layer effect '%s' is not supported and will be skipped", k)
    end
  end
  for i = #list, 1, -1 do if not supported[list[i].type] then table.remove(list, i) end end
  return #list > 0 and list or nil
end

local function buildNode(doc, r, rec)
  local L = setmetatable({}, Layer)
  L.doc = doc
  L.name = rec.name
  L.id = rec.id
  L.visible = band(rec.flags, 2) == 0
  L.opacity = rec.opacity / 255
  L.fillOpacity = (rec.fillOpacity or 255) / 255
  L.clipping = rec.clipping ~= 0
  L.blendMode = BLEND_KEYS[rec.sectionBlend or rec.blendKey] or "normal"
  L.x, L.y = rec.left, rec.top
  L.width, L.height = max(0, rec.right - rec.left), max(0, rec.bottom - rec.top)
  L.kind = "pixel"
  for k in pairs(rec.blocks) do
    if ADJUSTMENT_KEYS[k] then L.kind = "adjustment" elseif FILL_KEYS[k] and L.kind == "pixel" then L.kind = "fill" end
    if k == "SoLd" or k == "PlLd" then L.kind = "smartobject" end
  end
  if rec.textDesc then
    L.kind = "text"
    local ok, info = pcall(buildTextInfo, rec.textTransform, rec.textDesc)
    if ok then
      L.textInfo = info
      L.text = info.text
    else
      warn("text layer '%s': %s", L.name, tostring(info))
      L.kind = "pixel"
    end
  end
  if rec.effects then
    local ok, fx = pcall(parseEffects, rec.effects, doc)
    if ok then L.effects = fx else warn("layer '%s': could not read effects (%s)", L.name, tostring(fx)) end
  end
  L.effectsEnabled = true
  L._fxDirty = true
  if rec.blocks.lrFX and not L.effects then L.hasUnsupportedEffects = true end

  -- pixels
  local planes, maskPlane, realMaskPlane = {}, nil, nil
  local w, h = L.width, L.height
  local m = rec.mask
  for _, ch in ipairs(rec.channels) do
    if ch.id >= -1 then
      if w > 0 and h > 0 then planes[ch.id] = decodePlane(doc, r, ch.dataPos, ch.length, w, h) end
    elseif ch.id == -2 and m then
      local mw, mh = m.right - m.left, m.bottom - m.top
      if mw > 0 and mh > 0 then maskPlane = { decodePlane(doc, r, ch.dataPos, ch.length, mw, mh), mw, mh } end
    elseif ch.id == -3 and m and m.rtop then
      local mw, mh = m.rright - m.rleft, m.rbottom - m.rtop
      if mw > 0 and mh > 0 then realMaskPlane = { decodePlane(doc, r, ch.dataPos, ch.length, mw, mh), mw, mh } end
    end
  end
  if w > 0 and h > 0 and (planes[0] or planes[-1]) then
    local id = planesToImageData(doc, planes, w, h)
    L.image = lg.newImage(id)
    id:release()
  end
  if m then
    local useReal = realMaskPlane ~= nil
    local mp = realMaskPlane or maskPlane
    local mask = {
      enabled = band(m.flags, 2) == 0,
      default = useReal and m.realDefault or m.default,
      x = useReal and m.rleft or m.left, y = useReal and m.rtop or m.top,
    }
    if mp then
      mask.w, mask.h = mp[2], mp[3]
      local id = maskImageData(mp[1], mp[2], mp[3])
      mask.image = lg.newImage(id)
      id:release()
    end
    if mp or mask.default ~= 255 then L.mask = mask end
  end
  return L
end

local function parseLayerInfo(r, endPos, doc)
  if r.pos + 2 > endPos then return end
  local count = r:i16()
  if count < 0 then count = -count; doc.mergedHasAlpha = true end
  local recs = {}
  for i = 1, count do recs[i] = parseRecord(r, doc) end
  for i = 1, count do
    for _, ch in ipairs(recs[i].channels) do
      ch.dataPos = r.pos
      r.pos = r.pos + ch.length
    end
  end
  -- build tree (records are stored bottom -> top)
  local root = doc.root
  local stack = { root }
  for _, rec in ipairs(recs) do
    local st = rec.sectionType
    if st == 3 then
      local g = { kind = "group", children = {}, _pending = true }
      stack[#stack + 1] = g
    else
      local node = buildNode(doc, r, rec)
      if st == 1 or st == 2 then
        local g = (#stack > 1) and table.remove(stack) or { children = {} }
        node.kind = "group"
        node.children = g.children
        node.open = st == 1
        node.image = nil
        for _, c in ipairs(node.children) do c.parent = node end
      end
      local parent = stack[#stack]
      node.parent = parent
      parent.children[#parent.children + 1] = node
    end
  end
  -- unterminated groups (malformed file): flatten into root
  for k = #stack, 2, -1 do
    for _, c in ipairs(stack[k].children) do c.parent = stack[k - 1]; table.insert(stack[k - 1].children, c) end
  end
  for _, c in ipairs(root.children) do c.parent = root end
  r.pos = endPos
end

local function readMerged(doc, r)
  local w, h, nch = doc.width, doc.height, doc.channels
  if r.pos + 2 > r.len then return nil end
  local comp = r:u16()
  local planes = {}
  local start = r.pos
  local cs = doc.psb and 4 or 2
  local rowBytes = doc.depth == 1 and ceil(w / 8) or w * (doc.depth / 8)
  local colorCount = ({ [0] = 1, [1] = 1, [2] = 1, [3] = 3, [4] = 4, [7] = 3, [8] = 1, [9] = 3 })[doc.colorMode] or 3
  local useCh = min(nch, colorCount + (doc.mergedHasAlpha and 1 or 0))
  if comp == 1 then
    local countsPos = start
    local dataPos = start + nch * h * cs
    for c = 0, nch - 1 do
      local total = 0
      for y = 0, h - 1 do
        local ci = countsPos + (c * h + y) * cs
        total = total + (cs == 2 and (r.p[ci] * 256 + r.p[ci + 1]) or (((r.p[ci] * 256 + r.p[ci + 1]) * 256 + r.p[ci + 2]) * 256 + r.p[ci + 3]))
      end
      if c < useCh then
        planes[c] = decodePlane(doc, r, dataPos, total, w, h, 1, countsPos + c * h * cs)
      end
      dataPos = dataPos + total
    end
  elseif comp == 0 then
    for c = 0, useCh - 1 do
      planes[c] = decodePlane(doc, r, start + c * rowBytes * h, rowBytes * h, w, h, 0)
    end
  else
    planes[0] = decodePlane(doc, r, start, r.len - start, w, h, comp)
    useCh = 1
  end
  if useCh > colorCount then planes[-1] = planes[colorCount]; planes[colorCount] = nil end
  local id = planesToImageData(doc, planes, w, h)
  return id
end

--- Load a PSD/PSB file.
-- source: love.filesystem path, absolute OS path, FileData, or raw file contents (string starting with "8BPS").
-- opts: { merged = true }  also load the flattened composite stored in the file (doc:getMergedImage())
function psd.load(source, opts)
  opts = opts or {}
  local data, filename
  if type(source) == "string" and source:sub(1, 4) == "8BPS" then
    data = source
  elseif type(source) == "string" then
    filename = source
    if love.filesystem.getInfo(source, "file") then
      data = assert(love.filesystem.read(source))
    else
      local f = io.open(source, "rb")
      if not f then error("psd: cannot open '" .. source .. "'", 2) end
      data = f:read("*a"); f:close()
    end
  elseif type(source) == "userdata" and source.getString then
    data = source:getString()
    filename = source.getFilename and source:getFilename() or nil
  else
    error("psd: load expects a path, FileData or string", 2)
  end
  if not ffi.abi("le") then error("psd: big-endian hosts are not supported") end

  local r = newReader(data)
  if r:bytes(4) ~= "8BPS" then error("psd: not a Photoshop file", 2) end
  local version = r:u16()
  if version ~= 1 and version ~= 2 then error("psd: unsupported version " .. version, 2) end
  r:skip(6)

  local doc = setmetatable({}, Doc)
  doc.filename = filename
  doc.psb = version == 2
  doc.channels = r:u16()
  doc.height = r:u32()
  doc.width = r:u32()
  doc.depth = r:u16()
  doc.colorMode = r:u16()
  doc.root = { isRoot = true, kind = "group", name = "", children = {}, visible = true }
  doc._pool = {}
  doc.dirty = true

  -- color mode data
  local cmLen = r:u32()
  if doc.colorMode == 2 and cmLen >= 768 then
    local pal = ffi.new("uint8_t[768]")
    for i = 0, 255 do
      pal[i * 3] = r.p[r.pos + i]; pal[i * 3 + 1] = r.p[r.pos + 256 + i]; pal[i * 3 + 2] = r.p[r.pos + 512 + i]
    end
    doc.palette = pal
  end
  r:skip(cmLen)

  -- image resources
  local irLen = r:u32()
  local irEnd = r.pos + irLen
  while r.pos + 12 <= irEnd do
    if r:bytes(4) ~= "8BIM" then break end
    local rid = r:u16()
    local nlen = r:u8(); r:skip(nlen + ((nlen + 1) % 2))
    local size = r:u32()
    local start = r.pos
    if rid == 0x03ED and size >= 16 then -- resolution info
      doc.dpi = r:u32() / 65536
    elseif rid == 0x040D and size >= 4 then -- global light angle
      doc.globalAngle = r:i32()
    end
    r.pos = start + size + (size % 2)
  end
  r.pos = irEnd

  -- layer and mask information
  local lmLen = doc.psb and r:u64() or r:u32()
  local lmEnd = r.pos + lmLen
  if lmLen > 0 then
    local liLen = doc.psb and r:u64() or r:u32()
    local liEnd = r.pos + liLen
    if liLen > 0 then parseLayerInfo(r, liEnd, doc) end
    r.pos = liEnd
    if r.pos + 4 <= lmEnd then r:skip(r:u32()) end -- global layer mask info
    readTaggedBlocks(r, lmEnd, doc.psb, function(key, len, start)
      if (key == "Lr16" or key == "Lr32" or key == "Layr") and #doc.root.children == 0 then
        if key == "Lr32" then warn("32-bit layers are converted to 8-bit with an approximate gamma") end
        parseLayerInfo(r, start + len, doc)
      end
    end)
  end
  r.pos = lmEnd

  if opts.merged or #doc.root.children == 0 then
    local ok, id = pcall(readMerged, doc, r)
    if ok and id then
      local img = lg.newImage(id)
      id:release()
      if #doc.root.children == 0 then
        local L = setmetatable({ doc = doc, name = "Background", kind = "pixel", visible = true, opacity = 1,
          fillOpacity = 1, clipping = false, blendMode = "normal", x = 0, y = 0, width = doc.width,
          height = doc.height, image = img, parent = doc.root }, Layer)
        doc.root.children[1] = L
      end
      doc.merged = img
    elseif not ok then
      warn("could not read merged image: %s", tostring(id))
    end
  end

  r, data = nil, nil
  collectgarbage()
  return doc
end

return psd
