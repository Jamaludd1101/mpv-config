-- cava_osd.lua v11.0
-- Unified album-adaptive theme across Signal Path, spectrum visualizer,
-- and Apple Music / Hifinis style wrapped bilingual lyrics with real-time offset control.

local utils = require("mp.utils")

local BAR_COUNT = 64                  -- Sweet spot 32-64 bar (ubah juga bars = 64 di ~/.config/cava/mpv-bars.conf)
local LYRIC_OFFSET = 0.0
local VISUAL_LEAD = 0.14              -- Kompensasi latensi PipeWire + audio-buffer=0.2 ke USB DAC TRN Black Pearl
local SHOW_SIGNAL_PATH = false        -- Ubah ke true jika ingin Signal Path langsung tampil otomatis saat lagu mulai
local SHOW_SIDE_PANELS = true         -- Toggle fokus layar tengah via Alt+l
local AUTO_FETCH_LRCLIB = true
local SAVE_FETCHED_LRC = true
local LINE_BY_LINE_ONLY = true        -- true = lirik langsung muncul utuh per baris (stabil & rapi)
local ESTIMATE_WORD_SYNC = false
local REQUIRE_STABLE_TS_FOR_WORDS = true
local LYRIC_STYLE = "apple_clean"     -- dipakai jika LINE_BY_LINE_ONLY = false
local WORD_SCALE_BOOST = 0            -- dipakai jika LINE_BY_LINE_ONLY = false

local FONT_TITLE = "Netflix Sans Bold"
local FONT_LYRIC = "Netflix Sans Bold"
local FONT_BODY  = "Netflix Sans Medium"
local FONT_LIGHT = "Netflix Sans Light"

local DEFAULT_STOPS = {
    { 56, 189, 248 },
    { 139, 92, 246 },
    { 236, 72, 153 },
    { 251, 146, 60 },
}

-- Palet hijau khusus badge status BIT-PERFECT PATH (format ASS BGR)
local GREEN_BADGE_BG   = "577804"     -- #047857
local GREEN_BADGE_FILL = "81B910"     -- #10B981
local GREEN_BADGE_BORD = "99D334"     -- #34D399

local BS = string.char(92)
local NL = string.char(10)
local CR = string.char(13)

local function clamp(v, lo, hi)
    return math.max(lo, math.min(hi, v))
end

local function trim(s)
    return (s or ""):match("^%s*(.-)%s*$")
end

local function rgb_to_bgr_hex(rgb)
    return string.format(
        "%02X%02X%02X",
        clamp(math.floor(rgb[3] + 0.5), 0, 255),
        clamp(math.floor(rgb[2] + 0.5), 0, 255),
        clamp(math.floor(rgb[1] + 0.5), 0, 255)
    )
end

local function lerp_bgr_hex(hex_a, hex_b, f)
    f = clamp(f, 0, 1)
    local b1 = tonumber(hex_a:sub(1, 2), 16) or 255
    local g1 = tonumber(hex_a:sub(3, 4), 16) or 255
    local r1 = tonumber(hex_a:sub(5, 6), 16) or 255
    local b2 = tonumber(hex_b:sub(1, 2), 16) or 255
    local g2 = tonumber(hex_b:sub(3, 4), 16) or 255
    local r2 = tonumber(hex_b:sub(5, 6), 16) or 255
    local r = clamp(math.floor(r1 + (r2 - r1) * f + 0.5), 0, 255)
    local g = clamp(math.floor(g1 + (g2 - g1) * f + 0.5), 0, 255)
    local b = clamp(math.floor(b1 + (b2 - b1) * f + 0.5), 0, 255)
    return string.format("%02X%02X%02X", b, g, r)
end

local function rgb_to_hsl(r, g, b)
    r, g, b = r / 255, g / 255, b / 255
    local mx, mn = math.max(r, g, b), math.min(r, g, b)
    local l = (mx + mn) / 2
    if mx == mn then
        return 0, 0, l
    end
    local d = mx - mn
    local s = l > 0.5 and d / (2 - mx - mn) or d / (mx + mn)
    local h
    if mx == r then
        h = (g - b) / d + (g < b and 6 or 0)
    elseif mx == g then
        h = (b - r) / d + 2
    else
        h = (r - g) / d + 4
    end
    return h / 6, s, l
end

local function hsl_to_rgb(h, s, l)
    h = h % 1
    if s <= 0.001 then
        local v = math.floor(l * 255 + 0.5)
        return { v, v, v }
    end
    local function hue2rgb(p, q, t)
        if t < 0 then t = t + 1 end
        if t > 1 then t = t - 1 end
        if t < 1 / 6 then return p + (q - p) * 6 * t end
        if t < 1 / 2 then return q end
        if t < 2 / 3 then return p + (q - p) * (2 / 3 - t) * 6 end
        return p
    end
    local q = l < 0.5 and l * (1 + s) or l + s - l * s
    local p = 2 * l - q
    return {
        math.floor(hue2rgb(p, q, h + 1 / 3) * 255 + 0.5),
        math.floor(hue2rgb(p, q, h) * 255 + 0.5),
        math.floor(hue2rgb(p, q, h - 1 / 3) * 255 + 0.5),
    }
end

local function make_gradient(stops, n)
    local out = {}
    local segs = #stops - 1
    for i = 1, n do
        local pos = ((i - 1) / math.max(1, n - 1)) * segs
        local idx = math.min(segs, math.floor(pos) + 1)
        local f = pos - (idx - 1)
        local a, b = stops[idx], stops[idx + 1]
        local r = math.floor(a[1] + (b[1] - a[1]) * f + 0.5)
        local g = math.floor(a[2] + (b[2] - a[2]) * f + 0.5)
        local bl = math.floor(a[3] + (b[3] - a[3]) * f + 0.5)
        out[i] = string.format("%02X%02X%02X", bl, g, r)
    end
    return out
end

local function esc_ass(s)
    return (s or ""):gsub(BS, " "):gsub("{", "("):gsub("}", ")")
end

local function utf8_len(s)
    s = s or ""
    local count = 0
    for i = 1, #s do
        local b = s:byte(i)
        if b < 128 or b >= 192 then
            count = count + 1
        end
    end
    return count
end

