--!nonstrict
-- Launcher provider: every directory directly inside ~/git (or the `root`
-- setting), most recently modified first; activating one opens it in Zed.
-- The list is re-read whenever the query is empty (i.e. on every open), so
-- newly cloned repos show up without a restart.

local cached = nil

local function trim(s)
	return s:match("^%s*(.-)%s*$")
end

local function shellQuote(s)
	return "'" .. s:gsub("'", "'\"'\"'") .. "'"
end

local function rootDir()
	local configured = noctalia.getConfig("root")
	if type(configured) ~= "string" or configured == "" then
		configured = "~/git"
	end
	return noctalia.expandPath(configured)
end

local function load(onDone)
	-- "<mtime> <path>" per directory, newest first. -L so symlinked repos count.
	local cmd = string.format(
		"find -L %s -mindepth 1 -maxdepth 1 -type d ! -name '.*' -printf '%%T@ %%p\\n' 2>/dev/null | sort -rn",
		shellQuote(rootDir())
	)
	noctalia.runAsync(cmd, function(result)
		local dirs = {}
		if type(result.stdout) == "string" then
			for line in result.stdout:gmatch("[^\n]+") do
				local path = line:match("^%S+ (.+)$")
				if path then
					table.insert(dirs, { path = path, name = path:match("([^/]+)$") or path })
				end
			end
		end
		cached = dirs
		onDone(dirs)
	end)
end

local function show(query, dirs, filter)
	local home = noctalia.getenv("HOME") or ""
	local rows = {}
	for _, d in dirs do
		local score = nil
		if filter ~= "" then
			score = noctalia.fuzzyScore(filter, d.name)
		end
		if filter == "" or score ~= nil then
			local subtitle = d.path
			if home ~= "" and d.path:sub(1, #home + 1) == home .. "/" then
				subtitle = "~" .. d.path:sub(#home + 1)
			end
			table.insert(rows, {
				id = d.path,
				title = d.name,
				subtitle = subtitle,
				icon = "zed",
				score = score,
			})
		end
	end
	if #rows == 0 then
		rows = {
			{
				id = "",
				title = "No projects",
				subtitle = filter ~= "" and ("Nothing in " .. rootDir() .. " matches \"" .. filter .. "\"")
					or ("No directories in " .. rootDir()),
				glyph = "folder-x",
			},
		}
	end
	launcher.setResults(query, rows)
end

function onQuery(query)
	local filter = trim(query)
	if filter == "" then
		cached = nil
	end
	if cached then
		show(query, cached, filter)
		return
	end
	load(function(dirs)
		show(query, dirs, filter)
	end)
end

function onActivate(id)
	if id == "" then
		return
	end
	noctalia.runAsync(string.format("nohup zeditor %s >/dev/null 2>&1 &", shellQuote(id)))
end
