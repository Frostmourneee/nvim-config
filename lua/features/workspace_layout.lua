local codex_status = require("features.codex_status")
local M = {}

local scrolloff = vim.api.nvim_get_option_value("scrolloff", {
	scope = "global",
})

M.defaults = {
	tree_width = 30,
	scrolloff = scrolloff,
	terminal_height = math.max(1, scrolloff - 1),
	codex_width = 75,
	dual_tree_width = 20,
	dual_left_width = 71,
	dual_right_width = 91,
}

local state_key = "__workspace_layout_state"
local state = rawget(vim, state_key)

if not state then
	state = {
		terminal_height = M.defaults.terminal_height,
		default_terminal_height = M.defaults.terminal_height,
		codex_width = M.defaults.codex_width,
		code_windows = {},
		code_panes = {},
		last_code_windows = {},
		layout_modes = {},
		layouts = {},
		front_panel = {},
		panel_buffers = {},
		navigable_buffer_order = {},
		terminal_expansion = nil,
		terminal_expansions = {},
	}
	rawset(vim, state_key, state)
else
	if state.default_terminal_height
		and state.terminal_height == state.default_terminal_height
	then
		state.terminal_height = M.defaults.terminal_height
	end
	state.terminal_height = state.terminal_height or M.defaults.terminal_height
	state.default_terminal_height = M.defaults.terminal_height
	state.codex_width = state.codex_width or M.defaults.codex_width
	state.code_windows = state.code_windows or {}
	state.code_panes = state.code_panes or {}
	state.last_code_windows = state.last_code_windows or {}
	state.layout_modes = state.layout_modes or {}
	state.layouts = state.layouts or {}
	state.front_panel = state.front_panel or {}
	state.panel_buffers = state.panel_buffers or {}
	state.navigable_buffer_order = state.navigable_buffer_order or {}
	state.terminal_expansions = state.terminal_expansions or {}
end

local reflow_scheduled = false
local reflowing = false
local route_repair_scheduled = false
local repairing_routes = false
local code_window_repair_scheduled = false
local code_bottom_padding_scheduled = {}
local panel_style_version = 5

local function current_tab(tab)
	if tab and tab ~= 0 then
		return tab
	end

	return vim.api.nvim_get_current_tabpage()
end

local function default_layout(mode)
	if mode == "dual" then
		return {
			tree_visible = false,
			tree_width = M.defaults.dual_tree_width,
			terminal_height = M.defaults.terminal_height,
			left_width = M.defaults.dual_left_width,
			right_width = M.defaults.dual_right_width,
		}
	end

	return {
		tree_visible = true,
		tree_width = M.defaults.tree_width,
		terminal_height = M.defaults.terminal_height,
		codex_width = M.defaults.codex_width,
	}
end

local function tab_layouts(tab)
	tab = current_tab(tab)
	state.layouts[tab] = state.layouts[tab] or {}
	for _, mode in ipairs({ "single", "dual" }) do
		state.layouts[tab][mode] = vim.tbl_deep_extend(
			"keep",
			state.layouts[tab][mode] or {},
			default_layout(mode)
		)
	end
	return state.layouts[tab]
end

function M.layout_mode(tab)
	tab = current_tab(tab)
	return state.layout_modes[tab] == "dual" and "dual" or "single"
end

function M.is_dual_mode(tab)
	return M.layout_mode(tab) == "dual"
end

local function active_layout(tab)
	tab = current_tab(tab)
	return tab_layouts(tab)[M.layout_mode(tab)]
end

local function terminal_expansion(tab)
	return state.terminal_expansions[current_tab(tab)]
end

local function set_terminal_expansion(value, tab)
	state.terminal_expansions[current_tab(tab)] = value
	state.terminal_expansion = value
end

local function remember_panel_buffer(kind, buf, tab)
	tab = current_tab(tab)
	state.panel_buffers[tab] = state.panel_buffers[tab] or {}
	state.panel_buffers[tab][kind] = buf
end

local function is_floating(win)
	if not vim.api.nvim_win_is_valid(win) then
		return false
	end

	return vim.api.nvim_win_get_config(win).relative ~= ""
end

local function panel_kind(buf)
	if not vim.api.nvim_buf_is_valid(buf) then
		return nil
	end

	return vim.b[buf].panel_kind
end

local function has_tree_buffer(win)
	if not vim.api.nvim_win_is_valid(win) then
		return false
	end

	local buf = vim.api.nvim_win_get_buf(win)
	return vim.bo[buf].filetype == "NvimTree"
end

local function stored_window_group(win)
	local ok, group = pcall(vim.api.nvim_win_get_var, win, "workspace_group")
	if ok and (
		group == "tree"
		or group == "code"
		or group == "terminal"
		or group == "codex"
	) then
		return group
	end
end

local function set_window_group(win, group)
	pcall(vim.api.nvim_win_set_var, win, "workspace_group", group)
end

local function stored_code_role(win)
	local ok, role = pcall(vim.api.nvim_win_get_var, win, "workspace_code_role")
	if ok and (role == "single" or role == "left" or role == "right") then
		return role
	end
end

local function set_code_role(win, role)
	set_window_group(win, "code")
	pcall(vim.api.nvim_win_set_var, win, "workspace_code_role", role)
end

function M.buffer_group(buf)
	if not vim.api.nvim_buf_is_valid(buf) then
		return nil
	end

	local kind = panel_kind(buf)
	if kind == "terminal" or kind == "codex" then
		return kind
	end

	if vim.bo[buf].filetype == "NvimTree" then
		return "tree"
	end

	if vim.bo[buf].buftype == "" then
		return "code"
	end
end

function M.is_empty_code_buffer(buf)
	if M.buffer_group(buf) ~= "code"
		or vim.api.nvim_buf_get_name(buf) ~= ""
		or vim.bo[buf].modified
	then
		return false
	end

	local ok, lines = pcall(vim.api.nvim_buf_get_lines, buf, 0, 2, false)
	return ok and #lines == 1 and lines[1] == ""