local function truncate(s, max_chars)
    s = s or ""
    if utf8_len(s) <= max_chars then
        return s
    end
    local limit = math.max(1, max_chars - 3)
    local out = {}
    local n = 0
    local i = 1
    local total = #s
    while i <= total do
        local b = s:byte(i)
        local step = 1
        if b >= 240 then
            step = 4
        elseif b >= 224 then
            step = 3
        elseif b >= 192 then
            step = 2
        end
        n = n + 1
        if n > limit then
            break
        end
        out[#out + 1] = s:sub(i, math.min(total, i + step - 1))
        i = i + step
    end
    return table.concat(out) .. "..."
end

local function wrap_lines(s, max_chars, max_lines)
    s = trim(s)
    if s == "" then
        return {}
    end
    local words = {}
    for w in s:gmatch("%S+") do
        words[#words + 1] = w
    end
    if #words == 0 then
        return {}
    end
    local lines = {}
    local cur = {}
    local cur_len = 0
    for _, w in ipairs(words) do
        local wlen = utf8_len(w)
        local add = (cur_len == 0) and wlen or (wlen + 1)
        if cur_len + add <= max_chars or cur_len == 0 then
            cur[#cur + 1] = w
            cur_len = cur_len + add
        else
            lines[#lines + 1] = table.concat(cur, " ")
            if max_lines and #lines >= max_lines then
                return lines
            end
            cur = { w }
            cur_len = wlen
        end
    end
    if #cur > 0 and (not max_lines or #lines < max_lines) then
        lines[#lines + 1] = table.concat(cur, " ")
    end
    return lines
end

local function url_encode(str)
    if not str then return "" end
    str = str:gsub(NL, " ")
    str = str:gsub("([^%w%-_%.~])", function(c)
        return string.format("%%%02X", string.byte(c))
    end)
    return str
end

local function fmt_sec(sec)
    sec = math.max(0, math.floor(tonumber(sec) or 0))
    local m = math.floor(sec / 60)
    local s = sec % 60
    return string.format("%02d:%02d", m, s)
end

-- ==========    ASS VECTOR & DRAWING HELPERS    ==========

local function rect(x, y, w, h, bgr, alpha)
    if h < 0.8 or w < 0.8 then
        return ""
    end
    return string.format(
        "{%san7%spos(0,0)%sbord0%sshad0%s1c&H%s&%s1a&H%02X&%sp1}m %.1f %.1f l %.1f %.1f %.1f %.1f %.1f %.1f{%sp0}%s",
        BS, BS, BS, BS, BS, bgr, BS, alpha, BS, x, y, x + w, y, x + w, y + h, x, y + h, BS, NL
    )
end

local function round_rect_path(x, y, w, h, r)
    r = math.min(r, w / 2, h / 2)
    local k = r * 0.5523
    return string.format(
        "m %.1f %.1f l %.1f %.1f b %.1f %.1f %.1f %.1f %.1f %.1f l %.1f %.1f b %.1f %.1f %.1f %.1f %.1f %.1f l %.1f %.1f b %.1f %.1f %.1f %.1f %.1f %.1f l %.1f %.1f b %.1f %.1f %.1f %.1f %.1f %.1f",
        x + r, y,
        x + w - r, y,
        x + w - r + k, y, x + w, y + r - k, x + w, y + r,
        x + w, y + h - r,
        x + w, y + h - r + k, x + w - r + k, y + h, x + w - r, y + h,
        x + r, y + h,
        x + r - k, y + h, x, y + h - r + k, x, y + h - r,
        x, y + r,
        x, y + r - k, x + r - k, y, x + r, y
    )
end

local function round_rect(x, y, w, h, r, bgr, alpha, bord, bord_bgr, bord_alpha)
    if h < 1 or w < 1 then
        return ""
    end
    local path = round_rect_path(x, y, w, h, r)
    local bord_str = ""
    if bord and bord > 0 then
        bord_str = string.format(
            "%sbord%.1f%s3c&H%s&%s3a&H%02X&",
            BS, bord, BS, bord_bgr or bgr, BS, bord_alpha or 0xB0
        )
    else
        bord_str = BS .. "bord0"
    end
    return string.format(
        "{%san7%spos(0,0)%sshad0%s%s1c&H%s&%s1a&H%02X&%sp1}%s{%sp0}%s",
        BS, BS, BS, bord_str, BS, bgr, BS, alpha, BS, path, BS, NL
    )
end

local function gradient_round_card(x, y, w, h, r, bgr_left, bgr_right, alpha, bord_bgr)
    local steps = 20
    local slice_w = w / steps
    local r1 = tonumber(bgr_left:sub(5, 6), 16) or 0
    local g1 = tonumber(bgr_left:sub(3, 4), 16) or 0
    local b1 = tonumber(bgr_left:sub(1, 2), 16) or 0
    local r2 = tonumber(bgr_right:sub(5, 6), 16) or 0
    local g2 = tonumber(bgr_right:sub(3, 4), 16) or 0
    local b2 = tonumber(bgr_right:sub(1, 2), 16) or 0

    local out = {}
    for i = 1, steps do
        local f = (i - 1) / math.max(1, steps - 1)
        local cr = math.floor(r1 + (r2 - r1) * f + 0.5)
        local cg = math.floor(g1 + (g2 - g1) * f + 0.5)
        local cb = math.floor(b1 + (b2 - b1) * f + 0.5)
        local hex = string.format("%02X%02X%02X", cb, cg, cr)
        local sx = x + (i - 1) * slice_w
        local sw = (i == steps) and (x + w - sx) or (slice_w + 1.2)
        if i == 1 or i == steps then
            out[#out + 1] = round_rect(sx, y, sw, h, r * 0.55, hex, alpha)
        else
            out[#out + 1] = rect(sx, y, sw, h, hex, alpha)
        end
    end
    out[#out + 1] = round_rect(x, y, w, h, r, "000000", 0xFF, 1.1, bord_bgr or "FFFFFF", 0x9E)
    return table.concat(out)
end

local function circle_fill(cx, cy, r, bgr, alpha)
    if r < 0.8 then return "" end
    local k = r * 0.5523
    local path = string.format(
        "m %.1f %.1f b %.1f %.1f %.1f %.1f %.1f %.1f b %.1f %.1f %.1f %.1f %.1f %.1f b %.1f %.1f %.1f %.1f %.1f %.1f b %.1f %.1f %.1f %.1f %.1f %.1f",
        cx, cy - r,
        cx + k, cy - r, cx + r, cy - k, cx + r, cy,
        cx + r, cy + k, cx + k, cy + r, cx, cy + r,
        cx - k, cy + r, cx - r, cy + k, cx - r, cy,
        cx - r, cy - k, cx - k, cy - r, cx, cy - r
    )
    return string.format(
        "{%san7%spos(0,0)%sbord0%sshad0%s1c&H%s&%s1a&H%02X&%sp1}%s{%sp0}%s",
        BS, BS, BS, BS, BS, bgr, BS, alpha, BS, path, BS, NL
    )
end

local function circle_ring_ass(cx, cy, radius, thickness, bgr, alpha)
    local segs = 72
    local parts = {}
    for i = 0, segs do
        local a = (i / segs) * math.pi * 2
        local x = cx + math.cos(a) * radius
        local y = cy + math.sin(a) * radius
        parts[#parts + 1] = string.format("%s%.1f %.1f", i == 0 and "m " or "l ", x, y)
    end
    local tag = string.format(
        "{%san7%spos(0,0)%s1a&HFF&%s3c&H%s&%s3a&H%02X&%sbord%.1f%sshad0%sp1}",
        BS, BS, BS, BS, bgr, BS, alpha or 0x34, BS, thickness, BS, BS
    )
    return tag .. table.concat(parts, " ") .. "{" .. BS .. "p0}" .. NL
end

local function text_ass(align, x, y, size, bold, bgr, alpha, bord, txt, font_name, fsp, shad)
    if not txt or txt == "" then
        return ""
    end
    local fsp_tag = (fsp and fsp ~= 0) and string.format("%sfsp%.2f", BS, fsp) or ""
    local sh = shad or 0
    return string.format(
        "{%san%d%spos(%.1f,%.1f)%sfn%s%sfs%.1f%sb%d%s%s1c&H%s&%s1a&H%02X&%s3c&H07070F&%s4c&H000000&%s4a&H88&%sbord%.1f%sshad%.1f}%s%s",
        BS, align, BS, x, y, BS, font_name or FONT_BODY, BS, size, BS, bold, fsp_tag, BS, bgr, BS, alpha, BS, BS, BS, BS, bord, BS, sh, txt, NL
    )
end

-- ==========    ALBUM-ADAPTIVE UNIFIED THEME EXTRACTION    ==========

local function build_theme_from_hsl(h, raw_s, raw_l)
    local is_monochrome = (raw_s < 0.025)
    local s_main = is_monochrome and 0.06 or clamp(math.max(raw_s * 1.45, 0.56), 0.56, 0.90)
    local l_main = clamp(raw_l, 0.52, 0.64)

    local c1 = hsl_to_rgb(h - 0.04, clamp(s_main * 0.95, 0.05, 0.88), clamp(l_main + 0.08, 0.56, 0.76))
    local c2 = hsl_to_rgb(h, s_main, l_main)
    local c3 = hsl_to_rgb(h + 0.04, clamp(s_main * 1.05, 0.06, 0.92), clamp(l_main - 0.04, 0.46, 0.64))
    local c4 = hsl_to_rgb(h + 0.08, clamp(s_main * 0.90, 0.05, 0.86), clamp(l_main + 0.05, 0.54, 0.72))

    local stops = { c1, c2, c3, c4 }
    local accent_bgr = rgb_to_bgr_hex(hsl_to_rgb(h, clamp(s_main + 0.06, 0.12, 0.94), clamp(l_main + 0.16, 0.72, 0.80)))
    local ring_bgr = rgb_to_bgr_hex(c2)
    local secondary_bgr = rgb_to_bgr_hex(c4)
    local card_tint = rgb_to_bgr_hex(hsl_to_rgb(h, clamp(s_main * 0.42, 0.04, 0.36), 0.075))
    local subcard_tint = rgb_to_bgr_hex(hsl_to_rgb(h, clamp(s_main * 0.48, 0.05, 0.40), 0.115))
    local banner_bp_l = rgb_to_bgr_hex(hsl_to_rgb(h, clamp(s_main * 0.85, 0.12, 0.78), 0.28))
    local banner_bp_r = rgb_to_bgr_hex(hsl_to_rgb(h + 0.05, clamp(s_main * 0.95, 0.15, 0.85), 0.42))
    local banner_pr_l = rgb_to_bgr_hex(hsl_to_rgb(h - 0.03, clamp(s_main * 0.80, 0.12, 0.74), 0.24))
    local banner_pr_r = rgb_to_bgr_hex(hsl_to_rgb(h + 0.03, clamp(s_main * 0.88, 0.14, 0.80), 0.36))

    return {
        stops = stops,
        accent = accent_bgr,
        ring = ring_bgr,
        secondary = secondary_bgr,
        card_tint = card_tint,
        subcard_tint = subcard_tint,
        banner_bp_l = banner_bp_l,
        banner_bp_r = banner_bp_r,
        banner_pr_l = banner_pr_l,
        banner_pr_r = banner_pr_r,
    }
end

local function extract_theme(audio_path)
    local dir = audio_path:match("^(.*)/[^/]+$") or "."
    local sources = {
        audio_path,
        dir .. "/folder.jpg",
        dir .. "/cover.jpg",
        dir .. "/front.jpg",
        dir .. "/folder.png",
        dir .. "/cover.png",
    }

    local best_rgb = nil
    local best_score = -1
    local sum_r, sum_g, sum_b, sum_n = 0, 0, 0, 0

    for _, src in ipairs(sources) do
        local fcheck = io.open(src, "rb")
        if fcheck then
            fcheck:close()
            local cmd = string.format(
                "ffmpeg -loglevel error -i %q -frames:v 1 -vf scale=16:16 -f rawvideo -pix_fmt rgb24 - 2>/dev/null",
                src
            )
            local p = io.popen(cmd, "r")
            if p then
                local raw = p:read(16 * 16 * 3)
                p:close()
                if raw and #raw >= 3 then
                    for idx = 1, #raw - 2, 3 do
                        local r, g, b = raw:byte(idx, idx + 2)
                        local _, s, l = rgb_to_hsl(r, g, b)
                        if l > 0.10 and l < 0.92 then
                            sum_r = sum_r + r
                            sum_g = sum_g + g
                            sum_b = sum_b + b
                            sum_n = sum_n + 1
                            local score = (s + 0.03) * (1 - math.abs(l - 0.52))
                            if score > best_score then
                                best_score = score
                                best_rgb = { r, g, b }
                            end
                        end
                    end
                    if best_rgb then
                        break
                    end
                end
            end
        end
    end

    local genre_str = (META and META.genre or ""):lower()
    local function apply_genre_mood(h, s, l)
        local is_mono = (s < 0.04)
        if is_mono then
            if genre_str:find("rock") or genre_str:find("metal") or genre_str:find("punk") then
                return 0.02, 0.72, 0.54
            elseif genre_str:find("jazz") or genre_str:find("acoustic") or genre_str:find("folk") or genre_str:find("ballad") then
                return 0.09, 0.56, 0.58
            elseif genre_str:find("edm") or genre_str:find("electro") or genre_str:find("dance") or genre_str:find("phonk") or genre_str:find("synth") then
                return 0.78, 0.78, 0.60
            elseif genre_str:find("hip") or genre_str:find("rap") or genre_str:find("trap") or genre_str:find("r&b") or genre_str:find("soul") then
                return 0.07, 0.68, 0.56
            elseif genre_str:find("pop") then
                return 0.90, 0.68, 0.62
            elseif genre_str:find("lo%-fi") or genre_str:find("lofi") or genre_str:find("ambient") or genre_str:find("chill") then
                return 0.58, 0.48, 0.62
            elseif genre_str:find("class") or genre_str:find("soundtrack") or genre_str:find("orchestr") then
                return 0.12, 0.46, 0.60
            end
        else
            if genre_str:find("rock") or genre_str:find("metal") or genre_str:find("punk") then
                s = clamp(s * 1.12, 0.50, 0.92)
                l = clamp(l - 0.02, 0.48, 0.62)
            elseif genre_str:find("edm") or genre_str:find("electro") or genre_str:find("dance") or genre_str:find("phonk") or genre_str:find("synth") then
                s = clamp(s * 1.18, 0.58, 0.95)
                l = clamp(l + 0.02, 0.52, 0.66)
            elseif genre_str:find("jazz") or genre_str:find("acoustic") or genre_str:find("folk") or genre_str:find("ballad") or genre_str:find("class") then
                s = clamp(s * 0.88, 0.36, 0.74)
                l = clamp(l + 0.02, 0.52, 0.66)
            elseif genre_str:find("lo%-fi") or genre_str:find("lofi") or genre_str:find("ambient") or genre_str:find("chill") then
                s = clamp(s * 0.82, 0.32, 0.66)
                l = clamp(l + 0.04, 0.54, 0.68)
            end
        end
        return h, s, l
    end

    if best_rgb then
        local h, s, l = rgb_to_hsl(best_rgb[1], best_rgb[2], best_rgb[3])
        if s < 0.04 and sum_n > 0 then
            h, s, l = rgb_to_hsl(sum_r / sum_n, sum_g / sum_n, sum_b / sum_n)
        end
        h, s, l = apply_genre_mood(h, s, l)
        return build_theme_from_hsl(h, s, l)
    end
    local gh, gs, gl = apply_genre_mood(0.56, 0.02, 0.58)
    return build_theme_from_hsl(gh, gs, gl)
end

-- ==========    CLUSTER-AWARE ENHANCED + BILINGUAL LRC PARSER    ==========

local function parse_word_tags(raw_txt, base_t, file_offset)
    if not raw_txt:find("<%d+:%d+%.?%d*>") then
        return nil, trim(raw_txt), nil
    end

    local words = {}
    local clean_parts = {}
    local pos = 1
    local cur_t = base_t
    local trailing_t = nil

    while pos <= #raw_txt do
        local s, e, mm, ss = raw_txt:find("<(%d+):(%d+%.?%d*)>", pos)
        if s then
            if s > pos then
                local chunk = trim(raw_txt:sub(pos, s - 1))
                if chunk ~= "" then
                    for w in chunk:gmatch("%S+") do
                        words[#words + 1] = { t = cur_t, text = esc_ass(w) }
                        clean_parts[#clean_parts + 1] = esc_ass(w)
                    end
                end
            end
            cur_t = math.max(0, (tonumber(mm) or 0) * 60 + (tonumber(ss) or 0) - file_offset)
            trailing_t = cur_t
            pos = e + 1
        else
            local chunk = trim(raw_txt:sub(pos))
            if chunk ~= "" then
                for w in chunk:gmatch("%S+") do
                    words[#words + 1] = { t = cur_t, text = esc_ass(w) }
                    clean_parts[#clean_parts + 1] = esc_ass(w)
                end
                trailing_t = nil
            end
            break
        end
    end

    if #words == 0 then
        return nil, trim(raw_txt:gsub("<%d+:%d+%.?%d*>", "")), nil
    end

    -- Perbaiki kluster timestamp kata kembar (zero_gap_words, mis. <00:00.82>DJ <00:00.82>soltou)
    -- dan jaga urutan monotonik tanpa melampaui timestamp kata berikutnya.
    local n = #words
    local i = 1
    while i <= n do
        local j = i
        while j < n and math.abs(words[j + 1].t - words[i].t) < 0.005 do
            j = j + 1
        end
        if j > i then
            local count = j - i + 1
            local has_next = (j < n)
            local raw_next_t = has_next and words[j + 1].t or (trailing_t or (words[i].t + 0.16 * count))
            local avail = raw_next_t - words[i].t
            local span
            if has_next and avail > 0.01 then
                -- Hormati batas kata berikutnya agar tidak bertumpuk atau berkedip saat rap cepat
                span = avail
            elseif trailing_t and trailing_t > words[i].t + 0.01 then
                span = trailing_t - words[i].t
            else
                span = math.max(0.06 * count, avail)
            end
            local total_wt = 0
            local wts = {}
            for k = i, j do
                local wt = math.max(1.5, utf8_len(words[k].text))
                wts[k] = wt
                total_wt = total_wt + wt
            end
            local cursor = words[i].t
            for k = i, j do
                words[k].t = cursor
                cursor = cursor + span * (wts[k] / total_wt)
            end
        end
        i = j + 1
    end

    -- Pastikan tidak ada timestamp mundur pada sisa baris
    for k = 2, n do
        if words[k].t < words[k - 1].t then
            words[k].t = words[k - 1].t + 0.03
        end
    end

    return words, table.concat(clean_parts, " "), trailing_t
end

local function clean_translation_text(t)
    t = trim(t)
    local unwrapped = t:match("^%((.+)%)$") or t:match("^（(.+)）$")
    if unwrapped and trim(unwrapped) ~= "" then
        return trim(unwrapped)
    end
    return t
end

local function parse_lrc_content(content)
    if not content or content == "" then
        return {}, "none"
    end

    -- Baca tag standar [offset:ms] (positif mempercepat lirik, negatif memundurkan lirik)
    local file_offset = 0
    for raw_hdr in content:gmatch("[^" .. NL .. "]+") do
        local line_hdr = raw_hdr:gsub(CR, "")
        local off_str = line_hdr:match("^%s*%[[Oo][Ff][Ff][Ss][Ee][Tt]:%s*([%+%-]?%d+%.?%d*)%s*%]")
        if off_str then
            file_offset = (tonumber(off_str) or 0) / 1000
            break
        end
    end

    local raw_entries = {}
    local has_word_sync = false
    local word_sync_count = 0
    local is_stable_ts = content:lower():find("%[re:stable%-ts%]") ~= nil

    for raw in content:gmatch("[^" .. NL .. "]+") do
        local line = raw:gsub(CR, "")
        local timestamps = {}
        local rest = line
        while true do
            local mm, ss, tail = rest:match("^%s*%[(%d+):(%d+%.?%d*)%](.*)$")
            if mm and ss then
                timestamps[#timestamps + 1] = math.max(0, (tonumber(mm) or 0) * 60 + (tonumber(ss) or 0) - file_offset)
                rest = tail
            else
                break
            end
        end

        if #timestamps > 0 then
            local words, clean_text, trailing_t = parse_word_tags(rest, timestamps[1], file_offset)
            local inline_trans = nil

            if clean_text and clean_text ~= "" then
                local main_part, tr_part = clean_text:match("^(.-)%s+|%s+(.+)$")
                if not main_part then
                    main_part, tr_part = clean_text:match("^(.-)%s+//%s+(.+)$")
                end
                if main_part and tr_part and trim(main_part) ~= "" and trim(tr_part) ~= "" then
                    clean_text = trim(main_part)
                    inline_trans = clean_translation_text(tr_part)
                end

                if (not LINE_BY_LINE_ONLY) and words and (not REQUIRE_STABLE_TS_FOR_WORDS or is_stable_ts) then
                    has_word_sync = true
                    word_sync_count = word_sync_count + 1
                end

                for idx, ts in ipairs(timestamps) do
                    local shifted_words = nil
                    local delta = ts - timestamps[1]
                    if words then
                        shifted_words = {}
                        for wi, w in ipairs(words) do
                            shifted_words[wi] = { t = math.max(0, w.t + delta), text = w.text }
                        end
                    end
                    raw_entries[#raw_entries + 1] = {
                        t = ts,
                        end_t = trailing_t and math.max(0, trailing_t + delta) or nil,
                        text = clean_text,
                        words = shifted_words,
                        inline_trans = inline_trans,
                        is_break = false,
                        is_paren = (clean_text:match("^%(.+%)$") ~= nil) or (clean_text:match("^（.+）$") ~= nil),
                        order = #raw_entries + idx * 0.001,
                    }
                end
            else
                -- Baris kosong [mm:ss.xx]: simpan sementara sebagai kandidat jeda instrumen
                for idx, ts in ipairs(timestamps) do
                    raw_entries[#raw_entries + 1] = {
                        t = ts,
                        end_t = nil,
                        text = "",
                        words = nil,
                        inline_trans = nil,
                        is_break = true,
                        is_paren = false,
                        order = #raw_entries + idx * 0.001,
                    }
                end
            end
        end
    end

    -- Buang baris kosong penutup di EOF yang timestamp-nya mundur (sebelum diurutkan)
    local last_lyric_t = -1
    local last_non_break_idx = 0
    for i = #raw_entries, 1, -1 do
        if not raw_entries[i].is_break then
            last_non_break_idx = i
            last_lyric_t = raw_entries[i].t
            break
        end
    end

    if last_non_break_idx > 0 then
        for i = #raw_entries, last_non_break_idx + 1, -1 do
            if raw_entries[i].is_break and raw_entries[i].t < last_lyric_t then
                table.remove(raw_entries, i)
            end
        end
    end

    table.sort(raw_entries, function(a, b)
        if math.abs(a.t - b.t) < 0.001 then
            return a.order < b.order
        end
        return a.t < b.t
    end)

    -- Penggabungan terjemahan ketat: hanya jika salah satu baris dibungkus kurung (...).
    -- Pemisah inline (| / //) dan .id.lrc sudah ditangani terpisah; dua lirik asli berdekatan
    -- tidak akan pernah salah digabung sebagai terjemahan.
    local grouped = {}
    for _, item in ipairs(raw_entries) do
        local prev = grouped[#grouped]
        local can_merge = prev
            and (not prev.is_break)
            and (not item.is_break)
            and math.abs(item.t - prev.t) < 0.06
            and (item.is_paren or prev.is_paren)

        if can_merge then
            if not prev.trans then
                if prev.is_paren and not item.is_paren then
                    prev.trans = clean_translation_text(prev.text)
                    prev.text = item.text
                    prev.words = item.words
                    prev.end_t = item.end_t
                    prev.is_paren = false
                else
                    prev.trans = clean_translation_text(item.text)
                    if not prev.words and item.words then
                        prev.words = item.words
                        prev.end_t = item.end_t
                    end
                end
            end
        else
            -- Hindari dua baris is_break bertumpuk pada timestamp identik
            if item.is_break and prev and prev.is_break and math.abs(item.t - prev.t) < 0.06 then
                -- lewati duplikat jeda instrumen
            else
                grouped[#grouped + 1] = {
                    t = item.t,
                    end_t = item.end_t,
                    text = item.text,
                    words = (not LINE_BY_LINE_ONLY and not item.is_break and (not REQUIRE_STABLE_TS_FOR_WORDS or is_stable_ts)) and item.words or nil,
                    trans = item.inline_trans,
                    is_break = item.is_break,
                    is_paren = item.is_paren,
                }
            end
        end
    end

    local lyric_count = 0
    for _, ln in ipairs(grouped) do
        if not ln.is_break then
            lyric_count = lyric_count + 1
        end
    end

    local ws_mode = "none"
    if has_word_sync and lyric_count > 0 then
        if word_sync_count >= lyric_count then
            ws_mode = "full"
        else
            ws_mode = "partial"
        end
    end
    return grouped, ws_mode
end

local function load_local_lyrics(audio_path)
    local base = audio_path:gsub("%.[^./]+$", "")
    local candidates = {
        { path = base .. ".lrc",  label = "LRC" },
        { path = base .. ".LRC",  label = "LRC" },
        { path = base .. ".mlrc", label = "MLRC" },
        { path = base .. ".MLRC", label = "MLRC" },
    }
    for _, c in ipairs(candidates) do
        local f = io.open(c.path, "r")
        if f then
            local content = f:read("*a") or ""
            f:close()
            local lines, has_ws = parse_lrc_content(content)
            if #lines > 0 then
                local id_file = io.open(base .. ".id.lrc", "r")
                if id_file then
                    local id_content = id_file:read("*a") or ""
                    id_file:close()
                    local id_lines = parse_lrc_content(id_content)
                    for _, ln in ipairs(lines) do
                        if not ln.is_break and not ln.trans then
                            for _, tr in ipairs(id_lines) do
                                if not tr.is_break and math.abs(ln.t - tr.t) < 0.15 then
                                    ln.trans = clean_translation_text(tr.text)
                                    break
                                end
                            end
                        end
                    end
                end
                local suffix = has_ws == "full" and " • WORD" or (has_ws == "partial" and " • PARTIAL" or "")
                return lines, c.label .. suffix
            end
        end
    end

    local tag_keys = {
        "metadata/by-key/SYNCEDLYRICS",
        "metadata/by-key/syncedlyrics",
        "metadata/by-key/LYRICS",
        "metadata/by-key/lyrics",
        "metadata/by-key/USLT",
    }
    for _, key in ipairs(tag_keys) do
        local embedded = mp.get_property(key, "")
        if embedded and embedded ~= "" then
            local lines, has_ws = parse_lrc_content(embedded)
            if #lines > 0 then
                local suffix = has_ws == "full" and " • WORD" or (has_ws == "partial" and " • PARTIAL" or "")
                return lines, "TAG" .. suffix
            end
        end
    end
    return {}, ""
end

local function compute_word_scale(prog, max_boost)
    prog = clamp(prog, 0, 1)
    -- Kurva ease-out naik cepat lalu turun halus (cubic easing) agar pop kata lebih lembut
    local wave
    if prog < 0.28 then
        local t = prog / 0.28
        wave = 1 - (1 - t) * (1 - t) * (1 - t)
    else
        local t = (prog - 0.28) / 0.72
        wave = math.cos(t * (math.pi / 2)) ^ 1.35
    end
    return math.floor(100 + max_boost * wave + 0.5)
end

local THEME = build_theme_from_hsl(0.56, 0.72, 0.58)

local function build_apple_style_active_stanza(entry, next_line_t, sync_t, max_chars_per_line, max_boost)
    if not entry or entry.is_break or not entry.text or entry.text == "" then
        return "", 0
    end
    if LINE_BY_LINE_ONLY then
        local wlines = wrap_lines(entry.text, max_chars_per_line, 3)
        return table.concat(wlines, BS .. "N"), math.max(1, #wlines)
    end

    local line_end = entry.end_t or next_line_t
    local word_slots = {}

    if entry.words and #entry.words > 0 then
        local n = #entry.words
        for i, w in ipairs(entry.words) do
            local t0 = w.t
            local raw_t1
            if i < n then
                raw_t1 = entry.words[i + 1].t
            else
                local natural_end = math.max(line_end, t0 + 0.50)
                if next_line_t > t0 and (next_line_t - t0) <= 2.4 then
                    raw_t1 = next_line_t - 0.03
                else
                    raw_t1 = math.min(next_line_t - 0.03, natural_end + 0.40)
                end
            end
            if raw_t1 <= t0 then
                raw_t1 = t0 + 0.04
            end
            word_slots[#word_slots + 1] = {
                raw = w.text,
                t0 = t0,
                t1 = raw_t1,
                is_last = (i == n),
            }
        end
    else
        local raw_words = {}
        for w in entry.text:gmatch("%S+") do
            raw_words[#raw_words + 1] = w
        end
        if #raw_words == 0 then
            return "", 0
        end

        if not ESTIMATE_WORD_SYNC then
            local wlines = wrap_lines(entry.text, max_chars_per_line, 3)
            return table.concat(wlines, BS .. "N"), math.max(1, #wlines)
        end

        local weights = {}
        local total_w = 0
        for idx, w in ipairs(raw_words) do
            local wt = math.max(1.5, utf8_len(w))
            weights[idx] = wt
            total_w = total_w + wt
        end
        local dur = clamp((next_line_t - entry.t) * 0.94, 0.45, 9.5)
        local cursor = entry.t
        for idx, w in ipairs(raw_words) do
            local slot = math.max(0.08, dur * weights[idx] / total_w)
            local t1 = (idx == #raw_words) and math.max(cursor + slot, next_line_t - 0.03) or (cursor + slot)
            word_slots[#word_slots + 1] = {
                raw = w,
                t0 = cursor,
                t1 = t1,
                is_last = (idx == #raw_words),
            }
            cursor = cursor + slot
        end
    end

    -- Tentukan TEPAT SATU kata aktif per frame agar tidak pernah 2 kata menyala bersamaan
    local active_word_idx = 0
    for i, ws in ipairs(word_slots) do
        if sync_t >= ws.t0 then
            active_word_idx = i
        else
            break
        end
    end
    local all_done = false
    if active_word_idx == #word_slots and active_word_idx > 0 then
        local last_ws = word_slots[active_word_idx]
        if sync_t >= last_ws.t1 then
            all_done = true
        end
    end

    local wrapped_rows = {}
    local cur_row = {}
    local cur_len = 0
    for idx, ws in ipairs(word_slots) do
        ws.idx = idx
        local wlen = utf8_len(ws.raw)
        local add = (cur_len == 0) and wlen or (wlen + 1)
        if cur_len + add <= max_chars_per_line or cur_len == 0 then
            cur_row[#cur_row + 1] = ws
            cur_len = cur_len + add
        else
            wrapped_rows[#wrapped_rows + 1] = cur_row
            cur_row = { ws }
            cur_len = wlen
        end
    end
    if #cur_row > 0 then
        wrapped_rows[#wrapped_rows + 1] = cur_row
    end

    local is_clean = (LYRIC_STYLE == "apple_clean")
    local eff_boost_cap = is_clean and (WORD_SCALE_BOOST or 0) or (max_boost or 16)
    local lines_out = {}

    for _, row in ipairs(wrapped_rows) do
        local row_parts = {}
        for idx_in_row, ws in ipairs(row) do
            local trailing_space = (idx_in_row < #row) and " " or ""
            local is_active_w = (not all_done and ws.idx == active_word_idx)
            local is_past_w = (all_done or ws.idx < active_word_idx)

            local styled
            if is_active_w then
                local raw_dur = math.max(0.05, ws.t1 - ws.t0)
                local prog = clamp((sync_t - ws.t0) / raw_dur, 0, 1)
                if eff_boost_cap > 0 then
                    local speed_damp = clamp((raw_dur - 0.05) / 0.16, 0.35, 1.0)
                    local sc = compute_word_scale(prog, eff_boost_cap * speed_damp)
                    local col_hex = (prog < 0.45) and THEME.accent or lerp_bgr_hex(THEME.accent, "FFFFFF", (prog - 0.45) / 0.55)
                    styled = string.format(
                        "{%s1c&H%s&%s1a&H00&%sb1%sfscx%d%sfscy%d}%s{%s1c&HFFFFFF&%s1a&H00&%sb1%sfscx100%sfscy100}%s",
                        BS, col_hex, BS, BS, BS, sc, BS, sc, ws.raw, BS, BS, BS, BS, BS, trailing_space
                    )
                else
                    -- Mode apple_clean: transisi warna aksen album ke putih bersih tanpa loncatan ukuran
                    local col_hex = (prog < 0.30) and lerp_bgr_hex("FFFFFF", THEME.accent, 0.56)
                        or lerp_bgr_hex(THEME.accent, "FFFFFF", (prog - 0.30) / 0.70)
                    styled = string.format(
                        "{%s1c&H%s&%s1a&H00&%sb1}%s%s",
                        BS, col_hex, BS, BS, ws.raw, trailing_space
                    )
                end
            elseif is_past_w then
                styled = string.format(
                    "{%s1c&HFFFFFF&%s1a&H00&%sb1}%s%s",
                    BS, BS, BS, ws.raw, trailing_space
                )
            else
                -- Kata belum dinyanyikan: lebih lembut & elegan (gaya Apple Music)
                styled = string.format(
                    "{%s1c&HE2E8F0&%s1a&H62&%sb1}%s%s",
                    BS, BS, BS, ws.raw, trailing_space
                )
            end
            row_parts[#row_parts + 1] = styled
        end
        lines_out[#lines_out + 1] = table.concat(row_parts, "")
    end

    return table.concat(lines_out, BS .. "N"), #lines_out
end

-- ==========    AUDIO DEVICE & SIGNAL PATH TELEMETRY (DYNAMIC ALSA)    ==========

local OUTPUT_LABEL = "SPEAKER LAPTOP"
local LAST_OUTPUT_CHECK = -10
local ALSA_CACHE = { ts = -10, running = false, rate = nil, fmt = nil, is_usb = false, card_id = "" }

local function format_sink_name(raw)
    local s = trim(raw)
    if s == "" then
        return "SPEAKER LAPTOP"
    end
    local low = s:lower()
    if low:find("te%-c") or low:find("ttgk") or low:find("black pearl") then
        return "TRN TE-C"
    end
    if low:find("audio bawaan") or low:find("pci%-0000_05_00%.6") or low:find("alc257") or low:find("built%-in") then
        return "SPEAKER LAPTOP"
    end
    return truncate(s:upper(), 18)
end

local function detect_output_label(force)
    local now = mp.get_time()
    if not force and (now - LAST_OUTPUT_CHECK) < 1.5 then
        return OUTPUT_LABEL
    end
    LAST_OUTPUT_CHECK = now

    local dev = trim(mp.get_property("audio-device", ""))
    local low = dev:lower()
    if low ~= "" and low ~= "auto" and low ~= "pipewire" then
        local dev_present = false
        local dev_list = mp.get_property_native("audio-device-list", {}) or {}
        if type(dev_list) == "table" and #dev_list > 0 then
            for _, d in ipairs(dev_list) do
                if type(d) == "table" and tostring(d.name or ""):lower() == low then
                    dev_present = true
                    break
                end
            end
        end
        if dev_present then
            OUTPUT_LABEL = format_sink_name(dev)
            return OUTPUT_LABEL
        end
    end

    local p = io.popen("wpctl inspect @DEFAULT_AUDIO_SINK@ 2>/dev/null")
    if p then
        local info = p:read("*a") or ""
        p:close()
        local desc = info:match('node%.description%s*=%s*"([^"]+)"')
            or info:match('node%.nick%s*=%s*"([^"]+)"')
            or info:match('node%.name%s*=%s*"([^"]+)"')
        if desc and desc ~= "" then
            OUTPUT_LABEL = format_sink_name(desc)
            return OUTPUT_LABEL
        end
    end

    OUTPUT_LABEL = "SPEAKER LAPTOP"
    return OUTPUT_LABEL
end

local function list_dir_matches(dir_path, pattern, fallback_list)
    local entries = utils.readdir(dir_path)
    local out = {}
    if type(entries) == "table" then
        for _, name in ipairs(entries) do
            if name:match(pattern) then
                out[#out + 1] = name
            end
        end
        table.sort(out)
        return out
    end
    return fallback_list or {}
end

local function file_exists(path)
    local f = io.open(path, "r")
    if f then
        f:close()
        return true
    end
    return false
end

local function scan_running_alsa_hw_params()
    local now = mp.get_time()
    if (now - ALSA_CACHE.ts) < 0.25 then
        return ALSA_CACHE
    end

    local cards = list_dir_matches(
        "/proc/asound",
        "^card%d+$",
        { "card0", "card1", "card2", "card3", "card4", "card5" }
    )
    local best = nil
    for _, card in ipairs(cards) do
        local card_dir = "/proc/asound/" .. card
        local is_usb_card = file_exists(card_dir .. "/usbid") or file_exists(card_dir .. "/stream0")
        local card_id = ""
        local fid = io.open(card_dir .. "/id", "r")
        if fid then
            card_id = trim(fid:read("*l") or "")
            fid:close()
            local low_id = card_id:lower()
            if low_id:find("tec") or low_id:find("usb") or low_id:find("dac") or low_id:find("pearl") then
                is_usb_card = true
            end
        end

        local pcms = list_dir_matches(card_dir, "^pcm%d+p$", { "pcm0p", "pcm1p", "pcm2p" })
        for _, pcm in ipairs(pcms) do
            local pcm_dir = card_dir .. "/" .. pcm
            local subs = list_dir_matches(pcm_dir, "^sub%d+$", { "sub0", "sub1" })
            for _, sub in ipairs(subs) do
                local hw_path = pcm_dir .. "/" .. sub .. "/hw_params"
                local f = io.open(hw_path, "r")
                if f then
                    local hw_txt = f:read("*a") or ""
                    f:close()
                    if hw_txt:match("state:%s*RUNNING") then
                        local r_str = hw_txt:match("rate:%s*(%d+)")
                        local f_str = hw_txt:match("format:%s*([%w_]+)")
                        local candidate = {
                            ts = now,
                            running = true,
                            rate = r_str and tonumber(r_str) or nil,
                            fmt = f_str,
                            is_usb = is_usb_card,
                            card_id = card_id,
                        }
                        if is_usb_card then
                            ALSA_CACHE = candidate
                            return ALSA_CACHE
                        elseif not best then
                            best = candidate
                        end
                    end
                end
            end
        end
    end

    if best then
        ALSA_CACHE = best
    else
        ALSA_CACHE = { ts = now, running = false, rate = nil, fmt = nil, is_usb = false, card_id = "" }
    end
    return ALSA_CACHE
end

local function has_active_dsp_filters()
    local af_list = mp.get_property_native("af", {}) or {}
    local speed = mp.get_property_number("speed", 1.0) or 1.0
    local speed_neutral = math.abs(speed - 1.0) < 0.001
    local active_dsp = {}
    for _, filt in ipairs(af_list) do
        local fname = ""
        local enabled = true
        if type(filt) == "table" then
            fname = tostring(filt.name or ""):lower()
            if filt.enabled == false then
                enabled = false
            end
        elseif type(filt) == "string" then
            fname = filt:lower()
        end
        if enabled and fname ~= "" then
            local is_neutral_scaletempo = (fname == "scaletempo" or fname == "scaletempo2") and speed_neutral
            if not is_neutral_scaletempo then
                active_dsp[#active_dsp + 1] = fname
            end
        end
    end
    return (#active_dsp > 0) or (not speed_neutral), #active_dsp, speed_neutral
end

local function get_signal_path_info()
    detect_output_label(false)
    local codec = (mp.get_property("audio-codec-name", "FLAC") or "FLAC"):upper()
    local in_rate = mp.get_property_number("audio-params/samplerate", 0) or 0
    local out_rate = mp.get_property_number("audio-out-params/samplerate", in_rate) or in_rate
    local in_fmt = mp.get_property("audio-params/format", "") or ""
    local out_fmt = mp.get_property("audio-out-params/format", in_fmt) or in_fmt
    local vol = mp.get_property_number("volume", 100) or 100
    local ao = (mp.get_property("current-ao", "pipewire") or "pipewire"):upper()
    local alsa = scan_running_alsa_hw_params()

    local out_low = OUTPUT_LABEL:lower()
    local is_usb_label = (OUTPUT_LABEL == "TRN TE-C")
        or (out_low:find("usb", 1, true) ~= nil)
        or (out_low:find("dac", 1, true) ~= nil)
    local is_dac
    if alsa.running then
        -- Percaya hardware ALSA yang benar-benar RUNNING, bukan label konfigurasi statis
        is_dac = alsa.is_usb
        if is_dac and not is_usb_label then
            OUTPUT_LABEL = format_sink_name(alsa.card_id ~= "" and alsa.card_id or "TRN TE-C")
        elseif not is_dac and is_usb_label then
            OUTPUT_LABEL = "SPEAKER LAPTOP"
        end
    else
        is_dac = is_usb_label
    end

    local hw_rate = (alsa.running and alsa.rate) or out_rate
    local hw_fmt = (alsa.running and alsa.fmt) or out_fmt

    local bits = "24-bit"
    if in_fmt:find("16") then
        bits = "16-bit"
    elseif in_fmt:find("24") then
        bits = "24-bit"
    elseif in_fmt:find("32") then
        bits = "32-bit"
    end

    local in_khz = in_rate > 0 and string.format("%.1f kHz", in_rate / 1000) or "-"
    local hw_khz = hw_rate > 0 and string.format("%.1f kHz", hw_rate / 1000) or in_khz

    local vol_ok = math.abs(vol - 100) < 0.5
    local dsp_active, dsp_count, speed_neutral = has_active_dsp_filters()
    local af_ok = not dsp_active
    local rate_ok = (in_rate > 0 and hw_rate > 0 and hw_rate == in_rate)
    local is_bitperfect = is_dac and vol_ok and af_ok and rate_ok

    local reasons = {}
    if not is_dac then
        reasons[#reasons + 1] = "Speaker mixer"
    end
    if not vol_ok then
        reasons[#reasons + 1] = string.format("Volume %.0f%%", vol)
    end
    if not af_ok then
        if not speed_neutral then
            reasons[#reasons + 1] = "Playback speed diubah"
        else
            reasons[#reasons + 1] = string.format("%d DSP/EQ aktif", dsp_count)
        end
    end
    if not rate_ok and in_rate > 0 and hw_rate > 0 then
        reasons[#reasons + 1] = string.format("%s -> %s", in_khz, hw_khz)
    end

    return {
        is_bitperfect = is_bitperfect,
        is_dac = is_dac,
        codec = codec,
        bits = bits,
        in_rate = in_rate,
        hw_rate = hw_rate,
        in_khz = in_khz,
        hw_khz = hw_khz,
        ao = ao,
        vol = vol,
        vol_ok = vol_ok,
        af_ok = af_ok,
        rate_ok = rate_ok,
        hw_fmt = hw_fmt,
        alsa_running = alsa.running,
        reason_str = #reasons > 0 and table.concat(reasons, " • ") or "Volume 100% • Direct Hardware Rate",
    }
end

local COLORS = make_gradient(THEME.stops, BAR_COUNT)

local META = {
    title = "",
    artist = "",
    album = "",
    date = "",
    genre = "",
    track = "",
    tech = "",
}
local UP_NEXT = {}
local LRC_LINES = {}
local LRC_SOURCE = ""
local ACTIVE_DELAY = LYRIC_OFFSET
local CURRENT_TRACK_TOKEN = 0
local CURRENT_AUDIO_PATH = ""
local HAS_SAVED_OFFSET = false
local LOADING_OFFSET = false
local LRC_WARN = ""
local SAVE_TIMER = nil
local OSD_TOAST_TEXT = ""
local OSD_TOAST_UNTIL = 0
local LAST_CAVA_LINE = string.rep("0;", BAR_COUNT)
local PREV_PLAYING_MSG = nil

local OFFSET_STORE_PATH = mp.command_native({ "expand-path", "~~/lyric_offsets.json" })
local LYRIC_OFFSETS = {}

local function load_offset_store()
    local f = io.open(OFFSET_STORE_PATH, "r")
    if not f then
        return {}
    end
    local raw = f:read("*a") or ""
    f:close()
    if raw == "" then
        return {}
    end
    local parsed = utils.parse_json(raw)
    if type(parsed) == "table" then
        return parsed
    end
    return {}
end

local function flush_offset_store()
    if SAVE_TIMER then
        SAVE_TIMER:kill()
        SAVE_TIMER = nil
    end
    local encoded = utils.format_json(LYRIC_OFFSETS)
    if not encoded then
        return
    end
    local f = io.open(OFFSET_STORE_PATH, "w")
    if f then
        f:write(encoded)
        f:close()
    end
end

local function schedule_offset_save()
    if SAVE_TIMER then
        SAVE_TIMER:kill()
    end
    SAVE_TIMER = mp.add_timeout(0.35, flush_offset_store)
end

local function round_offset(v)
    return math.floor((tonumber(v) or 0) * 100 + 0.5) / 100
end

local function record_current_offset(val)
    if not running or LOADING_OFFSET or CURRENT_AUDIO_PATH == "" then
        return
    end
    local r = round_offset(val)
    if math.abs(r) < 0.005 then
        if LYRIC_OFFSETS[CURRENT_AUDIO_PATH] ~= nil then
            LYRIC_OFFSETS[CURRENT_AUDIO_PATH] = nil
            HAS_SAVED_OFFSET = false
            schedule_offset_save()
        end
    else
        local prev = LYRIC_OFFSETS[CURRENT_AUDIO_PATH]
        if prev == nil or math.abs((tonumber(prev) or 0) - r) >= 0.005 then
            LYRIC_OFFSETS[CURRENT_AUDIO_PATH] = r
            HAS_SAVED_OFFSET = true
            schedule_offset_save()
        end
    end
end

LYRIC_OFFSETS = load_offset_store()

local overlay = mp.create_osd_overlay("ass-events")
local peaks = {}
local peak_vel = {}
for i = 1, BAR_COUNT do
    peaks[i] = 0
    peak_vel[i] = 0
end

local running = false
local pipe = nil
local timer = nil

local function is_audio_file()
    if mp.get_property("wayland-app-id", "") == "mpv-music" then
        return true
    end
    local p = (mp.get_property("path", "") .. " " .. mp.get_property("filename", "")):lower()
    return p:match("%.(flac|mp3|m4a|aac|ogg|opus|wav|alac|wv|ape|dsf|dff)$") ~= nil
        or p:find("/musik", 1, true) ~= nil
end

local function compute_lrc_warn()
    LRC_WARN = ""
    local track_dur = mp.get_property_number("duration", 0) or 0
    if #LRC_LINES == 0 or track_dur <= 5 then
        return
    end
    local last_t = 0
    for i = #LRC_LINES, 1, -1 do
        if not LRC_LINES[i].is_break then
            last_t = LRC_LINES[i].t or 0
            break
        end
    end
    if last_t > track_dur + 1.5 then
        LRC_WARN = string.format("LIRIK +%.0fs", last_t - track_dur)
    end
end

local function fetch_lrclib_async(audio_path, track_token)
    if not AUTO_FETCH_LRCLIB then
        return
    end
    local title = trim(mp.get_property("metadata/by-key/title") or mp.get_property("metadata/by-key/TITLE") or "")
    local artist = trim(mp.get_property("metadata/by-key/artist") or mp.get_property("metadata/by-key/ARTIST") or "")
    local album = trim(mp.get_property("metadata/by-key/album") or mp.get_property("metadata/by-key/ALBUM") or "")
    local duration = math.floor(mp.get_property_number("duration", 0) or 0)
    if title == "" or artist == "" then
        return
    end

    local url = string.format(
        "https://lrclib.net/api/get?track_name=%s&artist_name=%s",
        url_encode(title),
        url_encode(artist)
    )
    if album ~= "" then
        url = url .. "&album_name=" .. url_encode(album)
    end
    if duration > 0 then
        url = url .. "&duration=" .. tostring(duration)
    end

    LRC_SOURCE = "MENCARI LRCLIB..."
    mp.command_native_async({
        name = "subprocess",
        playback_only = true,
        capture_stdout = true,
        capture_stderr = true,
        args = {
            "curl", "-sS", "--max-time", "8",
            "-A", "mpv-cava-osd/11.0",
            url,
        },
    }, function(success, result)
        if not running or track_token ~= CURRENT_TRACK_TOKEN then
            return
        end
        if not success or not result or result.status ~= 0 or not result.stdout or result.stdout == "" then
            LRC_SOURCE = ""
            return
        end
        local data = utils.parse_json(result.stdout)
        if not data or type(data) ~= "table" then
            LRC_SOURCE = ""
            return
        end
        local synced = data.syncedLyrics
        if type(synced) == "string" and synced ~= "" then
            local lines, has_ws = parse_lrc_content(synced)
            if #lines > 0 then
                LRC_LINES = lines
                local suffix = has_ws == "full" and " • WORD" or (has_ws == "partial" and " • PARTIAL" or "")
                LRC_SOURCE = "LRCLIB" .. suffix
                compute_lrc_warn()
                if SAVE_FETCHED_LRC and audio_path ~= "" then
                    local out_path = audio_path:gsub("%.[^./]+$", ".lrc")
                    local f = io.open(out_path, "w")
                    if f then
                        f:write(synced)
                        f:close()
                    end
                end
                return
            end
        end
        LRC_SOURCE = ""
    end)
end

local function refresh_metadata()
    local title = mp.get_property("metadata/by-key/title")
        or mp.get_property("metadata/by-key/TITLE")
        or mp.get_property("media-title", "")
    local artist = mp.get_property("metadata/by-key/artist")
        or mp.get_property("metadata/by-key/ARTIST")
        or mp.get_property("metadata/by-key/album_artist", "")
    local album = mp.get_property("metadata/by-key/album")
        or mp.get_property("metadata/by-key/ALBUM", "")
    local date = mp.get_property("metadata/by-key/date")
        or mp.get_property("metadata/by-key/DATE", "")
    local genre = mp.get_property("metadata/by-key/genre")
        or mp.get_property("metadata/by-key/GENRE", "")
    local track = mp.get_property("metadata/by-key/track")
        or mp.get_property("metadata/by-key/TRACK", "")

    local codec = (mp.get_property("audio-codec-name", "flac") or "flac"):upper()
    local rate = mp.get_property_number("audio-params/samplerate", 0) or 0
    local fmt = mp.get_property("audio-params/format", "") or ""
    local bitrate = mp.get_property_number("audio-bitrate", 0) or 0

    local bits = ""
    if fmt:find("16") then
        bits = "16-bit"
    elseif fmt:find("24") then
        bits = "24-bit"
    elseif fmt:find("32") then
        bits = "32-bit"
    end
    local rate_str = rate > 0 and string.format("%.1f kHz", rate / 1000) or ""
    local br_str = bitrate > 0 and string.format("%d kbps", math.floor(bitrate / 1000)) or ""

    local tech_parts = { codec }
    if bits ~= "" then tech_parts[#tech_parts + 1] = bits end
    if rate_str ~= "" then tech_parts[#tech_parts + 1] = rate_str end
    if br_str ~= "" then tech_parts[#tech_parts + 1] = br_str end

    META.title = esc_ass(title)
    META.artist = esc_ass(artist)
    META.album = esc_ass(album)
    META.date = esc_ass(date:sub(1, 4))
    META.genre = esc_ass(genre)
    META.track = esc_ass(track)
    META.tech = table.concat(tech_parts, "  •  ")

    detect_output_label(true)

    UP_NEXT = {}
    local pl = mp.get_property_native("playlist", {}) or {}
    local pos = mp.get_property_number("playlist-pos-1", 1) or 1
    for offset = 1, 8 do
        local item = pl[pos + offset]
        if item then
            local name = item.title
            if not name or name == "" then
                name = (item.filename or ""):match("([^/]+)$") or ""
                name = name:gsub("%.[^.]+$", "")
            end
            name = trim(name:gsub("^%d+%s*[-._]+%s*", ""))
            UP_NEXT[#UP_NEXT + 1] = esc_ass(truncate(name, 34))
        end
    end
end

local function find_active_lyric_index(now_t)
    local active = 0
    for i = 1, #LRC_LINES do
        if LRC_LINES[i].t <= now_t then
            active = i
        else
            break
        end
    end
    return active
end

local function compute_stage()
    local ww = mp.get_property_number("osd-width", 800) or 800
    local wh = mp.get_property_number("osd-height", 920) or 920
    if ww < 100 then ww = 800 end
    if wh < 100 then wh = 920 end
    local aspect = 800 / 920
    local sw, sh
    if (ww / wh) > aspect then
        sh = wh
        sw = wh * aspect
    else
        sw = ww
        sh = ww / aspect
    end
    local ox = (ww - sw) / 2
    local oy = (wh - sh) / 2
    local unit = sh / 920
    return ww, wh, ox, oy, sw, sh, unit
end

-- Render Panel "SIGNAL PATH"
local function render_signal_path_card(parts, x, y, w, h, sp)
    local r = 20
    -- Floating glass card tanpa border tebal
    parts[#parts + 1] = round_rect(x + 4, y + 6, w, h, r, "000000", 0xAA)
    parts[#parts + 1] = round_rect(x, y, w, h, r, THEME.card_tint, 0x26, 0.8, "FFFFFF", 0xDA)

    -- Header lebih besar & lega
    parts[#parts + 1] = text_ass(7, x + 26, y + 22, 18.0, 1, THEME.accent, 0x00, 0.4, "SIGNAL PATH", FONT_TITLE)
    parts[#parts + 1] = round_rect(x + w - 134, y + 17, 108, 32, 16, THEME.subcard_tint, 0x42, 0)
    parts[#parts + 1] = text_ass(5, x + w - 80, y + 33, 14.0, 1, "F8FAFC", 0x00, 0.2, "[Alt+i] Tutup", FONT_TITLE)
    parts[#parts + 1] = text_ass(7, x + 26, y + 54, 15.0, 0, "E2E8F0", 0x20, 0.2, "Alur sinyal langsung dari file ke DAC.", FONT_BODY)

    -- Banner status path selaras tema album (hijau hanya sebagai aksen tipis saat bit-perfect)
    local ban_x = x + 20
    local ban_y = y + 88
    local ban_w = w - 40
    local ban_h = 74
    if sp.is_bitperfect then
        parts[#parts + 1] = round_rect(ban_x, ban_y, ban_w, ban_h, 16, THEME.subcard_tint, 0x2A, 0.9, GREEN_BADGE_BORD, 0x62)
        parts[#parts + 1] = circle_fill(ban_x + 34, ban_y + 37, 19, GREEN_BADGE_FILL, 0x26)
        parts[#parts + 1] = text_ass(5, ban_x + 34, ban_y + 37, 17.0, 1, "FFFFFF", 0x00, 0.2, "✓", FONT_TITLE)
        parts[#parts + 1] = text_ass(7, ban_x + 64, ban_y + 13, 19.5, 1, "FFFFFF", 0x00, 0.2, "BIT-PERFECT PATH", FONT_TITLE)
        parts[#parts + 1] = round_rect(ban_x + ban_w - 94, ban_y + 13, 78, 22, 11, GREEN_BADGE_FILL, 0x36, 0)
        parts[#parts + 1] = text_ass(5, ban_x + ban_w - 55, ban_y + 24, 11.5, 1, "FFFFFF", 0x00, 0.1, "LOSSLESS", FONT_TITLE)
        parts[#parts + 1] = text_ass(7, ban_x + 64, ban_y + 42, 14.5, 0, "E2E8F0", 0x10, 0.2, "Volume 100%  •  Direct Hardware Rate", FONT_BODY)
    else
        parts[#parts + 1] = round_rect(ban_x, ban_y, ban_w, ban_h, 16, THEME.subcard_tint, 0x2C, 0.9, THEME.accent, 0x86)
        parts[#parts + 1] = circle_fill(ban_x + 34, ban_y + 37, 19, THEME.ring, 0x7A)
        parts[#parts + 1] = text_ass(5, ban_x + 34, ban_y + 37, 17.0, 1, "FFFFFF", 0x00, 0.2, "~", FONT_TITLE)
        parts[#parts + 1] = text_ass(7, ban_x + 64, ban_y + 13, 19.5, 1, "FFFFFF", 0x00, 0.2, "PROCESSED PATH", FONT_TITLE)
        parts[#parts + 1] = text_ass(7, ban_x + 64, ban_y + 42, 14.5, 0, "E2E8F0", 0x10, 0.2, truncate(sp.reason_str, 38), FONT_BODY)
    end

    -- Area Rantai Sinyal (flat glass tanpa border keras)
    local chain_x = x + 20
    local chain_y = ban_y + ban_h + 14
    local chain_w = w - 40
    local chain_h = h - (chain_y - y) - 118
    parts[#parts + 1] = round_rect(chain_x, chain_y, chain_w, chain_h, 16, THEME.subcard_tint, 0x52, 0)
    parts[#parts + 1] = text_ass(7, chain_x + 20, chain_y + 15, 15.5, 1, THEME.accent, 0x00, 0.2, "RANTAI SINYAL", FONT_TITLE)

    local nodes = {
        {
            col = THEME.ring,
            sym = "F",
            title = "File",
            badge = nil,
            ok = true,
            desc = string.format("%s  •  %s  •  %s", sp.codec, sp.bits, sp.in_khz),
        },
        {
            col = sp.is_bitperfect and GREEN_BADGE_FILL or THEME.ring,
            sym = "E",
            title = "Engine",
            badge = sp.is_bitperfect and "DIRECT" or "MIXER",
            ok = sp.is_bitperfect,
            desc = string.format("mpv (Vulkan)  •  %s", sp.ao),
        },
        {
            col = (sp.vol_ok and sp.af_ok) and GREEN_BADGE_FILL or THEME.secondary,
            sym = "P",
            title = "Processing",
            badge = (sp.vol_ok and sp.af_ok) and "UNTOUCHED" or "MODIFIED",
            ok = (sp.vol_ok and sp.af_ok),
            desc = (sp.vol_ok and sp.af_ok) and "Volume 100%  •  No DSP/EQ" or string.format("Volume %.0f%%  •  DSP/EQ", sp.vol),
        },
        {
            col = sp.rate_ok and GREEN_BADGE_FILL or THEME.secondary,
            sym = "R",
            title = "Rate",
            badge = sp.rate_ok and "NATIVE" or "RESAMPLED",
            ok = sp.rate_ok,
            desc = sp.rate_ok and string.format("%s == %s (Hardware)", sp.in_khz, sp.hw_khz)
                or string.format("%s → %s", sp.in_khz, sp.hw_khz),
        },
        {
            col = sp.is_dac and THEME.accent or THEME.secondary,
            sym = "O",
            title = "Output",
            badge = nil,
            ok = sp.is_dac,
            desc = sp.is_dac and string.format("%s (%s)", OUTPUT_LABEL, sp.hw_fmt ~= "" and sp.hw_fmt or "USB") or "Speaker Laptop",
        },
    }

    local line_x = chain_x + 32
    local start_ny = chain_y + 52
    local available_h = chain_h - 110
    local step_ny = math.min(62, math.max(48, available_h / #nodes))

    -- Garis penghubung tipis & halus
    parts[#parts + 1] = rect(line_x - 1, start_ny + 16, 2, step_ny * (#nodes - 1), THEME.accent, 0xB8)

    for idx, nd in ipairs(nodes) do
        local ny = start_ny + (idx - 1) * step_ny
        parts[#parts + 1] = circle_fill(line_x, ny + 16, 14.5, nd.ok and THEME.subcard_tint or THEME.card_tint, 0x16)
        parts[#parts + 1] = circle_fill(line_x, ny + 16, 12.0, nd.col, 0x42)
        parts[#parts + 1] = text_ass(5, line_x, ny + 16, 13.0, 1, "FFFFFF", 0x00, 0.2, nd.sym, FONT_TITLE)
        parts[#parts + 1] = text_ass(7, line_x + 26, ny - 1, 17.5, 1, "F8FAFC", 0x00, 0.2, nd.title, FONT_TITLE)

        -- Semua badge diratakan kanan agar membentuk 1 kolom rapi
        if nd.badge then
            local bw = math.max(76, utf8_len(nd.badge) * 8.4 + 20)
            local bx = chain_x + chain_w - 18 - bw
            local pill_col = nd.ok and GREEN_BADGE_FILL or THEME.ring
            parts[#parts + 1] = round_rect(bx, ny, bw, 23, 11.5, pill_col, 0x9C, 0)
            parts[#parts + 1] = text_ass(5, bx + bw / 2, ny + 11.5, 11.5, 1, "FFFFFF", 0x00, 0.1, nd.badge, FONT_TITLE)
        end

        parts[#parts + 1] = text_ass(7, line_x + 26, ny + 22, 14.8, 0, "E2E8F0", 0x1C, 0.2, truncate(nd.desc, 34), FONT_BODY)
    end

    -- Chip sample rate lebih bersih & lega
    local rates_y = chain_y + chain_h - 42
    local sample_chips = sp.is_dac and { "44.1 kHz", "48 kHz", "96 kHz", "192 kHz", "384 kHz" } or { "44.1 kHz", "48 kHz" }
    local chip_x = chain_x + 18
    for _, rc in ipairs(sample_chips) do
        local is_active_rate = (rc == sp.hw_khz)
        local active_col = sp.is_bitperfect and GREEN_BADGE_FILL or THEME.accent
        local cw = utf8_len(rc) * 8.2 + 22
        if chip_x + cw <= chain_x + chain_w - 14 then
            parts[#parts + 1] = round_rect(
                chip_x, rates_y, cw, 28, 14,
                is_active_rate and active_col or THEME.card_tint,
                is_active_rate and 0x62 or 0x52,
                0
            )
            parts[#parts + 1] = text_ass(5, chip_x + cw / 2, rates_y + 14, 13.0, is_active_rate and 1 or 0, is_active_rate and "FFFFFF" or "CBD5E1", is_active_rate and 0x00 or 0x24, 0.1, rc, is_active_rate and FONT_TITLE or FONT_BODY)
            chip_x = chip_x + cw + 7
        end
    end

    -- Kartu Bawah: Hardware DAC Info (flat glass, teks lebih besar)
    local dac_y = chain_y + chain_h + 12
    local dac_h = 92
    parts[#parts + 1] = round_rect(chain_x, dac_y, chain_w, dac_h, 16, THEME.subcard_tint, 0x52, 0)
    local dac_title = sp.is_dac and ("DAC USB  •  " .. OUTPUT_LABEL) or "DAC Internal Laptop"
    local dac_sub = sp.is_dac and "Dual CS43131 + CB5100 • 384kHz/DSD256" or "AMD / Realtek ALC257 • Built-in Audio"
    parts[#parts + 1] = text_ass(7, chain_x + 20, dac_y + 13, 17.5, 1, "F8FAFC", 0x00, 0.2, dac_title, FONT_TITLE)
    parts[#parts + 1] = text_ass(7, chain_x + 20, dac_y + 39, 14.2, 0, "E2E8F0", 0x1A, 0.2, truncate(dac_sub, 44), FONT_BODY)
    parts[#parts + 1] = text_ass(
        7, chain_x + 20, dac_y + 63, 14.2, 1,
        sp.is_bitperfect and GREEN_BADGE_BORD or THEME.accent, 0x00, 0.2,
        sp.is_dac and "3.5mm SE / 4.4mm BAL  •  MAX 32-bit" or "Speaker Stereo  •  MAX 32-bit", FONT_TITLE
    )
end

local function render_line(line)
    if not running then
        return
    end
    local raw_vals = {}
    for num in line:gmatch("(%d+)") do
        raw_vals[#raw_vals + 1] = tonumber(num) or 0
        if #raw_vals >= 128 then
            break
        end
    end
    if #raw_vals < 8 then
        return
    end
    local vals = {}
    if #raw_vals == BAR_COUNT then
        vals = raw_vals
    else
        -- Resample halus jika mpv-bars.conf masih memakai jumlah bar berbeda (mis. 36 -> 64)
        local n_raw = #raw_vals
        for i = 1, BAR_COUNT do
            local pos = 1 + (i - 1) * (n_raw - 1) / math.max(1, BAR_COUNT - 1)
            local lo = math.floor(pos)
            local hi = math.min(n_raw, lo + 1)
            local frac = pos - lo
            vals[i] = raw_vals[lo] * (1 - frac) + raw_vals[hi] * frac
        end
    end
    LAST_CAVA_LINE = line

    local ww, wh, ox, oy, sw, sh, u = compute_stage()
    overlay.res_x = ww
    overlay.res_y = wh

    local paused = mp.get_property_bool("pause", false)
    local time_pos = mp.get_property_number("time-pos", 0) or 0
    local sync_t = time_pos + VISUAL_LEAD + ACTIVE_DELAY
    local cur = find_active_lyric_index(sync_t)
    local sp = get_signal_path_info()

    local parts = {}

    -- Feathered side vignette
    if ox >= 10 then
        local fade_w = math.min(120 * u, ox + 120 * u)
        local steps = 14
        local step_w = fade_w / steps
        for s = 1, steps do
            local t = (s - 1) / math.max(1, steps - 1)
            local alpha = math.floor(0x0A + (t * t) * 0xEE)
            parts[#parts + 1] = rect(ox + (s - 1) * step_w - 1, oy, step_w + 2.5, sh, "07070F", alpha)
            parts[#parts + 1] = rect(ox + sw - s * step_w - 1, oy, step_w + 2.5, sh, "07070F", alpha)
        end
    end

    -- Ring tunggal konsentris presisi mengikuti lavfi-complex mpv.conf: overlay=(W-w)/2:105, scale=360:360, r=178
    local cx = ox + 400 * u
    local cy = oy + 285 * u
    parts[#parts + 1] = circle_ring_ass(cx, cy, 178 * u, math.max(2.4, 3.0 * u), THEME.accent, 0x30)

    -- Judul & artis di bawah cover (jarak lega dari ring, outline tipis + letter-spacing elegan)
    parts[#parts + 1] = text_ass(5, ox + 400 * u, oy + 494 * u, 28.0 * u, 1, "F8FAFC", 0x00, 0.7 * u, truncate(META.title, 36), FONT_TITLE, 0.45, 1.4 * u)
    if META.artist ~= "" then
        parts[#parts + 1] = text_ass(5, ox + 400 * u, oy + 526 * u, 20.5 * u, 0, THEME.accent, 0x00, 0.4 * u, truncate(META.artist, 44), FONT_BODY, 0.85, 1.0 * u)
    end

    -- Spektrum cermin 64 batang + refleksi + peak-hold (sweet spot 32-64 bar)
    local bar_w = 6.5 * u
    local gap = 3.5 * u
    local total_w = BAR_COUNT * bar_w + (BAR_COUNT - 1) * gap
    local start_x = ox + (sw - total_w) / 2
    local base_y = oy + 646 * u
    local max_h = 76 * u
    parts[#parts + 1] = round_rect(start_x - 12 * u, base_y - 1 * u, total_w + 24 * u, math.max(1.5, 2.2 * u), 1.2 * u, THEME.ring, 0x58)

    local bass_sum = 0
    local bass_n = math.max(1, math.floor(BAR_COUNT * 0.18))
    for i = 1, BAR_COUNT do
        local v = paused and 0 or math.min(100, math.max(0, vals[i]))
        if i <= bass_n then
            bass_sum = bass_sum + v
        end
        local shaped = (v / 100) ^ 1.22
        local h = shaped * max_h
        if h >= peaks[i] then
            peaks[i] = h
            peak_vel[i] = 0
        else
            peak_vel[i] = peak_vel[i] + 0.28 * u
            peaks[i] = math.max(0, peaks[i] - peak_vel[i])
        end
        local x = start_x + (i - 1) * (bar_w + gap)
        local c = COLORS[i]
        if h > 1.5 then
            local br = math.min(3.5 * u, bar_w * 0.35)
            parts[#parts + 1] = round_rect(x, base_y - h, bar_w, h, br, c, 0x06)
            local rh1 = h * 0.30
            local rh2 = h * 0.24
            parts[#parts + 1] = rect(x, base_y + 3 * u, bar_w, rh1, c, 0xA8)
            parts[#parts + 1] = rect(x, base_y + 3 * u + rh1, bar_w, rh2, c, 0xD2)
        end
        local py = peaks[i]
        if py > 3 * u then
            parts[#parts + 1] = round_rect(x, base_y - py - 6 * u, bar_w, math.max(2.2, 3.2 * u), 1.6 * u, "FFFFFF", 0x35)
        end
    end

    -- Panggung Tengah: Lirik utama rata tengah elegan + terjemahan lembut, atau jeda instrumen halus
    if cur >= 1 and LRC_LINES[cur] then
        local entry = LRC_LINES[cur]
        local stage_cx = ox + 400 * u
        if entry.is_break then
            parts[#parts + 1] = text_ass(5, stage_cx, oy + 762 * u, 26 * u, 0, THEME.accent, 0x4A, 1.2 * u, "♪  •  •  •", FONT_BODY)
        else
            local dur_total = mp.get_property_number("duration", 0) or 0
            local last_end = dur_total > entry.t and math.min(dur_total, entry.t + 8.0) or (entry.t + 4.5)
            local next_line_t = (LRC_LINES[cur + 1] and LRC_LINES[cur + 1].t) or last_end
            local kinetic_ass, main_line_cnt = build_apple_style_active_stanza(entry, next_line_t, sync_t, 38, 12)
            local tr_lines = (entry.trans and entry.trans ~= "") and wrap_lines(entry.trans, 48, 3) or {}
            local main_fs = (main_line_cnt >= 2) and (31.5 * u) or (36.0 * u)
            local main_lh = main_fs * 1.26
            local tr_fs = 23.0 * u
            local tr_lh = tr_fs * 1.30
            local total_block_h = main_line_cnt * main_lh + (#tr_lines > 0 and (10 * u + #tr_lines * tr_lh) or 0)
            local block_top = oy + 756 * u - (total_block_h / 2)
            block_top = math.max(oy + 692 * u, block_top)
            parts[#parts + 1] = text_ass(8, stage_cx, block_top, main_fs, 1, "FFFFFF", 0x00, 0.7 * u, kinetic_ass, FONT_LYRIC, 0.25, 1.6 * u)
            if #tr_lines > 0 then
                local tr_y = block_top + main_line_cnt * main_lh + 10 * u
                parts[#parts + 1] = text_ass(8, stage_cx, tr_y, tr_fs, 0, "E2E8F0", 0x12, 0.4 * u, table.concat(tr_lines, BS .. "N"), FONT_BODY, 0.2, 1.0 * u)
            end
        end
    end

    -- Progress bar pill + playhead beat-glow + countdown sisa waktu + hint saat PAUSED
    local pct = clamp(mp.get_property_number("percent-pos", 0) or 0, 0, 100)
    local total_dur = mp.get_property_number("duration", 0) or 0
    local rem_sec = math.max(0, total_dur - time_pos)
    local t_pos = fmt_sec(time_pos)
    local t_rem = total_dur > 0 and ("-" .. fmt_sec(rem_sec)) or fmt_sec(0)
    local pbar_w = 700 * u
    local pbar_x = ox + 50 * u
    local pbar_y = oy + 882 * u
    local pbar_h = math.max(4.5, 5.5 * u)
    local fill_w = pbar_w * (pct / 100)
    parts[#parts + 1] = round_rect(pbar_x, pbar_y, pbar_w, pbar_h, pbar_h / 2, "FFFFFF", 0xD2)
    if fill_w > 2 then
        parts[#parts + 1] = round_rect(pbar_x, pbar_y, fill_w, pbar_h, pbar_h / 2, THEME.accent, 0x0C)
    end
    local bass_lvl = paused and 0 or clamp((bass_sum / bass_n) / 100, 0, 1)
    local thumb_x = pbar_x + fill_w
    local thumb_y = pbar_y + pbar_h / 2
    parts[#parts + 1] = circle_fill(thumb_x, thumb_y, (8.0 + bass_lvl * 5.0) * u, THEME.accent, math.floor(0xBA - bass_lvl * 0x42))
    parts[#parts + 1] = circle_fill(thumb_x, thumb_y, 5.0 * u, "FFFFFF", 0x00)
    parts[#parts + 1] = text_ass(7, pbar_x, pbar_y - 26 * u, 21.0 * u, 0, "F8FAFC", 0x04, 0.7 * u, t_pos, FONT_BODY, 0.2, 1.0 * u)
    parts[#parts + 1] = text_ass(9, pbar_x + pbar_w, pbar_y - 26 * u, 21.0 * u, 0, "E2E8F0", 0x10, 0.7 * u, t_rem, FONT_BODY, 0.2, 1.0 * u)
    if paused then
        parts[#parts + 1] = text_ass(5, ox + 400 * u, pbar_y - 18 * u, 13.5 * u, 0, "CBD5E1", 0x26, 0.3 * u, "Space Play  •  ←/→ Seek  •  Alt+i Signal  •  Alt+,/. Sync  •  Alt+l Fokus", FONT_BODY, 0.2, 0.8 * u)
    end

    -- ==========    KARTU SAMPING (WIDESCREEN / FULLSCREEN)    ==========
    if SHOW_SIDE_PANELS and ox >= 220 then
        local panel_w = math.min(ox - 24, 540)
        local left_x = (ox - panel_w) / 2
        local right_x = ox + sw + (ox - panel_w) / 2
        local card_y = wh * 0.075
        local card_h = math.min(780, wh * 0.85)
        local r = 20

        -- KARTU KIRI: Toggle antara "SIGNAL PATH" (Alt+i) atau "NOW PLAYING + UP NEXT"
        if SHOW_SIGNAL_PATH then
            render_signal_path_card(parts, left_x, card_y, panel_w, card_h, sp)
        else
            -- Floating glass card tanpa border aksen tebal
            parts[#parts + 1] = round_rect(left_x + 4, card_y + 6, panel_w, card_h, r, "000000", 0xAA)
            parts[#parts + 1] = round_rect(left_x, card_y, panel_w, card_h, r, THEME.card_tint, 0x28, 0.8, "FFFFFF", 0xDA)

            local pl_pos = mp.get_property_number("playlist-pos-1", 1) or 1
            local pl_cnt = mp.get_property_number("playlist-count", 1) or 1
            parts[#parts + 1] = text_ass(7, left_x + 26, card_y + 22, 18.0, 1, THEME.accent, 0x00, 0.4, "NOW PLAYING", FONT_TITLE)
            parts[#parts + 1] = round_rect(left_x + panel_w - 122, card_y + 17, 96, 32, 16, THEME.subcard_tint, 0x42, 0)
            parts[#parts + 1] = text_ass(5, left_x + panel_w - 74, card_y + 33, 16.0, 1, "F8FAFC", 0x00, 0.2, string.format("%d / %d", pl_pos, pl_cnt), FONT_TITLE)
            local mode_badge = nil
            if paused then
                mode_badge = "PAUSED"
            elseif (mp.get_property("loop-file", "no") or "no") == "inf" then
                mode_badge = "REPEAT-1"
            elseif mp.get_property_bool("shuffle", false) then
                mode_badge = "SHUFFLE"
            end
            if mode_badge then
                local mb_w = utf8_len(mode_badge) * 8.2 + 20
                local mb_x = left_x + panel_w - 122 - mb_w - 8
                parts[#parts + 1] = round_rect(mb_x, card_y + 19, mb_w, 28, 14, THEME.ring, 0x6A, 0)
                parts[#parts + 1] = text_ass(5, mb_x + mb_w / 2, card_y + 33, 12.0, 1, "FFFFFF", 0x00, 0.1, mode_badge, FONT_TITLE)
            end

            local title_max_chars = math.max(22, math.floor((panel_w - 52) / 11.8))
            local title_lines = wrap_lines(META.title, title_max_chars, 2)
            local meta_y = card_y + 62
            if #title_lines > 0 then
                parts[#parts + 1] = text_ass(7, left_x + 26, meta_y, 24.5, 1, "F8FAFC", 0x00, 0.7, table.concat(title_lines, BS .. "N"), FONT_TITLE)
                meta_y = meta_y + (#title_lines * 30) + 12
            else
                meta_y = meta_y + 42
            end

            if META.album ~= "" then
                parts[#parts + 1] = text_ass(7, left_x + 26, meta_y, 19.5, 0, "F8FAFC", 0x06, 0.3, "Album: " .. truncate(META.album, 28))
                meta_y = meta_y + 30
            end
            local sub_meta = {}
            if META.track ~= "" then sub_meta[#sub_meta + 1] = "Track " .. META.track end
            if META.date ~= "" then sub_meta[#sub_meta + 1] = META.date end
            if #sub_meta > 0 then
                parts[#parts + 1] = text_ass(7, left_x + 26, meta_y, 19.0, 0, "F1F5F9", 0x0E, 0.3, table.concat(sub_meta, "  •  "))
                meta_y = meta_y + 30
            end
            if META.genre ~= "" then
                parts[#parts + 1] = text_ass(7, left_x + 26, meta_y, 19.0, 0, "F1F5F9", 0x0E, 0.3, "Genre: " .. truncate(META.genre, 28))
                meta_y = meta_y + 30
            end

            local div_y = math.max(card_y + 226, meta_y + 12)
            parts[#parts + 1] = rect(left_x + 26, div_y, panel_w - 52, 1, "FFFFFF", 0xDA)
            parts[#parts + 1] = text_ass(7, left_x + 26, div_y + 18, 18.0, 1, THEME.accent, 0x00, 0.4, "UP NEXT", FONT_TITLE)

            local next_y = div_y + 52
            local footer_top = card_y + card_h - 134
            if #UP_NEXT == 0 then
                parts[#parts + 1] = text_ass(7, left_x + 26, next_y, 18.5, 0, "E2E8F0", 0x1E, 0.3, "Putar lewat mpv-music untuk antrean")
            else
                for idx, name in ipairs(UP_NEXT) do
                    local iy = next_y + (idx - 1) * 48
                    if iy + 36 > footer_top - 10 then break end
                    parts[#parts + 1] = round_rect(left_x + 26, iy, 34, 34, 10, THEME.subcard_tint, 0x42, 0)
                    parts[#parts + 1] = text_ass(5, left_x + 43, iy + 17, 15.5, 1, THEME.accent, 0x00, 0.2, tostring(idx), FONT_TITLE)
                    parts[#parts + 1] = text_ass(4, left_x + 72, iy + 17, 18.5, 0, "F8FAFC", 0x06, 0.3, truncate(name, 30))
                end
            end

            parts[#parts + 1] = rect(left_x + 26, footer_top, panel_w - 52, 1, "FFFFFF", 0xDA)
            local out_pill_w = math.min(168, math.max(128, utf8_len(OUTPUT_LABEL) * 10.2 + 28))
            local out_pill_col = sp.is_bitperfect and GREEN_BADGE_FILL or THEME.ring
            parts[#parts + 1] = round_rect(left_x + 26, card_y + card_h - 114, out_pill_w, 34, 17, out_pill_col, 0x7A, 0)
            parts[#parts + 1] = text_ass(5, left_x + 26 + out_pill_w / 2, card_y + card_h - 97, 14.5, 1, "FFFFFF", 0x00, 0.2, OUTPUT_LABEL, FONT_TITLE)

            if sp.is_bitperfect then
                local bp_label = (panel_w >= 430) and "BIT-PERFECT [Alt+i]" or "LOSSLESS [Alt+i]"
                local bp_w = utf8_len(bp_label) * 8.4 + 24
                local bp_x = left_x + panel_w - 26 - bp_w
                parts[#parts + 1] = round_rect(bp_x, card_y + card_h - 114, bp_w, 34, 17, GREEN_BADGE_FILL, 0x42, 0)
                parts[#parts + 1] = text_ass(5, bp_x + bp_w / 2, card_y + card_h - 97, 14.0, 1, "FFFFFF", 0x00, 0.1, bp_label, FONT_TITLE)
            else
                parts[#parts + 1] = text_ass(6, left_x + panel_w - 26, card_y + card_h - 97, 14.8, 1, THEME.accent, 0x00, 0.2, "PROCESSED [Alt+i]", FONT_TITLE)
            end

            local sync_tag = HAS_SAVED_OFFSET and "SIMPAN" or "Alt+,/."
            local sync_txt = LRC_WARN ~= "" and (LRC_WARN .. " • " .. string.format("%+.2fs", ACTIVE_DELAY)) or string.format("Sync %+.2fs  •  %s", ACTIVE_DELAY, sync_tag)
            local tech_line = META.tech
            if not tech_line:find("kbps", 1, true) then
                local live_br = mp.get_property_number("audio-bitrate", 0) or 0
                if live_br <= 0 and total_dur > 1 then
                    local fsize = mp.get_property_number("file-size", 0) or 0
                    if fsize > 0 then
                        live_br = (fsize * 8) / total_dur
                    end
                end
                if live_br > 1000 then
                    tech_line = tech_line .. string.format("  •  ~%d kbps", math.floor(live_br / 1000))
                end
            end
            parts[#parts + 1] = text_ass(7, left_x + 26, card_y + card_h - 66, 16.0, 0, "F8FAFC", 0x04, 0.3, truncate(tech_line, 44))
            parts[#parts + 1] = text_ass(7, left_x + 26, card_y + card_h - 38, 14.5, 0, "CBD5E1", 0x22, 0.2, sync_txt)
            if sp.is_dac and not sp.vol_ok then
                parts[#parts + 1] = text_ass(9, left_x + panel_w - 26, card_y + card_h - 38, 13.5, 1, "5BC4F5", 0x08, 0.2, string.format("VOL %.0f%% ≠ 100%%", sp.vol), FONT_TITLE)
            end
        end

        -- KARTU KANAN: LIRIK GAYA APPLE MUSIC (floating glass, rata tengah, teks lebih besar)
        parts[#parts + 1] = round_rect(right_x + 4, card_y + 6, panel_w, card_h, r, "000000", 0xAA)
        parts[#parts + 1] = round_rect(right_x, card_y, panel_w, card_h, r, THEME.card_tint, 0x28, 0.8, "FFFFFF", 0xDA)
        parts[#parts + 1] = text_ass(7, right_x + 26, card_y + 22, 18.0, 1, THEME.accent, 0x00, 0.4, "LYRICS", FONT_TITLE)

        if LRC_SOURCE ~= "" then
            local bw = math.max(88, utf8_len(LRC_SOURCE) * 10.4 + 26)
            parts[#parts + 1] = round_rect(right_x + panel_w - 26 - bw, card_y + 17, bw, 32, 16, THEME.subcard_tint, 0x42, 0)
            parts[#parts + 1] = text_ass(5, right_x + panel_w - 26 - bw / 2, card_y + 33, 14.5, 1, "F8FAFC", 0x00, 0.2, LRC_SOURCE, FONT_TITLE)
        end

        if #LRC_LINES == 0 then
            local empty_msg = (LRC_SOURCE == "MENCARI LRCLIB...") and "Mencari lirik sinkron..." or "Lirik belum tersedia"
            parts[#parts + 1] = text_ass(5, right_x + panel_w / 2, card_y + card_h / 2, 18.5, 0, "F1F5F9", 0x14, 0.4, empty_msg)
        else
            local dur_total = mp.get_property_number("duration", 0) or 0
            local active_idx = math.max(1, cur)
            local top_limit = card_y + 66
            local bot_limit = card_y + card_h - 24
            local avail_h = bot_limit - top_limit
            local max_chars_main = math.max(24, math.floor((panel_w - 56) / 12.6))
            local max_chars_tr = math.max(34, math.floor((panel_w - 52) / 9.1))
            local stanza_gap = 22

            local function build_stanza(idx)
                local item = LRC_LINES[idx]
                local is_cur = (idx == cur)
                if item.is_break then
                    local next_ln = LRC_LINES[idx + 1]
                    local gap_dur = next_ln and (next_ln.t - item.t) or (dur_total > item.t and (dur_total - item.t) or 0)
                    if gap_dur < 4.0 and not is_cur then
                        return nil
                    end
                    return {
                        idx = idx,
                        is_cur = is_cur,
                        is_break = true,
                        is_past = (idx < cur),
                        main_fs = 18.0,
                        block_h = 26,
                        main_ass = "♪  •  •  •",
                        t_cnt = 0,
                        tr_ass = "",
                    }
                end

                local main_fs = is_cur and 26.0 or 22.0
                local tr_fs = is_cur and 18.5 or 16.5
                -- Beri ruang ekstra pada baris aktif agar efek zoom skala kata tidak bertumpuk
                local main_lh = main_fs * (is_cur and 1.28 or 1.22)
                local tr_lh = tr_fs * 1.28

                local main_ass, m_cnt
                if is_cur then
                    local last_end = dur_total > item.t and math.min(dur_total, item.t + 8.0) or (item.t + 4.5)
                    local next_t = (LRC_LINES[idx + 1] and LRC_LINES[idx + 1].t) or last_end
                    main_ass, m_cnt = build_apple_style_active_stanza(item, next_t, sync_t, max_chars_main, 18)
                else
                    local wlines = wrap_lines(item.text, max_chars_main, 3)
                    m_cnt = math.max(1, #wlines)
                    main_ass = table.concat(wlines, BS .. "N")
                end

                local tr_wlines = (item.trans and item.trans ~= "") and wrap_lines(item.trans, max_chars_tr, 3) or {}
                local t_cnt = #tr_wlines
                local tr_ass = t_cnt > 0 and table.concat(tr_wlines, BS .. "N") or ""
                local block_h = m_cnt * main_lh + (t_cnt > 0 and (6 + t_cnt * tr_lh) or 0)
                if is_cur then
                    block_h = block_h + 6
                end

                return {
                    idx = idx,
                    is_cur = is_cur,
                    is_break = false,
                    is_past = (idx < cur),
                    main_fs = main_fs,
                    tr_fs = tr_fs,
                    main_lh = main_lh,
                    m_cnt = m_cnt,
                    main_ass = main_ass,
                    t_cnt = t_cnt,
                    tr_ass = tr_ass,
                    block_h = block_h,
                }
            end

            -- Bangun jendela lirik yang selalu memastikan baris aktif tampil utuh (auto-scroll)
            local stanzas = {}
            local cur_st = build_stanza(active_idx)
            local total_h = cur_st and cur_st.block_h or 0

            -- Center-focus gaya Apple Music: masukkan hingga 2 baris sebelumnya agar baris aktif duduk di ~30-35% dari atas
            local prev_list = {}
            local prev_h_budget = avail_h * 0.34
            local prev_used = 0
            for back = 1, 2 do
                local pidx = active_idx - back
                if pidx < 1 then break end
                local pst = build_stanza(pidx)
                if pst then
                    if (prev_used + pst.block_h + stanza_gap) <= prev_h_budget then
                        table.insert(prev_list, 1, pst)
                        prev_used = prev_used + pst.block_h + stanza_gap
                    else
                        break
                    end
                end
            end
            for _, pst in ipairs(prev_list) do
                stanzas[#stanzas + 1] = pst
                total_h = total_h + pst.block_h + stanza_gap
            end

            if cur_st then
                stanzas[#stanzas + 1] = cur_st
            end

            for idx = active_idx + 1, math.min(#LRC_LINES, active_idx + 8) do
                local st = build_stanza(idx)
                if st then
                    if (total_h + stanza_gap + st.block_h + 10) > avail_h then
                        break
                    end
                    stanzas[#stanzas + 1] = st
                    total_h = total_h + stanza_gap + st.block_h
                end
            end

            local panel_cx = right_x + panel_w / 2
            local cursor_y = top_limit + 12
            for _, st in ipairs(stanzas) do
                if (cursor_y + st.block_h) > (bot_limit + 2) then
                    break
                end
                local dist = math.abs(st.idx - active_idx)
                if st.is_break then
                    local alp_b = st.is_cur and 0x24 or (st.is_past and 0xA8 or 0x8C)
                    local col_b = st.is_cur and THEME.accent or "94A3B8"
                    parts[#parts + 1] = text_ass(8, panel_cx, cursor_y + 2, st.main_fs, 0, col_b, alp_b, 0.2, st.main_ass, FONT_BODY)
                elseif st.is_cur then
                    -- Highlight super halus tanpa border kaku (gaya Apple Music / video ke-2)
                    parts[#parts + 1] = round_rect(right_x + 16, cursor_y - 8, panel_w - 32, st.block_h + 14, 14, THEME.subcard_tint, 0xAC, 0)
                    parts[#parts + 1] = text_ass(8, panel_cx, cursor_y, st.main_fs, 1, "FFFFFF", 0x00, 0.5, st.main_ass, FONT_LYRIC)
                    if st.t_cnt > 0 then
                        parts[#parts + 1] = text_ass(8, panel_cx, cursor_y + st.m_cnt * st.main_lh + 7, st.tr_fs, 0, "E2E8F0", 0x12, 0.2, st.tr_ass, FONT_BODY)
                    end
                else
                    -- Fade bertingkat makin jauh dari baris aktif makin redup
                    local alp_main = clamp(0x40 + dist * 0x1A, 0x40, 0xB8)
                    local alp_tr = clamp(0x5A + dist * 0x18, 0x5A, 0xC6)
                    if st.is_past then
                        alp_main = clamp(alp_main + 0x1A, 0x6C, 0xCA)
                        alp_tr = clamp(alp_tr + 0x16, 0x84, 0xD6)
                    end
                    parts[#parts + 1] = text_ass(8, panel_cx, cursor_y, st.main_fs, 1, "CBD5E1", alp_main, 0.2, st.main_ass, FONT_LYRIC)
                    if st.t_cnt > 0 then
                        parts[#parts + 1] = text_ass(8, panel_cx, cursor_y + st.m_cnt * st.main_lh + 7, st.tr_fs, 0, "94A3B8", alp_tr, 0.1, st.tr_ass, FONT_BODY)
                    end
                end
                cursor_y = cursor_y + st.block_h + stanza_gap
            end
        end
    else
        if SHOW_SIGNAL_PATH then
            render_signal_path_card(parts, ox + 150 * u, oy + 60 * u, 500 * u, 790 * u, sp)
        end
    end

    -- Toast OSD singkat untuk notifikasi Lyric Sync Offset real-time
    if OSD_TOAST_TEXT ~= "" and mp.get_time() < OSD_TOAST_UNTIL then
        local tw = math.max(260, utf8_len(OSD_TOAST_TEXT) * 9.2 + 44)
        local th = 38
        local tx = ox + (sw - tw) / 2
        local ty = oy + 24 * u
        parts[#parts + 1] = round_rect(tx + 2, ty + 4, tw, th, 19, "000000", 0x88)
        parts[#parts + 1] = round_rect(tx, ty, tw, th, 19, THEME.subcard_tint, 0x16, 1.2, THEME.accent, 0x40)
        parts[#parts + 1] = text_ass(5, tx + tw / 2, ty + th / 2, 15.5, 1, "F8FAFC", 0x00, 0.2, OSD_TOAST_TEXT, FONT_TITLE)
    end

    overlay.data = table.concat(parts)
    overlay:update()
end

-- ==========    KONTROL GESER TIMING LIRIK REAL-TIME    ==========

local function show_offset_osd(val)
    local ms = math.floor(val * 1000 + (val >= 0 and 0.5 or -0.5))
    local dir_label = "Normal"
    if ms > 0 then
        dir_label = "Lirik Maju"
    elseif ms < 0 then
        dir_label = "Lirik Mundur"
    end
    local msg = string.format("Lyric Offset: %+.2fs (%+d ms)  •  %s", val, ms, dir_label)
    OSD_TOAST_TEXT = msg
    OSD_TOAST_UNTIL = mp.get_time() + 1.8
    mp.osd_message(msg, 1.8)
    if running then
        render_line(LAST_CAVA_LINE)
    end
end

local function adjust_lyric_offset(delta)
    if not running then
        return
    end
    ACTIVE_DELAY = round_offset(ACTIVE_DELAY + delta)
    LOADING_OFFSET = true
    mp.set_property_number("sub-delay", -ACTIVE_DELAY)
    LOADING_OFFSET = false
    record_current_offset(ACTIVE_DELAY)
    show_offset_osd(ACTIVE_DELAY)
end

local function reset_lyric_offset()
    if not running then
        return
    end
    ACTIVE_DELAY = 0.0
    LOADING_OFFSET = true
    mp.set_property_number("sub-delay", 0.0)
    LOADING_OFFSET = false
    record_current_offset(0.0)
    show_offset_osd(0.0)
end

-- ==========    LIFECYCLE    ==========

local function stop_cava(is_shutdown)
    running = false
    CURRENT_TRACK_TOKEN = CURRENT_TRACK_TOKEN + 1
    if timer then
        timer:kill()
        timer = nil
    end
    os.execute("pkill -9 -f 'cava -p .*mpv-bars.conf' >/dev/null 2>&1 &")
    pipe = nil
    overlay:remove()
    if SAVE_TIMER then
        flush_offset_store()
    end
    CURRENT_AUDIO_PATH = ""
    HAS_SAVED_OFFSET = false
    LRC_WARN = ""
    OSD_TOAST_TEXT = ""
    if not is_shutdown then
        mp.set_property_bool("sub-visibility", true)
        if PREV_PLAYING_MSG ~= nil then
            mp.set_property("osd-playing-msg", PREV_PLAYING_MSG)
            PREV_PLAYING_MSG = nil
        end
    end
end

local function start_cava()
    stop_cava(false)
    if not is_audio_file() then
        return
    end
    running = true
    if PREV_PLAYING_MSG == nil then
        PREV_PLAYING_MSG = mp.get_property("osd-playing-msg", "")
    end
    mp.set_property("osd-playing-msg", "")

    local track_token = CURRENT_TRACK_TOKEN
    local audio_path = mp.get_property("path", "")

    THEME = extract_theme(audio_path)
    COLORS = make_gradient(THEME.stops, BAR_COUNT)

    LRC_LINES, LRC_SOURCE = load_local_lyrics(audio_path)
    if #LRC_LINES == 0 then
        fetch_lrclib_async(audio_path, track_token)
    end

    CURRENT_AUDIO_PATH = audio_path
    local saved = LYRIC_OFFSETS[audio_path]
    if type(saved) == "number" and math.abs(saved) >= 0.005 then
        ACTIVE_DELAY = round_offset(saved)
        HAS_SAVED_OFFSET = true
    else
        ACTIVE_DELAY = LYRIC_OFFSET
        HAS_SAVED_OFFSET = false
    end

    compute_lrc_warn()

    LOADING_OFFSET = true
    mp.set_property_number("sub-delay", -ACTIVE_DELAY)
    LOADING_OFFSET = false
    mp.set_property_bool("sub-visibility", false)

    refresh_metadata()

    local home = os.getenv("HOME") or ""
    local cfg = home .. "/.config/cava/mpv-bars.conf"
    pipe = io.popen(string.format("exec cava -p '%s' 2>/dev/null", cfg), "r")
    if not pipe then
        return
    end

    timer = mp.add_periodic_timer(0.016, function()
        if not running or not pipe then
            return
        end
        local line = pipe:read("*l")
        if line then
            render_line(line)
        end
    end)
end

-- ==========    EVENTS, OBSERVERS & KEYBINDINGS    ==========

mp.register_event("file-loaded", start_cava)
mp.register_event("end-file", function() stop_cava(false) end)
mp.register_event("shutdown", function() stop_cava(true) end)

mp.observe_property("metadata", "native", function()
    if running then
        refresh_metadata()
    end
end)

mp.observe_property("audio-device", "string", function()
    if running then
        detect_output_label(true)
        render_line(LAST_CAVA_LINE)
    end
end)

mp.observe_property("sub-delay", "number", function(_, val)
    if running and not LOADING_OFFSET and type(val) == "number" then
        local new_delay = round_offset(-val)
        if math.abs(new_delay - ACTIVE_DELAY) >= 0.005 then
            ACTIVE_DELAY = new_delay
            record_current_offset(ACTIVE_DELAY)
            show_offset_osd(ACTIVE_DELAY)
        end
    end
end)

mp.add_key_binding("Alt+i", "toggle-signal-path", function()
    SHOW_SIGNAL_PATH = not SHOW_SIGNAL_PATH
    if running then
        render_line(LAST_CAVA_LINE)
    end
end)

mp.add_key_binding("Alt+,", "lyric-offset-back", function()
    adjust_lyric_offset(-0.05)
end, { repeatable = true })

mp.add_key_binding("Alt+.", "lyric-offset-forward", function()
    adjust_lyric_offset(0.05)
end, { repeatable = true })

mp.add_key_binding("Alt+0", "lyric-offset-reset", function()
    reset_lyric_offset()
end)

mp.add_key_binding("Alt+l", "toggle-side-panels", function()
    SHOW_SIDE_PANELS = not SHOW_SIDE_PANELS
    if running then
        render_line(LAST_CAVA_LINE)
    end
end)
