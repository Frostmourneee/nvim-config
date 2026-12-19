local hover_navigation = require("lsp.hover_navigation")
local document_highlight = require("lsp.document_highlight")
local rename = require("lsp.rename")

local function set_lsp_keymaps(bufnr)
	local function map(lhs, rhs, desc)
		vim.keymap.set("n", lhs, rhs, {
			buffer = bufnr,
			silent = true,
			desc = desc,
		})
	end

	map("gd", vim.lsp.buf.definition, "Go to definition")
	map("gi", vim.lsp.buf.implementation, "Go to implementation")
	map("<leader>r", rename.rename, "Rename symbol")
	map("<leader>tc", rename.toggle_case, "Toggle first letter case")

	map("<leader>d", hover_navigation.show, "Show documentation")

	map("<leader>f", function()
		document_highlight.highlight(bufnr)
	end, "Highlight semantic symbol references and enable n/N navigation")
	document_highlight.setup_buffer(bufnr)

	map("<leader>e", vim.diagnostic.open_float, "Open diagnostics")

	map("<leader>uf", function()
		vim.lsp.buf.code_action({
			context = {
				only = { "quickfix" },
			},
			apply = true,
		})
	end, "Quick fix")
end

-- Remove the old global LSP mappings when this refactor is sourced in a
-- running instance. Fresh starts do not have these mappings yet.
for _, lhs in ipairs({
	"gd",
	"gi",
	"<leader>r",
	"<leader>tc",
	"<leader>d",
	"<leader>f",
	"<leader>e",
	"<leader>uf",
}) do
	pcall(vim.keymap.del, "n", lhs)
end

local lsp_group = vim.api.nvim_create_augroup("UserLspKeymaps", {
	clear = true,
})

vim.api.nvim_create_autocmd("LspAttach", {
	group = lsp_group,
	callback = function(args)
		set_lsp_keymaps(args.buf)
	end,
})

-- Also configure buffers whose clients were already attached before a reload.
for _, client in ipairs(vim.lsp.get_clients()) do
	for bufnr in pairs(client.attached_buffers or {}) do
		if vim.api.nvim_buf_is_valid(bufnr) then
			set_lsp_keymaps(bufnr)
		end
	end
end