end

function M.window_group(win)
	if not vim.api.nvim_win_is_valid(win) then
		return nil
	end

	if not is_floating(win) and has_tree_buffer(win) then
		set_window_group(win, "tree")
		return "tree"
	end

	local group = stored_window_group(win)
	if group then
		return group
	end

	if is_floating(win) then
		group = panel_kind(vim.api.nvim_win_get_buf(win))
		if group ~= "terminal" and group ~= "codex" then
			return nil
		end
	elseif has_tree_buffer(win) then
		group = "tree"
	else
		group = "code"
	end

	set_window_group(win, group)
	return group
end

local function is_code_window(win, tab)
	if not vim.api.nvim_win_is_valid(win)
		or vim.api.nvim_win_get_tabpage(win) ~= tab
		or is_floating(win)
	then
		return false
	end

	return M.window_group(win) == "code"
end

local function clamp(value, minimum, maximum)
	minimum = math.min(minimum, maximum)
	return math.max(minimum, math.min(value, maximum))
end

function M.apply_code_bottom_padding(win)
	if not win or win == 0 then
		win = vim.api.nvim_get_current_win()
	end
	if not vim.api.nvim_win_is_valid(win)
		or not is_code_window(win, vim.api.nvim_win_get_tabpage(win))
	then
		return false
	end

	vim.api.nvim_set_option_value(
		"scrolloff",
		-1,
		{ scope = "local", win = win }
	)

	local height = vim.api.nvim_win_get_height(win)
	local padding = math.min(
		M.defaults.scrolloff,
		math.floor(height / 2)
	)
	if padding <= 0 then
		return false
	end

	local ok, adjusted = pcall(vim.api.nvim_win_call, win, function()
		local cursor_row = vim.fn.winline()
		local lowest_cursor_row = height - padding
		local rows = cursor_row - lowest_cursor_row

		if rows <= 0 then
			return false
		end

		vim.cmd.normal({
			args = { tostring(rows) .. vim.keycode("<C-e>") },
			bang = true,
		})
		return true
	end)

	return ok and adjusted == true
end

function M.schedule_code_bottom_padding(win)
	local wins = {}
	if win then
		if vim.api.nvim_win_is_valid(win)
			and is_code_window(win, vim.api.nvim_win_get_tabpage(win))
		then
			table.insert(wins, win)
		end
	else
		for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
			for _, code_win in ipairs(M.list_code_windows(tab)) do
				if code_win then
					table.insert(wins, code_win)
				end
			end
		end
	end

	for _, candidate in ipairs(wins) do
		if vim.api.nvim_win_is_valid(candidate)
			and not code_bottom_padding_scheduled[candidate]
		then
			local scheduled_win = candidate
			code_bottom_padding_scheduled[scheduled_win] = true
			vim.schedule(function()
				code_bottom_padding_scheduled[scheduled_win] = nil
				if vim.api.nvim_win_is_valid(scheduled_win) then
					M.apply_code_bottom_padding(scheduled_win)
				end
			end)
		end
	end
end

function M.find_tree_window(tab)
	tab = current_tab(tab)

	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
		if not is_floating(win)
			and stored_window_group(win) == "tree"
		then
			return win
		end
	end

	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
		if not is_floating(win)
			and has_tree_buffer(win)
		then
			set_window_group(win, "tree")
			return win
		end
	end
end

function M.list_group_buffers(group, listed_only, excluded_buf)
	local result = {}

	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if buf ~= excluded_buf
			and vim.api.nvim_buf_is_valid(buf)
			and M.buffer_group(buf) == group
			and (not listed_only or vim.bo[buf].buflisted)
		then
			table.insert(result, buf)
		end
	end

	table.sort(result)
	return result
end

function M.list_navigable_group_buffers(group)
	local candidates = M.list_group_buffers(group, true)
	local available = {}

	for _, buf in ipairs(candidates) do
		if not M.is_empty_code_buffer(buf) then
			available[buf] = true
		end
	end

	local result = {}
	for _, buf in ipairs(state.navigable_buffer_order[group] or {}) do
		if available[buf] then
			table.insert(result, buf)
			available[buf] = nil
		end
	end

	-- New or newly listed buffers are still supplied by list_group_buffers()
	-- in buffer-id order, which gives deterministic initial ordering while the
	-- explicit list above preserves the visible opening order afterward.
	for _, buf in ipairs(candidates) do
		if available[buf] then
			table.insert(result, buf)
			available[buf] = nil
		end
	end

	state.navigable_buffer_order[group] = result
	return result
end

local function forget_navigable_buffer(buf)
	for group, order in pairs(state.navigable_buffer_order) do
		local kept = {}
		for _, candidate in ipairs(order) do
			if candidate ~= buf then
				table.insert(kept, candidate)
			end
		end
		state.navigable_buffer_order[group] = kept
	end
end

local function remember_navigable_buffer(buf)
	if not vim.api.nvim_buf_is_valid(buf)
		or not vim.bo[buf].buflisted
		or M.is_empty_code_buffer(buf)
	then
		return
	end

	local group = M.buffer_group(buf)
	if group ~= "code" and group ~= "terminal" and group ~= "codex" then
		return
	end

	local order = state.navigable_buffer_order[group] or {}
	for _, candidate in ipairs(order) do
		if candidate == buf then
			return
		end
	end

	table.insert(order, buf)
	state.navigable_buffer_order[group] = order
end

function M.group_buffer_position(buf)
	local group = M.buffer_group(buf)
	if not group then
		return nil, 0
	end

	local buffers = M.list_navigable_group_buffers(group)
	for index, candidate in ipairs(buffers) do
		if candidate == buf then
			return index, #buffers
		end
	end

	return nil, #buffers
end

function M.find_group_buffer(group, excluded_buf, listed_only)
	local best
	local best_lastused = -1

	for _, buf in ipairs(M.list_group_buffers(group, listed_only, excluded_buf)) do
		local info = vim.fn.getbufinfo(buf)[1]
		local lastused = info and info.lastused or 0

		if lastused > best_lastused
			or (lastused == best_lastused and (not best or buf > best))
		then
			best = buf
			best_lastused = lastused
		end
	end

	return best
