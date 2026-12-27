local mp = require 'mp'

local function copy_time()
local time_pos = mp.get_property_number("time-pos")
if not time_pos then return end
local minutes = math.floor(time_pos / 60)
local hours = math.floor(minutes / 60)
local seconds = time_pos % 60
local formatted = string.format("%02d:%02d:%06.3f", hours, minutes % 60, seconds)
os.execute(string.format("printf '%%s' '%s' | wl-copy", formatted))
mp.osd_message("Waktu disalin ke clipboard: " .. formatted)
end

mp.add_key_binding("Ctrl+c", "copy-time", copy_time)
