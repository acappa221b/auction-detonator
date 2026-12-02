-- A small JSON reader for the tests (tools/fake-client.lua reads packages/shared/test/fixtures/*.json).
-- Objects become tables with string keys, arrays become 1-based lists, null becomes json.null.
local json = { null = setmetatable({}, { __tostring = function() return "null" end }) }

local function fail(text, pos, what)
  error(string.format("json: %s at %d near %q", what, pos, text:sub(pos, pos + 20)), 0)
end

local function skip(text, pos)
  return text:find("[^ \t\r\n]", pos) or #text + 1
end

local decode

local ESCAPES = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }

local function readString(text, pos)
  local out, i = {}, pos + 1
  while true do
    local c = text:sub(i, i)
    if c == "" then
      fail(text, pos, "unfinished string")
    elseif c == '"' then
      return table.concat(out), i + 1
    elseif c == "\\" then
      local e = text:sub(i + 1, i + 1)
      if e == "u" then
        local code = tonumber(text:sub(i + 2, i + 5), 16)
        if not code then
          fail(text, i, "bad \\u")
        end
        if code < 0x80 then
          out[#out + 1] = string.char(code)
        elseif code < 0x800 then
          out[#out + 1] = string.char(0xC0 + math.floor(code / 64), 0x80 + code % 64)
        else
          out[#out + 1] = string.char(0xE0 + math.floor(code / 4096), 0x80 + math.floor(code / 64) % 64, 0x80 + code % 64)
        end
        i = i + 6
      else
        out[#out + 1] = ESCAPES[e] or fail(text, i, "bad escape")
        i = i + 2
      end
    else
      out[#out + 1] = c
      i = i + 1
    end
  end
end

function decode(text, pos)
  pos = skip(text, pos)
  local c = text:sub(pos, pos)
  if c == "{" then
    local out = {}
    pos = skip(text, pos + 1)
    if text:sub(pos, pos) == "}" then
      return out, pos + 1
    end
    while true do
      if text:sub(pos, pos) ~= '"' then
        fail(text, pos, "expected a key")
      end
      local key
      key, pos = readString(text, pos)
      pos = skip(text, pos)
      if text:sub(pos, pos) ~= ":" then
        fail(text, pos, "expected :")
      end
      out[key], pos = decode(text, pos + 1)
      pos = skip(text, pos)
      local sep = text:sub(pos, pos)
      if sep == "}" then
        return out, pos + 1
      elseif sep ~= "," then
        fail(text, pos, "expected , or }")
      end
      pos = skip(text, pos + 1)
    end
  elseif c == "[" then
    local out = {}
    pos = skip(text, pos + 1)
    if text:sub(pos, pos) == "]" then
      return out, pos + 1
    end
    while true do
      out[#out + 1], pos = decode(text, pos)
      pos = skip(text, pos)
      local sep = text:sub(pos, pos)
      if sep == "]" then
        return out, pos + 1
      elseif sep ~= "," then
        fail(text, pos, "expected , or ]")
      end
      pos = pos + 1
    end
  elseif c == '"' then
    return readString(text, pos)
  elseif text:sub(pos, pos + 3) == "true" then
    return true, pos + 4
  elseif text:sub(pos, pos + 4) == "false" then
    return false, pos + 5
  elseif text:sub(pos, pos + 3) == "null" then
    return json.null, pos + 4
  end
  local number = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
  if not number or number == "" then
    fail(text, pos, "unexpected text")
  end
  return tonumber(number), pos + #number
end

function json.decode(text)
  local value, pos = decode(text, 1)
  pos = skip(text, pos)
  if pos <= #text then
    fail(text, pos, "text after the value")
  end
  return value
end

function json.readFile(path)
  local file = assert(io.open(path, "rb"))
  local text = file:read("*a")
  file:close()
  return json.decode(text)
end

return json