end

local function ensure_code_buffer(excluded_buf)
	return M.find_group_buffer("code", excluded_buf, true)
		or vim.api.nvim_create_buf(true, false)
end

function M.claim_code_window(win)
	win = win or vim.api.nvim_get_current_win()
	if not vim.api.nvim_win_is_valid(win)
		or is_floating(win)
		or M.buffer_group(vim.api.nvim_win_get_buf(win)) ~= "code"
	then
		return false
	end

	local tab = vim.api.nvim_win_get_tabpage(win)
	local role = M.is_dual_mode(tab) and "right" or "single"
	set_code_role(win, role)
	state.code_panes[tab] = state.code_panes[tab] or {}
	state.code_panes[tab][role] = win
	state.code_windows[tab] = win
	return true
end

local function set_window_buffer(win, buf)
	vim.api.nvim_win_set_buf(win, buf)

	local cwd = vim.b[buf].panel_cwd
	if cwd and vim.fn.isdirectory(cwd) == 1 then
		vim.api.nvim_win_call(win, function()
			vim.cmd("lcd " .. vim.fn.fnameescape(cwd))
		end)
	end
end

local function replacement_for_window(win, excluded_buf)
	local group = M.window_group(win)
	if group == "code" then
		local visible_elsewhere = {}
		local tab = vim.api.nvim_win_get_tabpage(win)
		for _, other in ipairs(M.list_code_windows(tab)) do
			if other ~= win then
				visible_elsewhere[vim.api.nvim_win_get_buf(other)] = true
			end
		end
		local best
		local best_lastused = -1
		for _, candidate in ipairs(M.list_navigable_group_buffers("code")) do
			if candidate ~= excluded_buf and not visible_elsewhere[candidate] then
				local info = vim.fn.getbufinfo(candidate)[1]
				local lastused = info and info.lastused or 0
				if lastused > best_lastused then
					best = candidate
					best_lastused = lastused
				end
			end
		end
		return best or vim.api.nvim_create_buf(true, false)
	end

	if group then
		return M.find_group_buffer(group, excluded_buf, false)
	end
end

function M.detach_buffer(buf)
	if not vim.api.nvim_buf_is_valid(buf) then
		return false
	end

	local changed = false
	for _, win in ipairs(vim.fn.win_findbuf(buf)) do
		if vim.api.nvim_win_is_valid(win) then
			local replacement = replacement_for_window(win, buf)
			if replacement then
				set_window_buffer(win, replacement)
				changed = true
			else
				local group = M.window_group(win)
				if group == "tree" or group == "terminal" or group == "codex" then
				vim.api.nvim_win_hide(win)
				changed = true
				end
			end
		end
	end

	return changed
end

local function best_code_window(tab, excluded)
	local best
	local best_score = -1

	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
		if win ~= excluded and is_code_window(win, tab) then
			local buf = vim.api.nvim_win_get_buf(win)
			local normal_buffer = M.buffer_group(buf) == "code" and 1000000 or 0
			local area = vim.api.nvim_win_get_width(win) * vim.api.nvim_win_get_height(win)
			local score = normal_buffer + area
			if score > best_score then
				best = win
				best_score = score
			end
		end
	end

	return best
end

local function remember_code_pane(tab, role, win)
	state.code_panes[tab] = state.code_panes[tab] or {}
	state.code_panes[tab][role] = win
	set_code_role(win, role)
	if role == "single" or role == "right" then
		state.code_windows[tab] = win
	end
end

function M.find_code_window(tab, role)
	tab = current_tab(tab)
	local mode = M.layout_mode(tab)
	if role == "last" then
		local last = state.last_code_windows[tab]
		local last_role = last and stored_code_role(last)
		local managed = mode == "dual"
			and (last_role == "left" or last_role == "right")
			or mode == "single" and last_role == "single"
		if managed and is_code_window(last, tab) then
			return last
		end
		role = nil
	end
	role = role or (mode == "dual" and "right" or "single")

	local panes = state.code_panes[tab] or {}
	local remembered = panes[role]
	if remembered and is_code_window(remembered, tab) then
		return remembered
	end

	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
		if is_code_window(win, tab) and stored_code_role(win) == role then
			remember_code_pane(tab, role, win)
			return win
		end
	end

	local excluded
	if mode == "dual" then
		local other_role = role == "left" and "right" or "left"
		local other = panes[other_role]
		if other and is_code_window(other, tab) then
			excluded = other
		end
	end

	local candidate = role ~= "left" and state.code_windows[tab] or nil
	if not candidate or candidate == excluded or not is_code_window(candidate, tab) then
		candidate = best_code_window(tab, excluded)
	end
	if candidate then
		remember_code_pane(tab, role, candidate)
	end
	return candidate
end

function M.list_code_windows(tab)
	tab = current_tab(tab)
	if M.is_dual_mode(tab) then
		local result = {}
		local right = M.find_code_window(tab, "right")
		local left = M.find_code_window(tab, "left")
		if left then
			table.insert(result, left)
		end
		if right then
			table.insert(result, right)
		end
		return result
	end

	local win = M.find_code_window(tab, "single")
	return win and { win } or {}
end

local function alternate_code_buffer(excluded_buf)
	local best
	local best_lastused = -1
	for _, buf in ipairs(M.list_navigable_group_buffers("code")) do
		if buf ~= excluded_buf then
			local info = vim.fn.getbufinfo(buf)[1]
			local lastused = info and info.lastused or 0
			if lastused > best_lastused then
				best = buf
				best_lastused = lastused
			end
		end
	end
	return best
end

