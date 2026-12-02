local config_module_roots = {
	"core",
	"features",
	"plugins",
	"lsp",
}

local function is_config_module(name)
	if name == "packages" then
		return true
	end

	for _, root in ipairs(config_module_roots) do
		if name == root or vim.startswith(name, root .. ".") then
			return true
		end
	end

	return false
end

local function loaded_config_modules()
	local result = {}

	for name, value in pairs(package.loaded) do
		if is_config_module(name) then
			result[name] = value
		end
	end

	return result
end

local function clear_config_modules()
	for name in pairs(loaded_config_modules()) do
		package.loaded[name] = nil
	end
end

local reload_in_progress = false

vim.api.nvim_create_user_command("ReloadConfig", function()
	if reload_in_progress then
		vim.notify(
			"Neovim configuration reload is already in progress",
			vim.log.levels.WARN
		)
		return
	end

	local init_file = vim.env.MYVIMRC
	if type(init_file) ~= "string" or init_file == "" then
		vim.notify("Unable to find MYVIMRC", vim.log.levels.ERROR)
		return
	end

	reload_in_progress = true
	local previous_modules = loaded_config_modules()
	clear_config_modules()

	local ok, err = xpcall(function()
		dofile(init_file)
	end, debug.traceback)

	reload_in_progress = false
	if not ok then
		-- Loading can have side effects which cannot be rolled back, but restore
		-- the previous module cache so existing callbacks keep a consistent set
		-- of implementations and a corrected configuration can be retried.
		clear_config_modules()
		for name, value in pairs(previous_modules) do
			package.loaded[name] = value
		end

		vim.notify(
			"Neovim configuration reload failed:\n" .. tostring(err),
			vim.log.levels.ERROR
		)
		return
	end

	vim.notify("Neovim configuration reloaded")
end, {
	desc = "Reload the complete Neovim configuration",
	force = true,
})
