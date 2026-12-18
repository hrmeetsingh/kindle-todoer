--[[
todo_theme.lua - Shared e-ink drawing helpers for the Todo plugin.

Design coordinates are expressed for a 1236px-wide Kindle Paperwhite 5 and
scaled by s = min(screen_width, screen_height) / 1236. All text is drawn with
Noto Sans regular/bold faces through KOReader's RenderText.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Notification = require("ui/widget/notification")
local RenderText = require("ui/rendertext")

local Screen = Device.screen
local Color8 = Blitbuffer.Color8

local Theme = {}

Theme.DESIGN_BASE = 1236

-- Palette (8-bit grayscale, calibrated to the approved mockups) ---------------
Theme.C = {
    paper = Color8(0xF8),
    ink = Color8(0x14),
    gray = Color8(0x62),
    muted = Color8(0x96),
    line = Color8(0xD8),
    light = Color8(0xEA),
    white = Color8(0xFF),
    disabled_fill = Color8(0xF2),
    disabled_arrow = Color8(0xBD),
}

local REGULAR_FONT = "NotoSans-Regular.ttf"
local BOLD_FONT = "NotoSans-Bold.ttf"

local face_cache = {}
local metrics_cache = {}
local scale_factor = nil

local function round(v)
    return math.floor(v + 0.5)
end
Theme.round = round

function Theme.clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

-- Current scale factor relative to the 1236px design reference.
function Theme.scale(w, h)
    w = w or Screen:getWidth()
    h = h or Screen:getHeight()
    return math.min(w, h) / Theme.DESIGN_BASE
end

-- Font access ----------------------------------------------------------------

local function currentFontFactor()
    local factor = Screen:scaleBySize(100) / 100
    if not factor or factor <= 0 then
        factor = 1
    end
    if scale_factor ~= factor then
        -- DPI override may have changed; drop caches keyed under the old factor.
        face_cache = {}
        metrics_cache = {}
        scale_factor = factor
    end
    return factor
end

-- Returns a font face whose rendered pixel size is approximately px.
-- bold selects the real NotoSans-Bold face.
function Theme.font(px, bold)
    local target = math.max(1, round(px or 24))
    local key = (bold and "b" or "r") .. target
    local face = face_cache[key]
    if face then
        return face
    end

    local factor = currentFontFactor()
    local requested = math.max(1, round(target / factor))
    face = Font:getFace(bold and BOLD_FONT or REGULAR_FONT, requested)
    if not face then
        face = Font:getFace(bold and "tfont" or "cfont", requested)
    end
    face_cache[key] = face
    return face
end

local function refMetrics(px, bold)
    local target = math.max(1, round(px or 24))
    local key = (bold and "b" or "r") .. target
    local metrics = metrics_cache[key]
    if metrics then
        return metrics
    end
    local face = Theme.font(target, bold)
    local m = RenderText:sizeUtf8Text(0, nil, face, "Ag", false, false)
    metrics = {
        face = face,
        y_top = m.y_top,
        y_bottom = m.y_bottom,
        -- baseline offset from a vertical middle anchor
        center_shift = (m.y_top - m.y_bottom) / 2,
    }
    metrics_cache[key] = metrics
    return metrics
end

function Theme.textWidth(text, px, bold)
    if not text or text == "" then
        return 0
    end
    local face = Theme.font(px, bold)
    local m = RenderText:sizeUtf8Text(0, nil, face, text, false, false)
    return m.x
end

-- Truncate with an ellipsis only when the text does not fit.
-- Returns display_text, measured_width.
function Theme.fitText(text, px, bold, max_width)
    text = tostring(text or "")
    local face = Theme.font(px, bold)
    local m = RenderText:sizeUtf8Text(0, nil, face, text, false, false)
    if not max_width then
        return text, m.x
    end
    max_width = math.floor(max_width)
    if max_width <= 0 then
        return "", 0
    end
    if m.x <= max_width then
        return text, m.x
    end
    local truncated = RenderText:truncateTextByWidth(text, face, max_width, false, false)
    local tm = RenderText:sizeUtf8Text(0, nil, face, truncated, false, false)
    return truncated, tm.x
end

local function draw(bb, text, px, x, baseline, color, bold, width)
    local face = Theme.font(px, bold)
    RenderText:renderUtf8Text(
        bb, round(x), round(baseline), face, text, false, false,
        color or Theme.C.ink, width and math.floor(width) or nil
    )
end

-- Middle-anchored text helpers (vertical centring uses fixed "Ag" metrics,
-- so baselines line up across all rows of the same size). --------------------

function Theme.textLeft(bb, text, px, x, y, color, bold, max_width)
    local shown, tw = Theme.fitText(text, px, bold, max_width)
    local m = refMetrics(px, bold)
    draw(bb, shown, px, x, y + m.center_shift, color, bold, tw)
    return tw
end

function Theme.textCenter(bb, text, px, cx, y, color, bold, max_width)
    local shown, tw = Theme.fitText(text, px, bold, max_width)
    local m = refMetrics(px, bold)
    draw(bb, shown, px, cx - tw / 2, y + m.center_shift, color, bold, tw)
    return tw
end

function Theme.textRight(bb, text, px, x_right, y, color, bold, max_width)
    local shown, tw = Theme.fitText(text, px, bold, max_width)
    local m = refMetrics(px, bold)
    draw(bb, shown, px, x_right - tw, y + m.center_shift, color, bold, tw)
    return tw
end

-- Top-anchored text helpers (align the string's actual glyph top to y_top). --

function Theme.textLeftTop(bb, text, px, x, y_top, color, bold, max_width)
    local shown, tw = Theme.fitText(text, px, bold, max_width)
    local face = Theme.font(px, bold)
    local m = RenderText:sizeUtf8Text(0, nil, face, shown, false, false)
    draw(bb, shown, px, x, y_top + m.y_top, color, bold, tw)
    return tw
end

function Theme.textRightTop(bb, text, px, x_right, y_top, color, bold, max_width)
    local shown, tw = Theme.fitText(text, px, bold, max_width)
    local face = Theme.font(px, bold)
    local m = RenderText:sizeUtf8Text(0, nil, face, shown, false, false)
    draw(bb, shown, px, x_right - tw, y_top + m.y_top, color, bold, tw)
    return tw
end

-- Primitive drawing helpers (integer geometry, clipped by Blitbuffer) --------

function Theme.paintRect(bb, x, y, w, h, color)
    x, y, w, h = round(x), round(y), round(w), round(h)
    if w <= 0 or h <= 0 then return end
    bb:paintRect(x, y, w, h, color or Theme.C.ink)
end

function Theme.paintRoundedRect(bb, x, y, w, h, color, radius)
    x, y, w, h = round(x), round(y), round(w), round(h)
    if w <= 0 or h <= 0 then return end
    radius = math.max(0, round(radius or 0))
    bb:paintRoundedRect(x, y, w, h, color or Theme.C.ink, radius)
end

function Theme.paintBorder(bb, x, y, w, h, bw, color, radius)
    x, y, w, h = round(x), round(y), round(w), round(h)
    bw = math.max(1, round(bw or 1))
    radius = math.max(0, round(radius or 0))
    if w <= 0 or h <= 0 then return end
    if bw * 2 > h then bw = math.floor(h / 2) end
    if bw * 2 > w then bw = math.floor(w / 2) end
    if bw <= 0 then return end
    bb:paintBorder(x, y, w, h, bw, color or Theme.C.ink, radius)
end

function Theme.paintCircle(bb, cx, cy, r, color, w)
    cx, cy, r = round(cx), round(cy), round(r)
    if r <= 0 then return end
    w = w and math.max(1, round(w)) or r
    if w > r then w = r end
    bb:paintCircle(cx, cy, r, color or Theme.C.ink, w)
end

-- Thick line segment drawn with a per-pixel distance test, giving clean
-- round caps and joints suitable for geometric icons on e-ink.
local function distSqToSegment(px, py, x1, y1, x2, y2)
    local dx, dy = x2 - x1, y2 - y1
    local len2 = dx * dx + dy * dy
    if len2 <= 0.000001 then
        local ex, ey = px - x1, py - y1
        return ex * ex + ey * ey
    end
    local t = ((px - x1) * dx + (py - y1) * dy) / len2
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
    local qx, qy = x1 + t * dx, y1 + t * dy
    local ex, ey = px - qx, py - qy
    return ex * ex + ey * ey
end

function Theme.drawSegment(bb, x1, y1, x2, y2, width, color)
    local half = math.max(0.5, (width or 1) / 2)
    local half2 = half * half
    local bbw, bbh = bb:getWidth(), bb:getHeight()
    local minx = math.max(0, math.floor(math.min(x1, x2) - half - 1))
    local maxx = math.min(bbw - 1, math.ceil(math.max(x1, x2) + half + 1))
    local miny = math.max(0, math.floor(math.min(y1, y2) - half - 1))
    local maxy = math.min(bbh - 1, math.ceil(math.max(y1, y2) + half + 1))
    color = color or Theme.C.ink
    for y = miny, maxy do
        local py = y + 0.5
        for x = minx, maxx do
            local px = x + 0.5
            if distSqToSegment(px, py, x1, y1, x2, y2) <= half2 then
                bb:setPixel(x, y, color)
            end
        end
    end
end

function Theme.drawPolyline(bb, points, width, color)
    for i = 1, #points - 1 do
        local a, b = points[i], points[i + 1]
        Theme.drawSegment(bb, a[1], a[2], b[1], b[2], width, color)
    end
end

-- Icons ----------------------------------------------------------------------

function Theme.drawCheckbox(bb, x, y, size, checked)
    local r = round(size * 0.18)
    local bw = math.max(2, round(size * 0.068))
    Theme.paintRoundedRect(bb, x, y, size, size, checked and Theme.C.ink or Theme.C.white, r)
    if checked then
        local sw = math.max(2, round(size / 9))
        Theme.drawPolyline(bb, {
            { x + size * 0.24, y + size * 0.52 },
            { x + size * 0.43, y + size * 0.72 },
            { x + size * 0.78, y + size * 0.29 },
        }, sw, Theme.C.white)
    else
        Theme.paintBorder(bb, x, y, size, size, bw, Theme.C.ink, r)
    end
end

function Theme.drawBattery(bb, x, y, s, pct)
    local w, h = round(38 * s), round(19 * s)
    local col = Theme.C.gray
    pct = Theme.clamp(tonumber(pct) or 0, 0, 100)
    Theme.paintBorder(bb, x, y, w, h, math.max(1, round(2 * s)), col, round(3 * s))
    Theme.paintRoundedRect(bb, x + w + round(2 * s), y + round(5 * s),
        math.max(1, round(5 * s)), math.max(1, h - round(10 * s)), col, math.max(1, round(1 * s)))
    local inner_w = w - round(6 * s)
    local inner_h = h - round(6 * s)
    local fillw = round(inner_w * pct / 100)
    if fillw > 0 and inner_h > 0 then
        Theme.paintRoundedRect(bb, x + round(3 * s), y + round(3 * s),
            fillw, inner_h, col, math.max(1, round(1 * s)))
    end
end

function Theme.drawKebab(bb, cx, cy, s, color)
    color = color or Theme.C.gray
    for i = -1, 1 do
        Theme.paintCircle(bb, cx, cy + i * round(20 * s), round(4 * s), color, round(4 * s))
    end
end

function Theme.drawChevron(bb, x, y, direction, size, color, width)
    local pts
    if direction == "up" then
        pts = {
            { x - size, y + size / 2 },
            { x, y - size / 2 },
            { x + size, y + size / 2 },
        }
    elseif direction == "right" then
        pts = {
            { x - size / 2, y - size },
            { x + size / 2, y },
            { x - size / 2, y + size },
        }
    else -- down
        pts = {
            { x - size, y - size / 2 },
            { x, y + size / 2 },
            { x + size, y - size / 2 },
        }
    end
    Theme.drawPolyline(bb, pts, width, color or Theme.C.gray)
end

function Theme.drawArrow(bb, cx, cy, direction, size, color, width)
    color = color or Theme.C.ink
    local drop = size * 10 / 13
    if direction == "up" then
        Theme.drawSegment(bb, cx, cy + size, cx, cy - size, width, color)
        Theme.drawPolyline(bb, {
            { cx - size, cy - size + drop },
            { cx, cy - size },
            { cx + size, cy - size + drop },
        }, width, color)
    else
        Theme.drawSegment(bb, cx, cy - size, cx, cy + size, width, color)
        Theme.drawPolyline(bb, {
            { cx - size, cy + size - drop },
            { cx, cy + size },
            { cx + size, cy + size - drop },
        }, width, color)
    end
end

function Theme.drawPlus(bb, cx, cy, size, color, width)
    color = color or Theme.C.white
    Theme.drawSegment(bb, cx - size, cy, cx + size, cy, width, color)
    Theme.drawSegment(bb, cx, cy - size, cx, cy + size, width, color)
end

function Theme.drawMoon(bb, cx, cy, r, color, bg)
    color = color or Theme.C.gray
    bg = bg or Theme.C.paper
    Theme.paintCircle(bb, cx, cy, r, color, r)
    Theme.paintCircle(bb, cx + 0.57 * r, cy - 0.21 * r, r, bg, r)
end

function Theme.drawClock(bb, cx, cy, r, color, s)
    color = color or Theme.C.muted
    s = s or (r / 9)
    local stroke = math.max(1, round(2 * s))
    Theme.paintCircle(bb, cx, cy, r, color, stroke)
    Theme.drawPolyline(bb, {
        { cx, cy - r + 3 * s },
        { cx, cy },
        { cx + r - 4 * s, cy + 3 * s },
    }, stroke, color)
end

function Theme.drawTrash(bb, cx, cy, size, color, s)
    color = color or Theme.C.gray
    s = s or (size / 13)
    local stroke = math.max(1, round(2 * s))
    -- bin body
    Theme.paintBorder(bb, cx - size + 4 * s, cy - size + 4 * s,
        2 * size - 8 * s, 2 * size - 4 * s, stroke, color, 3 * s)
    -- lid + handle
    Theme.drawSegment(bb, cx - size, cy - size + 2 * s, cx + size, cy - size + 2 * s, stroke, color)
    Theme.drawSegment(bb, cx - 5 * s, cy - size - 4 * s, cx + 5 * s, cy - size - 4 * s, stroke, color)
    -- inner ribs
    Theme.drawSegment(bb, cx - 4 * s, cy - 4 * s, cx - 4 * s, cy + 8 * s, stroke, color)
    Theme.drawSegment(bb, cx + 4 * s, cy - 4 * s, cx + 4 * s, cy + 8 * s, stroke, color)
end

-- Composite controls ---------------------------------------------------------

-- opts: label, primary, icon ("plus"|"moon"|"reorder"), s, font_px, bold
function Theme.drawButton(bb, x, y, w, h, opts)
    local s = opts.s or 1
    local primary = opts.primary
    local radius = round(14 * s)
    if primary then
        Theme.paintRoundedRect(bb, x, y, w, h, Theme.C.ink, radius)
    else
        Theme.paintRoundedRect(bb, x, y, w, h, Theme.C.white, radius)
        Theme.paintBorder(bb, x, y, w, h, math.max(1, round(2 * s)), Theme.C.ink, radius)
    end

    local font_px = opts.font_px or (primary and 34 or 28)
    local bold = opts.bold
    if bold == nil then
        bold = primary and true or false
    end
    local px = math.max(1, round(font_px * s))
    local label = opts.label or ""
    local label_w = Theme.textWidth(label, px, bold)
    local icon = opts.icon
    local icon_w = 0
    local gap = 0
    if icon == "plus" then
        icon_w, gap = round(26 * s), round(14 * s)
    elseif icon == "moon" or icon == "reorder" then
        icon_w, gap = round(28 * s), round(12 * s)
    end
    local total = icon_w + (icon and gap or 0) + label_w
    local sx = x + (w - total) / 2
    local cy = y + h / 2

    if icon == "plus" then
        Theme.drawPlus(bb, sx + icon_w / 2, cy, 12 * s, Theme.C.white, math.max(2, round(4 * s)))
    elseif icon == "moon" then
        Theme.drawMoon(bb, sx + 12 * s, cy, 12 * s, Theme.C.ink, Theme.C.white)
    elseif icon == "reorder" then
        local aw = math.max(2, round(3 * s))
        Theme.drawArrow(bb, sx + 9 * s, cy - 9 * s, "up", 8 * s, Theme.C.ink, aw)
        Theme.drawArrow(bb, sx + 21 * s, cy + 9 * s, "down", 8 * s, Theme.C.ink, aw)
    end

    local tx = sx + icon_w + (icon and gap or 0)
    if primary then
        Theme.textLeft(bb, label, px, tx, cy, Theme.C.white, bold)
    else
        Theme.textLeft(bb, label, px, tx, cy, Theme.C.ink, bold)
    end
end

function Theme.pill(bb, x, y, w, h, text, s, opts)
    opts = opts or {}
    local fill = opts.fill or Theme.C.light
    local color = opts.color or Theme.C.gray
    local px = round((opts.font_px or 27) * s)
    Theme.paintRoundedRect(bb, x, y, w, h, fill, h / 2)
    Theme.textCenter(bb, text, px, x + w / 2, y + h / 2, color, opts.bold or false, w - 10 * s)
end

-- Status / notifications -----------------------------------------------------

function Theme.getBatteryPercent()
    local ok, pct = pcall(function()
        local powerd = Device:getPowerDevice()
        return powerd and powerd:getCapacity()
    end)
    if ok and type(pct) == "number" then
        return Theme.clamp(math.floor(pct + 0.5), 0, 100)
    end
    return nil
end

function Theme.getTimeString()
    return os.date("%H:%M")
end

function Theme.formatDateLong()
    return os.date("%A") .. ", " .. tonumber(os.date("%d")) .. " " .. os.date("%B")
end

function Theme.notify(text)
    if Notification and text then
        Notification:notify(text, Notification.SOURCE_ALWAYS_SHOW)
    end
end

return Theme