function M.ensure_code_window(tab, role)
	tab = current_tab(tab)
	local mode = M.layout_mode(tab)
	local primary_role = mode == "dual" and "right" or "single"
	local primary = M.find_code_window(tab, primary_role)

	if not primary then
		if tab ~= vim.api.nvim_get_current_tabpage() then
			return nil
		end
		local anchor = mode == "dual" and M.find_code_window(tab, "left")
			or M.find_tree_window(tab)
		if anchor then
			vim.api.nvim_set_current_win(anchor)
		end
		vim.cmd("rightbelow vnew")
		primary = vim.api.nvim_get_current_win()
		remember_code_pane(tab, primary_role, primary)
	end

	local primary_buf = vim.api.nvim_win_get_buf(primary)
	if M.buffer_group(primary_buf) ~= "code" then
		set_window_buffer(primary, ensure_code_buffer(primary_buf))
	end

	if mode == "dual" then
		local left = M.find_code_window(tab, "left")
		if not left and tab == vim.api.nvim_get_current_tabpage() then
			local alternative = alternate_code_buffer(vim.api.nvim_win_get_buf(primary))
			vim.api.nvim_set_current_win(primary)
			vim.cmd("leftabove vnew")
			left = vim.api.nvim_get_current_win()
			remember_code_pane(tab, "left", left)
			if alternative then
				set_window_buffer(left, alternative)
			end
		end
		if left then
			local left_buf = vim.api.nvim_win_get_buf(left)
			if M.buffer_group(left_buf) ~= "code" then
				set_window_buffer(left, ensure_code_buffer(left_buf))
			end
		end
	end

	if role == "left" and mode == "dual" then
		return M.find_code_window(tab, "left")
	end
	if role == "last" then
		return M.find_code_window(tab, "last") or primary
	end
	return primary
end

function M.schedule_code_window_repair()
	if code_window_repair_scheduled then
		return
	end

	code_window_repair_scheduled = true
	vim.schedule(function()
		code_window_repair_scheduled = false
		if vim.v.exiting ~= vim.NIL then
			return
		end

		local tab = vim.api.nvim_get_current_tabpage()
		if vim.api.nvim_tabpage_is_valid(tab) then
			M.ensure_code_window(tab)
			M.repair_buffer_routes()
			M.reflow()
		end
	end)
end

local function managed_code_window_for_buffer(buf, tab)
	for _, win in ipairs(M.list_code_windows(tab)) do
		if vim.api.nvim_win_get_buf(win) == buf then
			return win
		end
	end
end

function M.target_code_window(options)
	options = options or {}
	local tab = current_tab(options.tab)
	if type(options.target) == "number"
		and is_code_window(options.target, tab)
	then
		return options.target
	end

	if options.target == "left" and M.is_dual_mode(tab) then
		return M.ensure_code_window(tab, "left")
	end
	if options.target == "right" then
		return M.ensure_code_window(tab, "right")
	end

	local current = vim.api.nvim_get_current_win()
	if options.target ~= "last"
		and vim.api.nvim_win_is_valid(current)
		and vim.api.nvim_win_get_tabpage(current) == tab
		and is_code_window(current, tab)
	then
		return current
	end

	return M.ensure_code_window(tab, "last") or M.ensure_code_window(tab)
end

function M.show_code_buffer(buf, options)
	if not vim.api.nvim_buf_is_valid(buf) or M.buffer_group(buf) ~= "code" then
		return false
	end

	options = options or {}
	local tab = current_tab(options.tab)
	if options.focus_existing ~= false then
		local visible = managed_code_window_for_buffer(buf, tab)
		if visible then
			vim.api.nvim_set_current_win(visible)
			state.last_code_windows[tab] = visible
			return true
		end
	end

	local code_win = M.target_code_window(options)
	if not code_win then
		return false
	end

	local ok, err = pcall(function()
		vim.api.nvim_set_current_win(code_win)
		set_window_buffer(code_win, buf)
	end)

	if not ok then
		vim.notify(tostring(err), vim.log.levels.ERROR)
		return false
	end

	state.last_code_windows[tab] = code_win
	return true
end

function M.edit_file(path, keep_tree_focus, options)
	local origin = vim.api.nvim_get_current_win()
	local code_win = M.target_code_window(options)
	if not code_win then
		return false
	end

	local ok, err = pcall(function()
		vim.api.nvim_set_current_win(code_win)
		vim.cmd("edit " .. vim.fn.fnameescape(path))
	end)

	if keep_tree_focus and vim.api.nvim_win_is_valid(origin) then
		vim.api.nvim_set_current_win(origin)
	elseif not ok and vim.api.nvim_win_is_valid(origin) then
		vim.api.nvim_set_current_win(origin)
	end

	if not ok then
		vim.notify(tostring(err), vim.log.levels.ERROR)
		return false
	end

	state.last_code_windows[current_tab()] = code_win
	return true
end

local function panel_title(kind, buf)
	if kind == "codex" then
		return codex_status.title(
			M.list_navigable_group_buffers("codex"),
			buf
		)
	end

	local labels = {
		terminal = "TERMINAL",
	}
	local index, total = M.group_buffer_position(buf)

	return (" %s %d / %d "):format(labels[kind], index or 0, total)
end

local function dual_visible_widths(tab, apply)
	local left = M.find_code_window(tab, "left")
	local right = M.find_code_window(tab, "right")
	if not left or not right then
		return nil
	end

	local layout = tab_layouts(tab).dual
	local total_width = vim.api.nvim_win_get_width(left)
		+ vim.api.nvim_win_get_width(right)
	local available = math.max(2, total_width - 3)
	local wanted_total = layout.left_width + layout.right_width
	local left_width = layout.left_width
	local right_width = layout.right_width
	if wanted_total > available then
		left_width = math.max(
			1,
			math.floor(available * layout.left_width / wanted_total)
		)
		right_width = math.max(1, available - left_width)
	end

	if apply then
		pcall(vim.api.nvim_win_set_width, left, left_width)
		left_width = vim.api.nvim_win_get_width(left)
		local right_physical = vim.api.nvim_win_get_width(right)
		right_width = math.min(right_width, math.max(1, right_physical - 3))
	end

	return left_width, right_width
end

