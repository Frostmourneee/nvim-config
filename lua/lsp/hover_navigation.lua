local M = {}

local hover_origins = {}

local function client_supports(client, method, bufnr)
	local ok, supported = pcall(client.supports_method, client, method, bufnr)
	return ok and supported
end

local function capture_origin(bufnr, winid)
	local clients = {}

	for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
		clients[#clients + 1] = {
			id = client.id,
			params = vim.lsp.util.make_position_params(winid, client.offset_encoding),
		}
	end

	return {
		bufnr = bufnr,
		filetype = vim.bo[bufnr].filetype,
		clients = clients,
	}
end

local function find_origin_window(bufnr)
	for _, winid in ipairs(vim.fn.win_findbuf(bufnr)) do
		if vim.api.nvim_win_is_valid(winid) then
			return winid
		end
	end
end

local function get_origin(bufnr)
	local origin = hover_origins[bufnr]
	if origin then
		return origin
	end

	local winid = find_origin_window(bufnr)
	if not winid then
		return nil
	end

	origin = capture_origin(bufnr, winid)
	hover_origins[bufnr] = origin
	return origin
end

local function pick_client(origin, method)
	local fallback

	for _, entry in ipairs(origin.clients) do
		local client = vim.lsp.get_client_by_id(entry.id)
		if client and client_supports(client, method, origin.bufnr) then
			if origin.filetype == "go" and client.name == "gopls" then
				return client, entry.params
			end
			fallback = fallback or { client, entry.params }
		end
	end

	if fallback then
		return fallback[1], fallback[2]
	end
end

local function close_hover(winid)
	if vim.api.nvim_win_is_valid(winid) then
		vim.api.nvim_win_close(winid, true)
	end
end

local function location_parts(location)
	return location.uri or location.targetUri,
		location.range or location.targetSelectionRange or location.targetRange
end

local function show_locations(result, client, title)
	if not result or vim.tbl_isempty(result) then
		vim.notify("No " .. title:lower() .. " found", vim.log.levels.INFO)
		return
	end

	local locations = vim.islist(result) and result or { result }
	if #locations == 1 then
		vim.lsp.util.show_document(locations[1], client.offset_encoding, {
			focus = true,
		})
		return
	end

	local items = vim.lsp.util.locations_to_items(locations, client.offset_encoding)
	vim.fn.setqflist({}, " ", {
		title = title,
		items = items,
	})
	vim.cmd("copen")
end

local function notify_request_error(err)
	vim.notify(err.message or tostring(err), vim.log.levels.ERROR)
end

local function request_from_origin(origin, winid, method, title)
	local client, params = pick_client(origin, method)
	if not client then
		vim.notify("No LSP client supports " .. title:lower(), vim.log.levels.WARN)
		return
	end

	client:request(method, params, function(err, result)
		if err then
			notify_request_error(err)
			return
		end

		close_hover(winid)
		show_locations(result, client, title)
	end, origin.bufnr)
end

local function method_symbol_query(line)
	local receiver, method = line:match(
		"^%s*func%s+%([^)]-[%s%*]([%w_%.]+)[^)]*%)%s+([%w_]+)%s*%("
	)
	if not receiver then
		return nil
	end

	return receiver .. "." .. method
end

local function symbol_location(symbol)
	local location = symbol.location
	if not location then
		return nil
	end

	local uri, range = location_parts(location)
	if not uri or not range then
		return nil
	end

	return location
end

local function choose_symbol(symbols, query, callback)
	local matches = {}
	for _, symbol in ipairs(symbols or {}) do
		if symbol_location(symbol) then
			local name = symbol.name or ""
			if name == query or vim.endswith(name, "." .. query) then
				matches[#matches + 1] = symbol
			end
		end
	end

	if #matches == 0 then
		vim.notify("No symbol found for " .. query, vim.log.levels.INFO)
		return
	end

	if #matches == 1 then
		callback(matches[1])
		return
	end

	vim.ui.select(matches, {
		prompt = "Select " .. query .. ":",
		format_item = function(symbol)
			return symbol.name .. " — " .. (symbol.containerName or "")
		end,
	}, callback)
end

local function request_method_navigation(origin, winid, query, method, title)
	local client = pick_client(origin, "workspace/symbol")
	if not client then
		vim.notify("No LSP client can resolve " .. query, vim.log.levels.WARN)
		return
	end

	client:request("workspace/symbol", { query = query }, function(err, symbols)
		if err then
			notify_request_error(err)
			return
		end

		choose_symbol(symbols, query, function(symbol)
			if not symbol then
				return
			end

			local location = symbol_location(symbol)
			close_hover(winid)

			if method == "textDocument/definition" then
				show_locations(location, client, title)
				return
			end

			local uri, range = location_parts(location)
			client:request(method, {
				textDocument = { uri = uri },
				position = range.start,
			}, function(implementation_err, result)
				if implementation_err then
					notify_request_error(implementation_err)
					return
				end

				show_locations(result, client, title)
			end, origin.bufnr)
		end)
	end, origin.bufnr)
end

local function navigate_from_hover(source_bufnr, hover_winid, method, title)
	local origin = get_origin(source_bufnr)
	if not origin then
		vim.notify("Unable to find the source of this hover", vim.log.levels.WARN)
		return
	end

	local query
	if origin.filetype == "go" then
		query = method_symbol_query(vim.api.nvim_get_current_line())
	end

	if query then
		request_method_navigation(origin, hover_winid, query, method, title)
	else
		request_from_origin(origin, hover_winid, method, title)
	end
end

local function setup_hover_mappings(winid)
	local ok, source_bufnr = pcall(
		vim.api.nvim_win_get_var,
		winid,
		"textDocument/hover"
	)
	if not ok or type(source_bufnr) ~= "number" then
		return
	end

	local hover_bufnr = vim.api.nvim_win_get_buf(winid)
	vim.keymap.set("n", "gd", function()
		navigate_from_hover(
			source_bufnr,
			winid,
			"textDocument/definition",
			"Definitions"
		)
	end, {
		buffer = hover_bufnr,
		silent = true,
		desc = "Go to definition from LSP hover",
	})

	vim.keymap.set("n", "gi", function()
		navigate_from_hover(
			source_bufnr,
			winid,
			"textDocument/implementation",
			"Implementations"
		)
	end, {
		buffer = hover_bufnr,
		silent = true,
		desc = "Go to implementation from LSP hover",
	})
end

local hover_group = vim.api.nvim_create_augroup("UserLspHoverNavigation", {
	clear = true,
})

vim.api.nvim_create_autocmd("WinEnter", {
	group = hover_group,
	callback = function()
		setup_hover_mappings(vim.api.nvim_get_current_win())
	end,
})

vim.api.nvim_create_autocmd("BufWipeout", {
	group = hover_group,
	callback = function(args)
		hover_origins[args.buf] = nil
	end,
})

function M.show()
	local bufnr = vim.api.nvim_get_current_buf()
	local winid = vim.api.nvim_get_current_win()
	hover_origins[bufnr] = capture_origin(bufnr, winid)

	vim.lsp.buf.hover({
		border = "rounded",
	})
end

return M
