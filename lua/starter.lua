local projects = require("projects")

local M = {}

local project_limit = 4
local file_limit = 4
local mode = "projects"
local item_paths = {}
local prompt_ns = vim.api.nvim_create_namespace("UserStarterPrompt")

local quit_abbrevs = {
	q = "qa",
	quit = "qall",
	wq = "wqa",
	x = "xa",
	xit = "xall",
	exit = "xall",
}

local header = [[
                       .,,uod8B8bou,,.
              ..,uod8BBBBBBBBBBBBBBBBRPFT?l!i:.
         ,=m8BBBBBBBBBBBBBBBRPFT?!||||||||||||||
         !...:!TVBBBRPFT||||||||||!!^^""'   ||||
         !.......:!?|||||!!^^""'            ||||
         !.........||||                     ||||
         !.........||||  ##                 ||||
         !.........||||                     ||||
         !.........||||                     ||||
         !.........||||                     ||||
         !.........||||                     ||||
         `.........||||                    ,||||
          .;.......||||               _.-!!|||||
   .,uodWBBBBb.....||||       _.-!!|||||||||!:'
!YBBBBBBBBBBBBBBb..!|||:..-!!|||||||!iof68BBBBBb....
!..YBBBBBBBBBBBBBBb!!||||||||!iof68BBBBBBRPFT?!::   `.
!....YBBBBBBBBBBBBBBbaaitf68BBBBBBRPFT?!:::::::::     `.
!......YBBBBBBBBBBBBBBBBBBBRPFT?!::::::;:!^"`;:::       `.
!........YBBBBBBBBBBRPFT?!::::::::::^''...::::::;         iBBbo.
`..........YBRPFT?!::::::::::::::::::::::::;iof68bo.      WBBBBbo.
  `..........:::::::::::::::::::::::;iof688888888888b.     `YBBBP^'
    `........::::::::::::::::;iof688888888888888888888b.     `
      `......:::::::::;iof688888888888888888888888888888b.
        `....:::;iof688888888888888888888888888888888899fT!
          `..::!8888888888888888888888888888888899fT|!^"'
            `' !!988888888888888888888888899fT|!^"'
                `!!8888888888888888899fT|!^"'
                  `!9888888888899fT|!^"'
                    `!9899fT|!^"'
                      `!^"']]

function M.current_project(buf_id)
	local starter = require("mini.starter")
	local content = starter.get_content(buf_id)
	if not content then
		return nil
	end
	local row = vim.api.nvim_win_get_cursor(0)[1]
	local line = content[row]
	if not line then
		return nil
	end
	for _, unit in ipairs(line) do
		if unit.type == "item" and unit.item then
			return item_paths[unit.item.action]
		end
	end
	return nil
end

function M.in_project()
	return mode == "project"
end

local function is_tree_visible()
	local ok, api = pcall(require, "nvim-tree.api")
	return ok and api.tree.is_visible()
end

local function is_empty_unnamed(buf)
	if not vim.api.nvim_buf_is_valid(buf) then
		return false
	end
	if vim.api.nvim_buf_get_name(buf) ~= "" or vim.bo[buf].buftype ~= "" or vim.bo[buf].modified then
		return false
	end
	local lines = vim.api.nvim_buf_get_lines(buf, 0, 2, false)
	return #lines <= 1 and (lines[1] or "") == ""
end

local function has_starter_window()
	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
		local buf = vim.api.nvim_win_get_buf(win)
		if vim.bo[buf].filetype == "ministarter" then
			return true
		end
	end
	return false
end

local function reopen_starter_if_empty()
	if vim.v.dying > 0 or has_starter_window() then
		return
	end
	local listed = vim.fn.getbufinfo({ buflisted = 1 })
	if #listed > 1 then
		return
	end
	local starter = require("mini.starter")
	if #listed == 1 then
		local only = listed[1].bufnr
		if not is_empty_unnamed(only) then
			return
		end
		local win = vim.fn.bufwinid(only)
		if win == -1 then
			return
		end
		vim.api.nvim_set_current_win(win)
		if is_tree_visible() then
			mode = "project"
		end
		starter.open()
		if vim.api.nvim_buf_is_valid(only) and only ~= vim.api.nvim_get_current_buf() then
			pcall(vim.api.nvim_buf_delete, only, { force = true })
		end
		return
	end
	local wins = vim.api.nvim_tabpage_list_wins(0)
	if #wins == 1 and vim.bo[vim.api.nvim_win_get_buf(wins[1])].filetype == "NvimTree" then
		vim.cmd("botright vsplit")
		local right_win = vim.api.nvim_get_current_win()
		pcall(function()
			require("nvim-tree.api").tree.resize()
		end)
		if vim.api.nvim_win_is_valid(right_win) then
			vim.api.nvim_set_current_win(right_win)
		end
		mode = "project"
		starter.open()
	end
end

local function focus_tree()
	local ok, api = pcall(require, "nvim-tree.api")
	if ok then
		api.tree.open()
	end
end

local function reload_tree()
	local ok, api = pcall(require, "nvim-tree.api")
	if ok and api.tree.is_visible() then
		api.tree.reload()
	end
end

local function enter_project(dir)
	local starter = require("mini.starter")
	if not projects.open(dir) then
		vim.notify("Project directory not found: " .. dir, vim.log.levels.WARN)
		projects.remove(dir)
		starter.refresh()
		return
	end
	local starter_buf = vim.api.nvim_get_current_buf()
	mode = "project"
	focus_tree()
	starter.refresh(starter_buf)
end

local function item_byte_col(buf_id, row)
	local starter = require("mini.starter")
	local content = starter.get_content(buf_id)
	local line = content and content[row]
	if not line then
		return 0
	end
	local col = 0
	for _, unit in ipairs(line) do
		if unit.type == "item" then
			return col
		end
		col = col + #unit.string
	end
	return col
end

local function set_starter_segment(buf_id, row, byte_col, old_len, replacement)
	if not vim.api.nvim_buf_is_valid(buf_id) then
		return
	end
	local line = vim.api.nvim_buf_get_lines(buf_id, row - 1, row, false)[1]
	if not line or #line < byte_col + old_len then
		return
	end
	vim.bo[buf_id].modifiable = true
	vim.api.nvim_buf_set_text(buf_id, row - 1, byte_col, row - 1, byte_col + old_len, { replacement })
	vim.bo[buf_id].modifiable = false
	vim.bo[buf_id].modified = false
end

local function open_inline_prompt(placeholder, on_submit)
	local starter = require("mini.starter")
	local starter_win = vim.api.nvim_get_current_win()
	local starter_buf = vim.api.nvim_get_current_buf()
	local row = vim.api.nvim_win_get_cursor(starter_win)[1]
	local byte_col = item_byte_col(starter_buf, row)
	local blank = string.rep(" ", vim.fn.strdisplaywidth(placeholder))
	set_starter_segment(starter_buf, row, byte_col, #placeholder, blank)

	local prompt_buf = vim.api.nvim_create_buf(false, true)
	vim.bo[prompt_buf].bufhidden = "wipe"
	vim.bo[prompt_buf].buftype = "nofile"
	vim.bo[prompt_buf].swapfile = false

	local win_width = vim.api.nvim_win_get_width(starter_win)
	local starter_line = vim.api.nvim_buf_get_lines(starter_buf, row - 1, row, false)[1] or ""
	local display_col = vim.fn.strdisplaywidth(starter_line:sub(1, byte_col))
	local info = vim.fn.getwininfo(starter_win)[1]
	local textoff = info and info.textoff or 0
	local width = math.max(#placeholder, win_width - display_col - textoff)

	local prompt_win = vim.api.nvim_open_win(prompt_buf, true, {
		relative = "win",
		win = starter_win,
		bufpos = { row - 1, byte_col },
		row = 0,
		col = 0,
		width = width,
		height = 1,
		style = "minimal",
		border = "none",
		zindex = 50,
	})
	vim.wo[prompt_win].winhighlight = "Normal:MiniStarterItem,NormalFloat:MiniStarterItem"

	local function sync_placeholder()
		if not vim.api.nvim_buf_is_valid(prompt_buf) then
			return
		end
		vim.api.nvim_buf_clear_namespace(prompt_buf, prompt_ns, 0, -1)
		local text = vim.api.nvim_buf_get_lines(prompt_buf, 0, 1, false)[1] or ""
		if text == "" then
			vim.api.nvim_buf_set_extmark(prompt_buf, prompt_ns, 0, 0, {
				virt_text = { { placeholder, "MiniStarterItem" } },
				virt_text_pos = "overlay",
			})
		end
	end

	local closed = false
	local function close(restore)
		if closed then
			return
		end
		closed = true
		vim.cmd.stopinsert()
		if vim.api.nvim_win_is_valid(prompt_win) then
			vim.api.nvim_win_close(prompt_win, true)
		end
		if vim.api.nvim_win_is_valid(starter_win) then
			vim.api.nvim_set_current_win(starter_win)
		end
		if restore and vim.api.nvim_buf_is_valid(starter_buf) then
			set_starter_segment(starter_buf, row, byte_col, #blank, placeholder)
			starter.refresh(starter_buf)
		end
	end

	local function submit()
		local text = vim.api.nvim_buf_get_lines(prompt_buf, 0, 1, false)[1] or ""
		local name = vim.trim(text)
		if name == "" then
			return
		end
		close(false)
		if on_submit(name) == false and vim.api.nvim_buf_is_valid(starter_buf) then
			set_starter_segment(starter_buf, row, byte_col, #blank, placeholder)
			starter.refresh(starter_buf)
		end
	end

	vim.api.nvim_create_autocmd({ "TextChangedI", "TextChanged" }, {
		buffer = prompt_buf,
		callback = sync_placeholder,
	})
	vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, {
		buffer = prompt_buf,
		once = true,
		callback = function()
			close(true)
		end,
	})

	vim.keymap.set({ "i", "n" }, "<CR>", submit, { buffer = prompt_buf, silent = true })
	vim.keymap.set({ "i", "n" }, "<Esc>", function()
		close(true)
	end, { buffer = prompt_buf, silent = true })
	vim.keymap.set("i", "<C-c>", function()
		close(true)
	end, { buffer = prompt_buf, silent = true })

	sync_placeholder()
	vim.cmd.startinsert()
end

local function create_new_file(name)
	local path = vim.fs.joinpath(vim.fn.getcwd(), name)
	if vim.fn.isdirectory(path) == 1 then
		vim.notify("Path is a directory: " .. name, vim.log.levels.WARN)
		return false
	end
	if not vim.uv.fs_stat(path) then
		local ok_dir = pcall(vim.fn.mkdir, vim.fs.dirname(path), "p")
		if not ok_dir then
			vim.notify("Failed to create parent directory: " .. name, vim.log.levels.ERROR)
			return false
		end
		local fd, err = vim.uv.fs_open(path, "w", 420)
		if not fd then
			vim.notify("Failed to create file: " .. tostring(err), vim.log.levels.ERROR)
			return false
		end
		vim.uv.fs_close(fd)
	end
	vim.cmd.edit(vim.fn.fnameescape(path))
	reload_tree()
	return true
end

local function create_new_project(name)
	local dir = vim.fs.joinpath(vim.fn.getcwd(), name)
	local stat = vim.uv.fs_stat(dir)
	if stat and stat.type ~= "directory" then
		vim.notify("File already exists: " .. name, vim.log.levels.ERROR)
		return false
	end
	local ok_mk, err = pcall(vim.fn.mkdir, dir, "p")
	if not ok_mk or vim.fn.isdirectory(dir) == 0 then
		vim.notify("Failed to create directory: " .. tostring(err or dir), vim.log.levels.ERROR)
		return false
	end
	enter_project(dir)
	return true
end

local function project_items()
	item_paths = {}
	local items = {
		{
			name = "+ New project",
			action = function()
				open_inline_prompt("+ New project", create_new_project)
			end,
			section = "Projects",
		},
	}
	for _, entry in ipairs(projects.list(project_limit)) do
		local dir = entry.path
		local action = function()
			enter_project(dir)
		end
		item_paths[action] = dir
		local label = "> " .. vim.fs.basename(dir)
		if entry.pinned then
			label = label .. " *"
		end
		table.insert(items, {
			name = label,
			action = action,
			section = "Projects",
		})
	end
	return items
end

local function file_items()
	local starter = require("mini.starter")
	item_paths = {}
	local items = {
		{
			name = "+ New file",
			action = function()
				open_inline_prompt("+ New file", create_new_file)
			end,
			section = "Files",
		},
	}
	for _, item in ipairs(starter.sections.recent_files(file_limit, true)()) do
		if item.action ~= "" then
			item.name = "∗ " .. item.name
			item.section = "Files"
			table.insert(items, item)
		end
	end
	return items
end

local function primary_section()
	if mode == "project" then
		return file_items()
	end
	return project_items()
end

local function center_in_screen(content, buf_id)
	local starter = require("mini.starter")
	local win = buf_id and vim.fn.bufwinid(buf_id) or vim.api.nvim_get_current_win()
	if win == -1 or not vim.api.nvim_win_is_valid(win) then
		return content
	end
	local lines = starter.content_to_lines(content)
	local max_width = 0
	for _, line in ipairs(lines) do
		max_width = math.max(max_width, vim.fn.strdisplaywidth(line))
	end
	local win_width = vim.api.nvim_win_get_width(win)
	local win_height = vim.api.nvim_win_get_height(win)
	local win_col = vim.fn.win_screenpos(win)[2] - 1
	local info = vim.fn.getwininfo(win)[1]
	local textoff = info and info.textoff or 0
	local target_col = math.floor((vim.o.columns - max_width) / 2)
	local left = target_col - win_col - textoff
	local max_left = math.max(0, win_width - textoff - max_width)
	if left < 0 then
		left = math.floor(max_left / 2)
	elseif left > max_left then
		left = max_left
	end
	local top = math.max(0, math.floor((win_height - #lines) / 2))
	return starter.gen_hook.padding(left, top)(content)
end

function M.setup()
	local starter = require("mini.starter")

	starter.setup({
		header = header,
		footer = "",
		query_updaters = "",
		silent = true,
		items = {
			primary_section,
			{
				{ name = "Quit Neovim", action = "qall", section = "Actions" },
			},
		},
		content_hooks = {
			starter.gen_hook.adding_bullet(),
			center_in_screen,
		},
	})

	local group = vim.api.nvim_create_augroup("UserStarter", { clear = true })

	vim.api.nvim_create_autocmd("VimEnter", {
		group = group,
		callback = function()
			if vim.fn.argc() ~= 1 then
				return
			end
			local arg = vim.fn.argv(0)
			if vim.fn.isdirectory(arg) ~= 1 then
				return
			end
			local dir_buf = vim.api.nvim_get_current_buf()
			projects.open(arg)
			mode = "project"
			starter.open()
			if vim.api.nvim_buf_is_valid(dir_buf) and dir_buf ~= vim.api.nvim_get_current_buf() then
				pcall(vim.api.nvim_buf_delete, dir_buf, { force = true })
			end
		end,
	})

	local resizing = false
	vim.api.nvim_create_autocmd("WinResized", {
		group = group,
		callback = function()
			if resizing then
				return
			end
			local bufs = {}
			for _, win in ipairs(vim.v.event.windows or {}) do
				if vim.api.nvim_win_is_valid(win) then
					local buf = vim.api.nvim_win_get_buf(win)
					if vim.bo[buf].filetype == "ministarter" then
						bufs[buf] = true
					end
				end
			end
			if vim.tbl_isempty(bufs) then
				return
			end
			resizing = true
			vim.schedule(function()
				resizing = false
				for buf in pairs(bufs) do
					if vim.api.nvim_buf_is_valid(buf) then
						starter.refresh(buf)
					end
				end
			end)
		end,
	})

	local checking_empty = false
	vim.api.nvim_create_autocmd("BufDelete", {
		group = group,
		callback = function(ev)
			if checking_empty or vim.v.dying > 0 or not vim.bo[ev.buf].buflisted then
				return
			end
			checking_empty = true
			vim.schedule(function()
				checking_empty = false
				reopen_starter_if_empty()
			end)
		end,
	})

	local function bind_quit_abbrevs(buf, condition)
		for lhs, rhs in pairs(quit_abbrevs) do
			vim.keymap.set("ca", lhs, function()
				if (not condition or condition()) and vim.fn.getcmdtype() == ":" and vim.fn.getcmdline():match("^%s*" .. lhs .. "$") then
					return rhs
				end
				return lhs
			end, { buffer = buf, expr = true })
		end
	end

	vim.api.nvim_create_autocmd("FileType", {
		group = group,
		pattern = "NvimTree",
		callback = function(ev)
			bind_quit_abbrevs(ev.buf, has_starter_window)
		end,
	})

	vim.api.nvim_create_autocmd("User", {
		group = group,
		pattern = "MiniStarterOpened",
		callback = function(ev)
			vim.keymap.set("n", "j", function()
				starter.update_current_item("next")
			end, { buffer = ev.buf, desc = "Starter next item" })
			vim.keymap.set("n", "k", function()
				starter.update_current_item("prev")
			end, { buffer = ev.buf, desc = "Starter prev item" })
			vim.keymap.set("n", "m", function()
				if mode ~= "projects" then
					return
				end
				local dir = M.current_project(ev.buf)
				if not dir then
					return
				end
				if projects.toggle_pin(dir) then
					starter.refresh()
				end
			end, { buffer = ev.buf, desc = "Starter toggle pin project" })
			bind_quit_abbrevs(ev.buf)
		end,
	})
end

return M
