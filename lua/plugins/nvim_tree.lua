local paste_screenshot = require("features.paste_screenshot")
local workspace_layout = require("features.workspace_layout")

require("nvim-tree").setup({
	sync_root_with_cwd = true,

	filters = {
		git_ignored = false,
	},

	view = {
		number = false,
		relativenumber = false,
		side = "left",
		width = 30,
	},

	actions = {
		change_dir = {
			enable = true,
			global = true,
		},
		remove_file = {
			-- The code window is the anchor for the workspace and its floats.
			-- Let Neovim replace a deleted buffer instead of closing the window.
			close_window = false,
		},

		open_file = {
			resize_window = false,
		},
	},

	on_attach = function(bufnr)
		local api = require("nvim-tree.api")

		api.config.mappings.default_on_attach(bufnr)

		local function opts(desc)
			return {
				desc = "nvim-tree: " .. desc,
				buffer = bufnr,
				noremap = true,
				silent = true,
				nowait = true,
			}
		end

		local function open_and_focus()
			local node = api.tree.get_node_under_cursor()
			if not node then
				return
			end

			if node.nodes ~= nil then
				if not node.open then
					api.node.open.edit()
				end
			else
				workspace_layout.edit_file(node.absolute_path, false)
			end
		end

		local function open_keep_focus()
			local node = api.tree.get_node_under_cursor()
			if not node then
				return
			end

			if node.nodes ~= nil then
				if not node.open then
					api.node.open.edit()
				end
			else
				workspace_layout.edit_file(node.absolute_path, true)
			end
		end

		local function close_node()
			local node = api.tree.get_node_under_cursor()
			if not node then
				return
			end

			local cwd = vim.fn.getcwd()

			local function is_inside_cwd(path)
				return path == cwd or path:sub(1, #cwd + 1) == cwd .. "/"
			end

			if node.nodes ~= nil then
				if node.open then
					api.node.open.edit()
					return
				end

				local parent_path = vim.fn.fnamemodify(node.absolute_path, ":h")
				if is_inside_cwd(parent_path) and parent_path ~= cwd then
					api.node.navigate.parent()
					local parent = api.tree.get_node_under_cursor()
					if parent and parent.nodes ~= nil and parent.open then
						api.node.open.edit()
					end
				end
				return
			end

			local parent_path = vim.fn.fnamemodify(node.absolute_path, ":h")
			if is_inside_cwd(parent_path) and parent_path ~= cwd then
				api.node.navigate.parent()
				api.node.open.edit()
			end
		end

		vim.keymap.set("n", "<leader>p", function()
			paste_screenshot.from_nvim_tree(api)
		end, opts("Paste screenshot"))

		vim.keymap.set("n", "l", open_and_focus, opts("Open and focus"))
		vim.keymap.set("n", "L", open_keep_focus, opts("Open, keep focus on tree"))
		vim.keymap.set("n", "j", close_node, opts("Close"))
		vim.keymap.set("n", "J", api.tree.collapse_all, opts("Collapse all"))
	end,
})

-- Clear the old tree toggle when reloading an existing session. Tree is now
-- opened and focused through <leader>j.
pcall(vim.keymap.del, "n", "<leader>t")

vim.keymap.set("n", "<leader>of", function()
	local file = vim.fs.normalize(vim.api.nvim_buf_get_name(0))
	-- Code panes can have different window-local directories in dual mode.
	-- The global cwd is the workspace root that nvim-tree must stay within.
	local cwd = vim.fs.normalize(vim.fn.getcwd(-1, -1))
	local cwd_prefix = cwd == "/" and cwd or cwd .. "/"

	if file == "." or (file ~= cwd and not vim.startswith(file, cwd_prefix)) then
		vim.api.nvim_echo({
			{ "Cannot reveal file: it is outside the current working directory", "WarningMsg" },
		}, false, {})
		return
	end

	vim.cmd("NvimTreeFindFile")
	workspace_layout.apply_tree_width()
end, {
	silent = true,
	desc = "Reveal current file in nvim-tree",
})

vim.keymap.set("n", "<leader>os", function()
	require("features.config_tree").toggle_skills()
end, {
	silent = true,
	desc = "Toggle Codex skills tree and restore temporary buffers",
})
