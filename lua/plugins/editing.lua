local treesitter_group = vim.api.nvim_create_augroup("UserTreesitterStart", {
	clear = true,
})

vim.api.nvim_create_autocmd("FileType", {
	group = treesitter_group,
	pattern = {
		"rust",
		"c",
		"cpp",
		"go",
		"gomod",
		"gosum",
		"gowork",
		"python",
		"markdown",
	},
	callback = function()
		vim.treesitter.start()
	end,
})

require("nvim-autopairs").setup({
	map_cr = true,
})

local treesj = require("treesj")
treesj.setup({
	use_default_keymaps = false,
	max_join_length = 10000,
})

vim.keymap.set("n", "<leader>ta", treesj.toggle, {
	desc = "Toggle argument list between one and multiple lines",
})

local flash = require("flash")
flash.setup({})

-- Keep printable Flash keys out of Select mode so they can replace snippet
-- placeholders normally. Delete stale Select mappings during hot reload.
pcall(vim.keymap.del, "s", "s")
pcall(vim.keymap.del, "s", "S")

vim.keymap.set({ "n", "x", "o" }, "s", flash.jump, {
	desc = "Flash jump",
})

vim.keymap.set({ "n", "x", "o" }, "S", flash.treesitter, {
	desc = "Flash Treesitter",
})
