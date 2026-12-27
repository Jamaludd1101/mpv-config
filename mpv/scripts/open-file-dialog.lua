local utils = require 'mp.utils'

function open_file_dialog()
local was_ontop = mp.get_property_native("ontop")
if was_ontop then mp.set_property_native("ontop", false) end

local start_dir = mp.get_property("working-directory") or os.getenv("HOME")
local res = utils.subprocess({
args = {'kdialog', '--getopenfilename', start_dir, 'Video & Audio (*.mkv *.mp4 *.webm *.avi *.flac *.mp3);;All Files (*)'},
cancellable = false,
})

if was_ontop then mp.set_property_native("ontop", true) end
if res.status == 0 and res.stdout ~= "" then
local first = true
for filename in string.gmatch(res.stdout, '[^\n]+') do
mp.commandv('loadfile', filename, first and 'replace' or 'append-play')
first = false
end
end
end

mp.add_key_binding('Ctrl+o', 'open-file-dialog', open_file_dialog)
