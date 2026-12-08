require("blink.cmp").setup({
	keymap = {
		preset = "default",
		["<Tab>"] = { "select_next", "fallback" },
		["<S-Tab>"] = { "select_prev", "fallback" },
		["<A-n>"] = { "snippet_forward" },
		["<A-N>"] = { "snippet_backward" },
		["<A-w>"] = { "hide" },
		["<CR>"] = { "accept", "fallback" },
	},

	sources = {
		default = {
			"lsp",
			"path",
			"snippets",
			"buffer",
		},
	},

	completion = {
		documentation = {
			auto_show = true,
		},
	},
})
