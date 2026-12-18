-- Minimal pure-Lua JSON codec used only by host unit tests.
local Json = {}

local function escapeString(s)
    local out = s:gsub('[%z\1-\31\\"]', function(c)
        if c == '"' then return '\\"' end
        if c == "\\" then return "\\\\" end
        if c == "\n" then return "\\n" end
        if c == "\r" then return "\\r" end
        if c == "\t" then return "\\t" end
        if c == "\b" then return "\\b" end
        if c == "\f" then return "\\f" end
        return string.format("\\u%04x", c:byte())
    end)
    return '"' .. out .. '"'
end

local function isArray(t)
    local n = 0
    for k in pairs(t) do
        if type(k) ~= "number" then return false end
        n = n + 1
    end
    if n == 0 then return nil end -- empty table: ambiguous, caller decides
    return true
end

local function encodeValue(v, indent, level, seen)
    local tv = type(v)
    if tv == "nil" then
        return "null"
    elseif tv == "boolean" then
        return v and "true" or "false"
    elseif tv == "number" then
        if v ~= v or v == math.huge or v == -math.huge then
            error("cannot encode non-finite number")
        end
        if v == math.floor(v) and math.abs(v) < 1e15 then
            return string.format("%d", v)
        end
        return string.format("%.17g", v)
    elseif tv == "string" then
        return escapeString(v)
    elseif tv ~= "table" then
        error("cannot encode " .. tv)
    end
    if seen[v] then error("cycle in table") end
    seen[v] = true
    local pad, pad_inner, nl = "", "", ""
    if indent then
        nl = "\n"
        pad = string.rep("  ", level)
        pad_inner = string.rep("  ", level + 1)
    end
    local arr = isArray(v)
    if arr == nil then
        -- empty table: arrays in our schema are open/completed/archive/tasks/buttons.
        -- Encoding as [] is fine because decoders treat an empty array as an empty list.
        seen[v] = nil
        return "[]"
    end
    local parts = {}
    if arr then
        for i = 1, #v do
            parts[#parts + 1] = pad_inner .. encodeValue(v[i], indent, level + 1, seen)
        end
        seen[v] = nil
        if #parts == 0 then return "[]" end
        return "[" .. nl .. table.concat(parts, "," .. nl) .. nl .. pad .. "]"
    else
        local keys = {}
        for k in pairs(v) do
            if type(k) ~= "string" then error("mixed table keys") end
            keys[#keys + 1] = k
        end
        table.sort(keys)
        for _, k in ipairs(keys) do
            parts[#parts + 1] = pad_inner .. escapeString(k) .. (indent and ": " or ":") .. encodeValue(v[k], indent, level + 1, seen)
        end
        seen[v] = nil
        if #parts == 0 then return "{}" end
        return "{" .. nl .. table.concat(parts, "," .. nl) .. nl .. pad .. "}"
    end
end

function Json.encode(value, opts)
    local ok, res = pcall(encodeValue, value, opts and opts.pretty, 0, {})
    if not ok then return nil, res end
    return res
end

-- Decoder ------------------------------------------------------------------
local function codepointToUtf8(cp)
    if cp < 0x80 then
        return string.char(cp)
    elseif cp < 0x800 then
        return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
    elseif cp < 0x10000 then
        return string.char(0xE0 + math.floor(cp / 0x1000), 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    else
        return string.char(0xF0 + math.floor(cp / 0x40000), 0x80 + math.floor(cp / 0x1000) % 0x40, 0x80 + math.floor(cp / 0x40) % 0x40, 0x80 + cp % 0x40)
    end
end

function Json.decode(text)
    if type(text) ~= "string" then return nil, "expected string" end
    local pos = 1
    local len = #text
    local function fail(msg)
        error(string.format("json decode error at %d: %s", pos, msg), 0)
    end
    local function skipWs()
        pos = text:match("^%s*()", pos)
    end
    local parseValue
    local function parseString()
        pos = pos + 1 -- opening quote
        local buf = {}
        while true do
            local c = text:sub(pos, pos)
            if c == "" then fail("unterminated string") end
            if c == '"' then
                pos = pos + 1
                return table.concat(buf)
            elseif c == "\\" then
                local esc = text:sub(pos + 1, pos + 1)
                pos = pos + 2
                if esc == '"' or esc == "\\" or esc == "/" then
                    buf[#buf + 1] = esc
                elseif esc == "b" then buf[#buf + 1] = "\b"
                elseif esc == "f" then buf[#buf + 1] = "\f"
                elseif esc == "n" then buf[#buf + 1] = "\n"
                elseif esc == "r" then buf[#buf + 1] = "\r"
                elseif esc == "t" then buf[#buf + 1] = "\t"
                elseif esc == "u" then
                    local hex = text:sub(pos, pos + 3)
                    if not hex:match("^%x%x%x%x$") then fail("bad unicode escape") end
                    local cp = tonumber(hex, 16)
                    pos = pos + 4
                    if cp >= 0xD800 and cp <= 0xDBFF and text:sub(pos, pos + 1) == "\\u" then
                        local hex2 = text:sub(pos + 2, pos + 5)
                        local low = tonumber(hex2, 16)
                        if low and low >= 0xDC00 and low <= 0xDFFF then
                            cp = 0x10000 + (cp - 0xD800) * 0x400 + (low - 0xDC00)
                            pos = pos + 6
                        end
                    end
                    buf[#buf + 1] = codepointToUtf8(cp)
                else
                    fail("bad escape")
                end
            else
                buf[#buf + 1] = c
                pos = pos + 1
            end
        end
    end
    local function parseNumber()
        local s = text:match("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
        if not s or s == "" then fail("bad number") end
        local n = tonumber(s)
        if not n then fail("bad number") end
        pos = pos + #s
        return n
    end
    local function parseArray()
        pos = pos + 1
        local arr = {}
        skipWs()
        if text:sub(pos, pos) == "]" then pos = pos + 1; return arr end
        while true do
            arr[#arr + 1] = parseValue()
            skipWs()
            local c = text:sub(pos, pos)
            if c == "]" then pos = pos + 1; return arr end
            if c ~= "," then fail("expected , or ]") end
            pos = pos + 1
        end
    end
    local function parseObject()
        pos = pos + 1
        local obj = {}
        skipWs()
        if text:sub(pos, pos) == "}" then pos = pos + 1; return obj end
        while true do
            skipWs()
            if text:sub(pos, pos) ~= '"' then fail("expected string key") end
            local key = parseString()
            skipWs()
            if text:sub(pos, pos) ~= ":" then fail("expected :") end
            pos = pos + 1
            obj[key] = parseValue()
            skipWs()
            local c = text:sub(pos, pos)
            if c == "}" then pos = pos + 1; return obj end
            if c ~= "," then fail("expected , or }") end
            pos = pos + 1
        end
    end
    parseValue = function()
        skipWs()
        local c = text:sub(pos, pos)
        if c == '"' then return parseString()
        elseif c == "{" then return parseObject()
        elseif c == "[" then return parseArray()
        elseif c == "t" and text:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
        elseif c == "f" and text:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
        elseif c == "n" and text:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
        elseif c == "-" or c:match("%d") then return parseNumber()
        else fail("unexpected character '" .. c .. "'") end
    end
    local ok, res = pcall(function()
        local value = parseValue()
        skipWs()
        if pos <= len then fail("trailing data") end
        return value
    end)
    if not ok then return nil, res end
    return res
end

return Json
