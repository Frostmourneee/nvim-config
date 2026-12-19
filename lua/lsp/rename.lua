local M = {}

local function select_name(input)
	if not input:valid() or input:text() == "" then
		return
	end

	vim.api.nvim_win_call(input.win, function()
		vim.cmd("stopinsert")
		vim.api.nvim_win_set_cursor(input.win, { 1, 0 })
		vim.api.nvim_feedkeys(vim.keycode("v$<C-G>"), "n", false)
	end)
end

function M.rename()
	local current_name = vim.fn.expand("<cword>")
	if current_name == "" then
		vim.lsp.buf.rename()
		return
	end

	local input
	input = require("snacks").input({
		prompt = "New Name: ",
		default = current_name,
		icon = "",
		win = { row = -1 },
	}, function(new_name)
		if new_name and new_name ~= "" then
			vim.lsp.buf.rename(new_name)
		end
	end)

	local map_opts = { buffer = input.buf, silent = true }
	vim.keymap.set("s", "<Left>", "<Esc>0i", map_opts)
	vim.keymap.set("s", "<Right>", "<Esc>$a", map_opts)
	vim.keymap.set("s", "<Home>", "<Esc>0i", map_opts)
	vim.keymap.set("s", "<End>", "<Esc>$a", map_opts)
	vim.keymap.set("s", "<CR>", function()
		input:execute("confirm")
	end, map_opts)
	vim.keymap.set("s", "<Esc>", function()
		input:execute("cancel")
	end, map_opts)

	vim.schedule(function()
		select_name(input)
	end)
end

function M.toggle_case()
	local current_name = vim.fn.expand("<cword>")
	if current_name == "" then
		vim.lsp.buf.rename()
		return
	end

	local first = vim.fn.strcharpart(current_name, 0, 1)
	local lower = vim.fn.tolower(first)
	local upper = vim.fn.toupper(first)
	local toggled = first == lower and upper or lower

	vim.lsp.buf.rename(toggled .. vim.fn.strcharpart(current_name, 1))
end

return M