local function code_rectangle(tab)
	local wins = M.list_code_windows(tab)
	if #wins == 0 then
		return nil
	end

	local top = math.huge
	local left = math.huge
	local right = 0
	local height = math.huge
	for _, win in ipairs(wins) do
		local position = vim.api.nvim_win_get_position(win)
		top = math.min(top, position[1])
		left = math.min(left, position[2])
		right = math.max(right, position[2] + vim.api.nvim_win_get_width(win))
		height = math.min(height, vim.api.nvim_win_get_height(win))
	end

	return {
		row = top,
		col = left,
		width = right - left,
		height = height,
	}
end

local function panel_config(kind, code_win, opening, buf)
	local tab = vim.api.nvim_win_get_tabpage(code_win)
	local rectangle = code_rectangle(tab)
	if not rectangle then
		return nil
	end
	local is_front = state.front_panel[tab] == kind
	local outer_width = rectangle.width
	local outer_height = rectangle.height
	local row = rectangle.row
	local col = rectangle.col

	if kind == "terminal" then
		local wanted_height = active_layout(tab).terminal_height
		local expansion = terminal_expansion(tab)
		if expansion then
			if expansion.mode == "full" then
				wanted_height = rectangle.height
			elseif expansion.mode == "smart" then
				wanted_height = expansion.height
			end
		end
		outer_height = clamp(wanted_height, 3, rectangle.height)
		row = rectangle.row + rectangle.height - outer_height
	elseif kind == "codex" and M.is_dual_mode(tab) then
		local right = M.find_code_window(tab, "right")
		local _, visible_right = dual_visible_widths(tab, false)
		local position = right and vim.api.nvim_win_get_position(right)
		if not right or not visible_right or not position then
			return nil
		end
		local right_width = vim.api.nvim_win_get_width(right)
		outer_width = clamp(right_width - visible_right, 3, right_width)
		col = position[2] + right_width - outer_width
		row = position[1]
		outer_height = vim.api.nvim_win_get_height(right)
	elseif kind == "codex" then
		outer_width = clamp(active_layout(tab).codex_width, 3, rectangle.width)
		col = rectangle.col + rectangle.width - outer_width
	else
		error("Unknown workspace panel: " .. tostring(kind))
	end

	local bordered = outer_width >= 3 and outer_height >= 3
	local border_size = bordered and 2 or 0
	local config = {
		relative = "editor",
		row = row,
		col = col,
		width = math.max(1, outer_width - border_size),
		height = math.max(1, outer_height - border_size),
		focusable = true,
		zindex = is_front and 60 or 50,
	}

	if bordered then
		config.border = "rounded"
		config.title = panel_title(kind, buf)
		config.title_pos = "center"
	end

	if opening then
		config.style = "minimal"
	end

	return config
end

function M.mark_panel(kind, buf, cwd)
	vim.b[buf].panel_kind = kind
	vim.b[buf].panel_cwd = cwd
	vim.bo[buf].bufhidden = "hide"
end

function M.find_panel_window(kind, tab)
	tab = current_tab(tab)

	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
		if is_floating(win) and M.window_group(win) == kind then
			return win
		end
	end
end

function M.remembered_panel_buffer(kind, tab)
	tab = current_tab(tab)
	local remembered = state.panel_buffers[tab]
		and state.panel_buffers[tab][kind]

	if remembered
		and vim.api.nvim_buf_is_valid(remembered)
		and panel_kind(remembered) == kind
	then
		return remembered
	end

	if state.panel_buffers[tab] then
		state.panel_buffers[tab][kind] = nil
	end
end

function M.open_panel(kind, buf, enter, cwd)
	local code_win = M.ensure_code_window()
	if not code_win then
		return nil
	end

	local tab = vim.api.nvim_win_get_tabpage(code_win)
	state.front_panel[tab] = kind
	M.mark_panel(kind, buf, cwd or vim.b[buf].panel_cwd)

	local win = vim.api.nvim_open_win(
		buf,
		enter ~= false,
		panel_config(kind, code_win, true, buf)
	)
	remember_panel_buffer(kind, buf, tab)
	set_window_group(win, kind)
	vim.api.nvim_win_set_var(win, "workspace_panel_style", panel_style_version)
	vim.api.nvim_win_set_var(
		win,
		"workspace_panel_title",
		panel_title(kind, buf)
	)
	vim.wo[win].winblend = 0

	local panel_cwd = vim.b[buf].panel_cwd
	if panel_cwd and vim.fn.isdirectory(panel_cwd) == 1 then
		vim.api.nvim_win_call(win, function()
			vim.cmd("lcd " .. vim.fn.fnameescape(panel_cwd))
		end)
	end

	state.front_panel[tab] = kind
	M.reflow()

	return win
end

function M.focus_panel(kind)
	local win = M.find_panel_window(kind)
	if not win then
		return false
	end

	local tab = vim.api.nvim_win_get_tabpage(win)
	state.front_panel[tab] = kind
	remember_panel_buffer(kind, vim.api.nvim_win_get_buf(win), tab)
	vim.api.nvim_set_current_win(win)
	M.reflow()
	return true
end

function M.hide_panel(kind)
	local win = M.find_panel_window(kind)
	if not win then
		return false
	end

	remember_panel_buffer(
		kind,
		vim.api.nvim_win_get_buf(win),
		vim.api.nvim_win_get_tabpage(win)
	)
	vim.api.nvim_win_hide(win)
	return true
end

local function focus_managed_window(win)
	if not win
		or not vim.api.nvim_win_is_valid(win)
		or win == vim.api.nvim_get_current_win()
	then
		return
	end

	local kind = M.window_group(win)

	if kind == "terminal" or kind == "codex" then
		state.front_panel[vim.api.nvim_win_get_tabpage(win)] = kind
	end

	vim.api.nvim_set_current_win(win)

	if kind == "terminal" or kind == "codex" then
		M.reflow()
	end
end

