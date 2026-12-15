local Snacks = require("snacks")
local workspace_layout = require("features.workspace_layout")

local picker_config = {
	enabled = true,
	win = {
		input = {
			keys = {
				["i"] = { "list_up", mode = "n" },
				["k"] = { "list_down", mode = "n" },
				["<A-i>"] = { "list_up", mode = { "n", "i" } },
				["<A-k>"] = { "list_down", mode = { "n", "i" } },
				["<A-g>"] = { "toggle_ignored", mode = { "n", "i" } },
			},
		},
		list = {
			keys = {
				["i"] = "list_up",
				["k"] = "list_down",
				["<A-i>"] = "list_up",
				["<A-k>"] = "list_down",
				["<A-g>"] = "toggle_ignored",
			},
		},
	},
}

if Snacks.did_setup then
	Snacks.config.picker = vim.tbl_deep_extend(
		"force",
		Snacks.config.picker,
		picker_config
	)
else
	Snacks.setup({ picker = picker_config })
end

local function from_code_window(open_picker)
	return function()
		local current_group = workspace_layout.window_group(vim.api.nvim_get_current_win())
		local options = {}
		if current_group ~= "code" and workspace_layout.is_dual_mode() then
			options.target = "left"
		end
		local code_win = workspace_layout.target_code_window(options)
		if code_win then
			vim.api.nvim_set_current_win(code_win)
		end

		open_picker()
	end
end

vim.keymap.set("n", "<leader>sf", from_code_window(function()
	Snacks.picker.files()
end), { desc = "Find project files" })

vim.keymap.set("n", "<leader>sg", from_code_window(function()
	Snacks.picker.grep()
end), { desc = "Grep project contents" })

vim.keymap.set("n", "<leader>sb", from_code_window(function()
	Snacks.picker.buffers()
end), { desc = "Search open buffers" })

vim.keymap.set("n", "<leader>sr", from_code_window(function()
	Snacks.picker.recent()
end), { desc = "Search recent files" })

vim.keymap.set("n", "<leader>sF", from_code_window(function()
	Snacks.picker.files({
		cwd = vim.fn.expand("~"),
		hidden = true,
	})
end), { desc = "Find files from home" })
