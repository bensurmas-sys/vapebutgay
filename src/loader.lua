local REPO_ROOT = 'https://raw.githubusercontent.com/bensurmas-sys/vapebutgay/main'
local BASE_URL = REPO_ROOT .. '/dist/newvape/'

local folders = {
	'newvape',
	'newvape/assets',
	'newvape/assets/new',
	'newvape/games',
	'newvape/guis',
	'newvape/libraries',
	'newvape/profiles'
}

for _, folder in ipairs(folders) do
	if not isfolder(folder) then
		makefolder(folder)
	end
end

local manifestUrl = BASE_URL .. 'manifest.txt?t=' .. tostring(math.floor(os.clock() * 1000))
local ok, manifest = pcall(game.HttpGet, game, manifestUrl, true)
if not ok or type(manifest) ~= 'string' or manifest:sub(1, 1) == '<' then
	error('Could not download the Vapebutgay manifest: ' .. tostring(manifest))
end

for relative in manifest:gmatch('[^\r\n]+') do
	local clean = relative:gsub('^%s+', ''):gsub('%s+$', '')
	if clean ~= '' and not clean:find('..', 1, true) and clean:sub(1, 1) ~= '/' then
		local path = 'newvape/' .. clean
		local isCode = clean:sub(-4) == '.lua' or clean == 'games.json'
		if isCode or not isfile(path) then
			local url = BASE_URL .. clean
			if isCode then
				url = url .. '?t=' .. tostring(math.floor(os.clock() * 1000))
			end
			local fetched, body = pcall(game.HttpGet, game, url, true)
			if fetched and type(body) == 'string' and body:sub(1, 1) ~= '<' then
				writefile(path, body)
			elseif isCode and not isfile(path) then
				error('Could not download ' .. url .. ': ' .. tostring(body))
			end
		end
	end
end

local localLoader = table.concat({
	"shared.VapeDeveloper = true",
	"local chunk, err = loadstring(readfile('newvape/main.lua'), 'main')",
	"if not chunk then error(err) end",
	"return chunk()"
}, '\n')
writefile('newvape/loader.lua', localLoader)

shared.VapeDeveloper = true
local chunk, err = loadstring(readfile('newvape/main.lua'), 'main')
if not chunk then
	error(err)
end
return chunk()