function M.focus_area(kind)
	local win

	if kind == "code" then
		win = M.ensure_code_window(nil, "last")
	elseif kind == "tree" then
		win = M.ensure_tree()
	elseif kind == "terminal" or kind == "codex" then
		win = M.find_panel_window(kind)
	end

	focus_managed_window(win)
	return win ~= nil
end

function M.toggle_tree_focus()
	M.repair_buffer_routes()
	local tree_win = M.find_tree_window()

	if tree_win and tree_win == vim.api.nvim_get_current_win() then
		local ok, api = pcall(require, "nvim-tree.api")
		if ok then
			api.tree.close()
		else
			pcall(vim.api.nvim_win_close, tree_win, true)
		end
		active_layout().tree_visible = false
		M.schedule_reflow()
		return true
	end

	tree_win = tree_win or M.ensure_tree()
	if tree_win then
		active_layout().tree_visible = true
	end
	focus_managed_window(tree_win)
	return tree_win ~= nil
end

local function config_changed(win, current, wanted)
	local ok, style = pcall(
		vim.api.nvim_win_get_var,
		win,
		"workspace_panel_style"
	)
	if not ok or style ~= panel_style_version then
		return true
	end

	local title_ok, title = pcall(
		vim.api.nvim_win_get_var,
		win,
		"workspace_panel_title"
	)
	if not title_ok or not vim.deep_equal(title, wanted.title or "") then
		return true
	end

	for _, key in ipairs({
		"relative",
		"row",
		"col",
		"width",
		"height",
		"focusable",
		"zindex",
	}) do
		if current[key] ~= wanted[key] then
			return true
		end
	end

	return false
end

function M.reflow()
	if reflowing then
		return
	end

	reflowing = true
	local ok, err = pcall(function()
		for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
			local code_win = M.find_code_window(tab)

			if code_win then
				if M.is_dual_mode(tab) then
					dual_visible_widths(tab, true)
				end
				for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
					local kind = M.window_group(win)

					if is_floating(win)
						and (kind == "terminal" or kind == "codex")
					then
						local wanted = panel_config(
							kind,
							code_win,
							false,
							vim.api.nvim_win_get_buf(win)
						)
						local current = wanted and vim.api.nvim_win_get_config(win)

						if wanted and config_changed(win, current, wanted) then
							local configured = pcall(
								vim.api.nvim_win_set_config,
								win,
								wanted
							)
							if configured then
								vim.api.nvim_win_set_var(
									win,
									"workspace_panel_style",
									panel_style_version
								)
								vim.api.nvim_win_set_var(
									win,
									"workspace_panel_title",
									wanted.title or ""
								)
							end
						end
					end
				end
			end
		end
	end)

	reflowing = false

	if not ok then
		vim.notify(tostring(err), vim.log.levels.ERROR)
	end
end

function M.schedule_reflow()
	if reflow_scheduled then
		return
	end

	reflow_scheduled = true
	vim.schedule(function()
		reflow_scheduled = false
		M.reflow()
	end)
end

function M.repair_buffer_routes()
	if repairing_routes then
		return
	end

	repairing_routes = true
	local ok, err = pcall(function()
		for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
			for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
				local wanted_group = M.window_group(win)
				local buf = vim.api.nvim_win_get_buf(win)
				local actual_group = M.buffer_group(buf)

				if wanted_group and actual_group and wanted_group ~= actual_group then
					local replacement = replacement_for_window(win, buf)
					if replacement then
						set_window_buffer(win, replacement)
					elseif wanted_group == "tree"
						or wanted_group == "terminal"
						or wanted_group == "codex"
					then
						vim.api.nvim_win_hide(win)
					end
				end
			end
		end
	end)

	repairing_routes = false
	if not ok then
		vim.notify(tostring(err), vim.log.levels.ERROR)
	end
end

function M.schedule_route_repair()
	if route_repair_scheduled then
		return
	end

	route_repair_scheduled = true
	vim.schedule(function()
		route_repair_scheduled = false
		M.repair_buffer_routes()
	end)
end

function M.resize_managed_float(direction, amount)
	local kind = M.window_group(vim.api.nvim_get_current_win())

	if kind ~= "terminal" and kind ~= "codex" then
		return false
	end

	local tab = vim.api.nvim_get_current_tabpage()
	local code_win = M.find_code_window(tab)
	amount = amount or 3
	state.front_panel[tab] = kind

	if kind == "terminal" then
		local layout = active_layout(tab)
		local expansion = terminal_expansion(tab)
		if expansion then
			if expansion.mode == "full" then
				layout.terminal_height = code_win
					and vim.api.nvim_win_get_height(code_win)
					or layout.terminal_height
			elseif expansion.mode == "smart" then
				layout.terminal_height = expansion.height
			end
			set_terminal_expansion(nil, tab)
		end

		if direction == "up" then
			layout.terminal_height = layout.terminal_height + amount
		elseif direction == "down" then
			layout.terminal_height = layout.terminal_height - amount
		end

		local maximum = code_win and vim.api.nvim_win_get_height(code_win) or layout.terminal_height
		local minimum = maximum >= 3 and 3 or 1
		layout.terminal_height = clamp(layout.terminal_height, minimum, maximum)
		state.terminal_height = layout.terminal_height
	else
		if M.is_dual_mode(tab) then
			local layout = tab_layouts(tab).dual
			if direction == "left" then
				layout.right_width = layout.right_width - amount
			elseif direction == "right" then
				layout.right_width = layout.right_width + amount
			end
			local right = M.find_code_window(tab, "right")
			local maximum = right
				and math.max(1, vim.api.nvim_win_get_width(right) - 3)
				or layout.right_width
			layout.right_width = clamp(
				layout.right_width,
				math.min(20, maximum),
				maximum
			)
		else
			local layout = tab_layouts(tab).single
			if direction == "left" then
				layout.codex_width = layout.codex_width + amount
			elseif direction == "right" then
				layout.codex_width = layout.codex_width - amount
			end

			local maximum = code_win and vim.api.nvim_win_get_width(code_win) or layout.codex_width
			local minimum = maximum >= 3 and 3 or 1
			layout.codex_width = clamp(layout.codex_width, minimum, maximum)
			state.codex_width = layout.codex_width
		end
	end

	M.reflow()
	return true
