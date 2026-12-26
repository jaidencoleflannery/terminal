local M = {}

local max_stored = 50
local max_pinned = 4
local state_path = vim.fs.joinpath(vim.fn.stdpath("state"), "projects.json")
local last_recorded = nil

local function normalize(dir)
	if type(dir) ~= "string" or dir == "" then
		return nil
	end
	local path = vim.fs.normalize(vim.fn.fnamemodify(dir, ":p"))
	local real = vim.uv.fs_realpath(path)
	if real then
		path = vim.fs.normalize(real)
	end
	if #path > 1 then
		path = path:gsub("/+$", "")
	end
	return path
end

local home_dir = normalize(vim.uv.os_homedir())

local function is_excluded(path)
	if path == "/" or path == home_dir or path == "/tmp" or path == "/private/tmp" then
		return true
	end
	return vim.fn.isdirectory(path) == 0
end

local function dedupe_paths(list, max_len)
	if type(list) ~= "table" then
		return {}
	end
	local seen = {}
	local out = {}
	for _, entry in ipairs(list) do
		local path = normalize(entry)
		if path and not seen[path] then
			seen[path] = true
			table.insert(out, path)
			if max_len and #out >= max_len then
				break
			end
		end
	end
	return out
end

local function prepend_unique(list, path, max_len)
	local out = { path }
	for _, existing in ipairs(list) do
		if existing ~= path and #out < max_len then
			table.insert(out, existing)
		end
	end
	return out
end

local function without_path(list, path)
	local out = {}
	for _, existing in ipairs(list) do
		if existing ~= path then
			table.insert(out, existing)
		end
	end
	return out
end

local function read_state()
	local ok_read, lines = pcall(vim.fn.readfile, state_path)
	if not ok_read or #lines == 0 then
		return { pinned = {}, recent = {} }
	end
	local ok_decode, data = pcall(vim.json.decode, table.concat(lines, "\n"))
	if not ok_decode or type(data) ~= "table" then
		return { pinned = {}, recent = {} }
	end
	if data.pinned == nil and data.recent == nil and vim.islist(data) then
		return { pinned = {}, recent = dedupe_paths(data, max_stored) }
	end
	return {
		pinned = dedupe_paths(data.pinned, max_pinned),
		recent = dedupe_paths(data.recent, max_stored),
	}
end

local function write_state(state)
	local dir = vim.fs.dirname(state_path)
	vim.fn.mkdir(dir, "p")
	local tmp = string.format("%s.%d.tmp", state_path, vim.fn.getpid())
	local encoded = vim.json.encode(state)
	local ok_write = pcall(vim.fn.writefile, { encoded }, tmp)
	if not ok_write then
		pcall(vim.uv.fs_unlink, tmp)
		return false
	end
	local ok_rename = vim.uv.fs_rename(tmp, state_path)
	if not ok_rename then
		pcall(vim.uv.fs_unlink, tmp)
		return false
	end
	return true
end

function M.list(limit)
	local state = read_state()
	local out = {}
	local pinned_set = {}
	for _, path in ipairs(state.pinned) do
		if not is_excluded(path) then
			pinned_set[path] = true
			table.insert(out, { path = path, pinned = true })
			if #out >= max_pinned then
				break
			end
		end
	end
	local recent_count = 0
	for _, path in ipairs(state.recent) do
		if not pinned_set[path] and not is_excluded(path) then
			table.insert(out, { path = path, pinned = false })
			recent_count = recent_count + 1
			if limit and recent_count >= limit then
				break
			end
		end
	end
	return out
end

function M.record(dir)
	local path = normalize(dir)
	if not path or is_excluded(path) then
		return false
	end
	local state = read_state()
	if state.recent[1] == path then
		last_recorded = path
		return true
	end
	state.recent = prepend_unique(state.recent, path, max_stored)
	if write_state(state) then
		last_recorded = path
		return true
	end
	return false
end

function M.toggle_pin(dir)
	local path = normalize(dir)
	if not path or is_excluded(path) then
		return false
	end
	local state = read_state()
	local alive_pinned = {}
	local was_pinned = false
	for _, existing in ipairs(state.pinned) do
		if existing == path then
			was_pinned = true
		elseif not is_excluded(existing) then
			table.insert(alive_pinned, existing)
		end
	end
	if was_pinned then
		state.pinned = alive_pinned
	else
		state.pinned = prepend_unique(alive_pinned, path, max_pinned)
	end
	return write_state(state)
end

function M.remove(dir)
	local path = normalize(dir)
	if not path then
		return false
	end
	local state = read_state()
	state.pinned = without_path(state.pinned, path)
	state.recent = without_path(state.recent, path)
	if last_recorded == path then
		last_recorded = nil
	end
	return write_state(state)
end

function M.open(dir)
	local path = normalize(dir)
	if not path or vim.fn.isdirectory(path) == 0 then
		return false
	end
	vim.fn.chdir(path)
	M.record(path)
	return true
end

function M.setup()
	local group = vim.api.nvim_create_augroup("UserProjects", { clear = true })

	vim.api.nvim_create_autocmd("VimEnter", {
		group = group,
		callback = function()
			if vim.fn.argc() == 0 then
				return
			end
			local first = vim.fn.argv(0)
			if vim.fn.argc() == 1 and vim.fn.isdirectory(first) == 1 then
				M.record(first)
			else
				M.record(vim.fn.getcwd())
			end
		end,
	})

	vim.api.nvim_create_autocmd("DirChanged", {
		group = group,
		pattern = "global",
		callback = function()
			M.record(vim.v.event.cwd or vim.fn.getcwd())
		end,
	})

	vim.api.nvim_create_autocmd("BufReadPost", {
		group = group,
		callback = function(ev)
			if vim.bo[ev.buf].buftype ~= "" then
				return
			end
			local cwd = normalize(vim.fn.getcwd())
			if not cwd or cwd == last_recorded then
				return
			end
			local buf_path = normalize(vim.api.nvim_buf_get_name(ev.buf))
			if buf_path and (buf_path == cwd or vim.startswith(buf_path, cwd .. "/")) then
				M.record(cwd)
			end
		end,
	})
end

return M