end

function M.resize_dual_code_panes(direction, amount)
	local tab = vim.api.nvim_get_current_tabpage()
	if not M.is_dual_mode(tab)
		or not is_code_window(vim.api.nvim_get_current_win(), tab)
		or (direction ~= "left" and direction ~= "right")
	then
		return false
	end

	local layout = tab_layouts(tab).dual
	local total = layout.left_width + layout.right_width
	local delta = direction == "right" and amount or -amount
	local minimum = math.min(20, math.max(1, math.floor(total / 2)))
	layout.left_width = clamp(
		layout.left_width + delta,
		minimum,
		total - minimum
	)
	layout.right_width = total - layout.left_width
	dual_visible_widths(tab, true)
	M.reflow()
	return true
end

local function current_terminal()
	local win = vim.api.nvim_get_current_win()
	if M.window_group(win) ~= "terminal" then
		vim.notify("Use this shortcut in the terminal panel", vim.log.levels.INFO)
		return nil
	end

	return win, vim.api.nvim_win_get_buf(win)
end

function M.toggle_terminal_full_height()
	if not current_terminal() then
		return false
	end

	local expansion = terminal_expansion()
	if expansion and expansion.mode == "full"
	then
		set_terminal_expansion(nil)
	else
		set_terminal_expansion({ mode = "full" })
	end

	M.reflow()
	return true
end

function M.toggle_terminal_command_height()
	local win, buf = current_terminal()
	if not win then
		return false
	end

	local expansion = terminal_expansion()
	if expansion and expansion.mode == "smart"
	then
		set_terminal_expansion(nil)
		M.reflow()
		return true
	end

	local rows, err = require("features.terminal_commands")
		.completed_command_rows(buf)
	if not rows then
		vim.notify(err, vim.log.levels.INFO)
		return false
	end

	local code_win = M.find_code_window()
	local bordered = code_win
		and vim.api.nvim_win_get_width(code_win) >= 3
		and vim.api.nvim_win_get_height(code_win) >= 3
	local border_size = bordered and 2 or 0
	set_terminal_expansion({
		mode = "smart",
		height = rows + border_size,
	})
	M.reflow()
	return true
end

function M.apply_tree_width(tab)
	tab = current_tab(tab)
	local tree_win = M.find_tree_window(tab)
	if not tree_win then
		return false
	end
	local layout = active_layout(tab)
	pcall(vim.api.nvim_win_set_width, tree_win, layout.tree_width)
	layout.tree_visible = true
	M.schedule_reflow()
	return true
end

function M.ensure_tree()
	local tree_win = M.find_tree_window()
	if tree_win then
		active_layout().tree_visible = true
		return tree_win
	end

	local code_win = M.find_code_window(nil, "last") or M.find_code_window()
	if code_win then
		vim.api.nvim_set_current_win(code_win)
	end

	local ok, api = pcall(require, "nvim-tree.api")
	if not ok then
		return nil
	end

	api.tree.open()
	tree_win = M.find_tree_window()
	if tree_win then
		M.apply_tree_width()
	end
	return tree_win
end

local function close_tree()
	local tree_win = M.find_tree_window()
	if not tree_win then
		return
	end
	local ok, api = pcall(require, "nvim-tree.api")
	if ok then
		api.tree.close()
	else
		pcall(vim.api.nvim_win_close, tree_win, true)
	end
end

local function save_active_layout(tab)
	tab = current_tab(tab)
	local layout = active_layout(tab)
	local tree_win = M.find_tree_window(tab)
	layout.tree_visible = tree_win ~= nil
	if tree_win then
		layout.tree_width = vim.api.nvim_win_get_width(tree_win)
	end
end

local function apply_tree_layout(tab)
	tab = current_tab(tab)
	local layout = active_layout(tab)
	if layout.tree_visible then
		local tree_win = M.ensure_tree()
		if tree_win then
			pcall(vim.api.nvim_win_set_width, tree_win, layout.tree_width)
		end
	else
		close_tree()
	end
end

local function close_extra_code_windows(tab, keep)
	local kept = {}
	for _, win in pairs(keep or {}) do
		if win then
			kept[win] = true
		end
	end
	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
		if is_code_window(win, tab) and not kept[win] then
			pcall(vim.api.nvim_win_close, win, false)
		end
	end
end

function M.toggle_dual_mode()
	local tab = vim.api.nvim_get_current_tabpage()
	local origin = vim.api.nvim_get_current_win()
	local origin_group = M.window_group(origin)
	save_active_layout(tab)

	if M.is_dual_mode(tab) then
		local keep = M.find_code_window(tab, "last")
			or M.find_code_window(tab, "right")
			or M.find_code_window(tab, "left")
		state.layout_modes[tab] = "single"
		if keep and vim.api.nvim_win_is_valid(keep) then
			close_extra_code_windows(tab, { keep })
			remember_code_pane(tab, "single", keep)
			state.code_panes[tab].left = nil
			state.code_panes[tab].right = nil
			state.last_code_windows[tab] = keep
		end
	else
		local primary = M.find_code_window(tab, "single")
		state.layout_modes[tab] = "dual"
		state.code_panes[tab] = state.code_panes[tab] or {}
		state.code_panes[tab].single = nil
		if primary and vim.api.nvim_win_is_valid(primary) then
			remember_code_pane(tab, "right", primary)
			state.last_code_windows[tab] = primary
		end
		M.ensure_code_window(tab)
	end

	local layout = active_layout(tab)
	state.terminal_height = layout.terminal_height
	set_terminal_expansion(nil, tab)
	if not M.is_dual_mode(tab) then
		state.codex_width = layout.codex_width
	end
	apply_tree_layout(tab)
	if M.is_dual_mode(tab) then
		dual_visible_widths(tab, true)
	end
	M.reflow()

	if origin_group == "terminal" or origin_group == "codex" then
		if vim.api.nvim_win_is_valid(origin) then
			vim.api.nvim_set_current_win(origin)
		end
	else
		local target = M.find_code_window(tab, "last") or M.find_code_window(tab)
		if target then
			vim.api.nvim_set_current_win(target)
		end
	end

	return M.layout_mode(tab)
end

function M.snapshot_layout_state(tab)
	tab = current_tab(tab)
	save_active_layout(tab)
	return {
		mode = M.layout_mode(tab),
		layouts = vim.deepcopy(tab_layouts(tab)),
	}
end

function M.restore_layout_state(snapshot, tab)
	if type(snapshot) ~= "table" or type(snapshot.layouts) ~= "table" then
		return false
	end
	tab = current_tab(tab)
	if tab ~= vim.api.nvim_get_current_tabpage() then
		return false
	end

	state.layouts[tab] = vim.deepcopy(snapshot.layouts)
	local wanted_mode = snapshot.mode == "dual" and "dual" or "single"
	if M.layout_mode(tab) ~= wanted_mode then
		M.toggle_dual_mode()
	end
	state.layouts[tab] = vim.deepcopy(snapshot.layouts)
	state.layout_modes[tab] = wanted_mode
	local layout = active_layout(tab)
	state.terminal_height = layout.terminal_height
	if wanted_mode == "single" then
		state.codex_width = layout.codex_width
	else
		M.ensure_code_window(tab)
		dual_visible_widths(tab, true)
	end
	apply_tree_layout(tab)
	M.reflow()
	return true
end

function M.reset()
	local tab = vim.api.nvim_get_current_tabpage()
	local origin = vim.api.nvim_get_current_win()
	local mode = M.layout_mode(tab)
	state.layouts[tab] = state.layouts[tab] or {}
	state.layouts[tab][mode] = default_layout(mode)
	local layout = active_layout(tab)
	state.terminal_height = layout.terminal_height
	set_terminal_expansion(nil, tab)

	if mode == "dual" then
		M.ensure_code_window(tab)
		local left = M.find_code_window(tab, "left")
		local right = M.find_code_window(tab, "right")
		close_extra_code_windows(tab, { left, right })
		close_tree()
		dual_visible_widths(tab, true)
	else
		local code_win = M.ensure_code_window(tab)
		close_extra_code_windows(tab, { code_win })
		state.codex_width = layout.codex_width
		local tree_win = M.ensure_tree()
		if tree_win then
			pcall(vim.api.nvim_win_set_width, tree_win, layout.tree_width)
		end
	end

	M.reflow()
	if vim.api.nvim_win_is_valid(origin) then
		vim.api.nvim_set_current_win(origin)
	else
		local target = M.find_code_window(tab, "last") or M.find_code_window(tab)
		if target then
			vim.api.nvim_set_current_win(target)
		end
	end
end

local layout_group = vim.api.nvim_create_augroup("WorkspaceLayout", {
	clear = true,
})

vim.api.nvim_create_autocmd("BufAdd", {
	group = layout_group,
	callback = function(args)
		remember_navigable_buffer(args.buf)
	end,
})

vim.api.nvim_create_autocmd({ "BufDelete", "BufWipeout" }, {
	group = layout_group,
	callback = function(args)
		forget_navigable_buffer(args.buf)
	end,
})

vim.api.nvim_create_autocmd({
	"BufWinEnter",
	"TabEnter",
	"VimResized",
	"WinClosed",
	"WinNew",
	"WinResized",
}, {
	group = layout_group,
	callback = function(args)
		if args.event == "TabEnter" or args.event == "WinClosed" then
			M.schedule_code_window_repair()
		end
		M.schedule_route_repair()
		M.schedule_reflow()
		M.schedule_code_bottom_padding()
	end,
})

vim.api.nvim_create_autocmd({
	"CursorMoved",
	"CursorMovedI",
	"TextChanged",
	"TextChangedI",
}, {
	group = layout_group,
	callback = function()
		M.schedule_code_bottom_padding(vim.api.nvim_get_current_win())
	end,
})

vim.api.nvim_create_autocmd("FileChangedShell", {
	group = layout_group,
	callback = function(args)
		local buf = args.buf
		if vim.v.fcs_reason ~= "deleted"
			or not vim.api.nvim_buf_is_valid(buf)
			or M.buffer_group(buf) ~= "code"
			or vim.bo[buf].modified
		then
			vim.v.fcs_choice = "ask"
			return
		end

		-- Buffer changes are forbidden during FileChangedShell. Replace the
		-- deleted file after the event, keeping the code window itself alive.
		vim.v.fcs_choice = ""
		vim.schedule(function()
			if not vim.api.nvim_buf_is_valid(buf)
				or vim.bo[buf].modified
			then
				return
			end

			local path = vim.api.nvim_buf_get_name(buf)
			if path == "" or vim.uv.fs_stat(path) then
				return
			end

			M.detach_buffer(buf)
			pcall(vim.api.nvim_buf_delete, buf, { force = true })
			M.schedule_code_window_repair()
		end)
	end,
})

vim.api.nvim_create_autocmd("WinEnter", {
	group = layout_group,
	callback = function()
		local win = vim.api.nvim_get_current_win()
		local buf = vim.api.nvim_win_get_buf(win)
		local tab = vim.api.nvim_get_current_tabpage()
		if is_code_window(win, tab) then
			state.last_code_windows[tab] = win
		end
		local kind = stored_window_group(win)
		if not kind and is_floating(win) then
			kind = M.window_group(win)
		end
		if kind == "terminal" or kind == "codex" then
			state.front_panel[tab] = kind
			remember_panel_buffer(kind, buf, tab)
		end
		if M.buffer_group(buf) == "code"
			and vim.api.nvim_buf_get_name(buf) ~= ""
		then
			pcall(vim.cmd, "checktime " .. buf)
		end

		M.schedule_route_repair()
		M.schedule_reflow()
	end,
})

codex_status.setup({
	refresh = M.schedule_reflow,
})

M.schedule_code_bottom_padding()

return M
