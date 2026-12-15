local M = {}

local navigation_namespace = vim.api.nvim_create_namespace("UserLspDocumentHighlightNavigation")
local states = {}

-- Ignore callbacks that belong to a module instance replaced by ReloadConfig.
_G.__lsp_document_highlight_epoch = (_G.__lsp_document_highlight_epoch or 0) + 1
local module_epoch = _G.__lsp_document_highlight_epoch

local function state_for(bufnr)
	local state = states[bufnr]
	if state then
		return state
	end

	state = {
		generation = 0,
		cancel = nil,
	}
	states[bufnr] = state
	return state
end

local function clear_namespaces(bufnr)
	if not vim.api.nvim_buf_is_valid(bufnr) then
		return
	end

	vim.lsp.util.buf_clear_references(bufnr)
	vim.api.nvim_buf_clear_namespace(bufnr, navigation_namespace, 0, -1)
end

function M.clear(bufnr)
	bufnr = bufnr == 0 and vim.api.nvim_get_current_buf() or bufnr
	local state = state_for(bufnr)

	state.generation = state.generation + 1
	if state.cancel then
		pcall(state.cancel)
		state.cancel = nil
	end

	clear_namespaces(bufnr)
end

local function add_reference(bufnr, reference, position_encoding, seen)
	local range = vim.range.lsp(bufnr, reference.range, position_encoding)
	local key = table.concat({
		range.start_row,
		range.start_col,
		range.end_row,
		range.end_col,
	}, ":")

	if seen[key] then
		return
	end
	seen[key] = true

	vim.api.nvim_buf_set_extmark(bufnr, navigation_namespace, range.start_row, range.start_col, {
		end_row = range.end_row,
		end_col = range.end_col,
		right_gravity = false,
		end_right_gravity = true,
	})
end

function M.highlight(bufnr)
	bufnr = bufnr == 0 and vim.api.nvim_get_current_buf() or bufnr
	M.clear(bufnr)

	local clients = vim.lsp.get_clients({
		bufnr = bufnr,
		method = "textDocument/documentHighlight",
	})
	if #clients == 0 then
		vim.notify("Document highlights are not supported in this buffer", vim.log.levels.WARN)
		return
	end

	local state = state_for(bufnr)
	local generation = state.generation
	state.cancel = vim.lsp.buf_request_all(
		bufnr,
		"textDocument/documentHighlight",
		function(client)
			return vim.lsp.util.make_position_params(0, client.offset_encoding)
		end,
		function(responses)
			if module_epoch ~= _G.__lsp_document_highlight_epoch
				or not vim.api.nvim_buf_is_valid(bufnr)
				or state.generation ~= generation
			then
				return
			end

			state.cancel = nil
			local seen = {}
			for client_id, response in pairs(responses) do
				local client = vim.lsp.get_client_by_id(client_id)
				local references = response.result
				if client and references then
					vim.lsp.util.buf_highlight_references(
						bufnr,
						references,
						client.offset_encoding
					)

					for _, reference in ipairs(references) do
						add_reference(bufnr, reference, client.offset_encoding, seen)
					end
				end
			end
		end
	)
end

local function compare_position(row_a, col_a, row_b, col_b)
	if row_a ~= row_b then
		return row_a < row_b and -1 or 1
	end
	if col_a ~= col_b then
		return col_a < col_b and -1 or 1
	end
	return 0
end

local function contains_cursor(mark, cursor_row, cursor_col)
	local start_comparison = compare_position(cursor_row, cursor_col, mark[2], mark[3])
	local details = mark[4]
	local end_comparison = compare_position(cursor_row, cursor_col, details.end_row, details.end_col)

	return start_comparison >= 0 and end_comparison < 0
		or start_comparison == 0 and details.end_row == mark[2] and details.end_col == mark[3]
end

local function repeat_search(key)
	local count = vim.v.count
	local command = (count > 0 and tostring(count) or "") .. key
	vim.cmd.normal({ args = { command }, bang = true })
end

local function navigate(bufnr, direction, fallback_key)
	local marks = vim.api.nvim_buf_get_extmarks(
		bufnr,
		navigation_namespace,
		0,
		-1,
		{ details = true }
	)
	if #marks == 0 then
		repeat_search(fallback_key)
		return
	end

	local cursor = vim.api.nvim_win_get_cursor(0)
	local cursor_row = cursor[1] - 1
	local cursor_col = cursor[2]
	local current_index

	for index, mark in ipairs(marks) do
		if contains_cursor(mark, cursor_row, cursor_col) then
			current_index = index
			break
		end
	end

	local target_index
	local count = vim.v.count1
	if current_index then
		target_index = ((current_index - 1 + direction * count) % #marks) + 1
	elseif direction > 0 then
		for index, mark in ipairs(marks) do
			if compare_position(mark[2], mark[3], cursor_row, cursor_col) > 0 then
				target_index = index
				break
			end
		end
		target_index = target_index or 1
		target_index = ((target_index - 1 + count - 1) % #marks) + 1
	else
		for index = #marks, 1, -1 do
			local mark = marks[index]
			if compare_position(mark[2], mark[3], cursor_row, cursor_col) < 0 then
				target_index = index
				break
			end
		end
		target_index = target_index or #marks
		target_index = ((target_index - 1 - (count - 1)) % #marks) + 1
	end

	local target = marks[target_index]
	vim.api.nvim_win_set_cursor(0, { target[2] + 1, target[3] })
	vim.cmd("normal! zv")
end

function M.setup_buffer(bufnr)
	vim.keymap.set("n", "n", function()
		navigate(bufnr, 1, "n")
	end, {
		buffer = bufnr,
		silent = true,
		desc = "Next highlighted semantic symbol reference or search match",
	})

	vim.keymap.set("n", "N", function()
		navigate(bufnr, -1, "N")
	end, {
		buffer = bufnr,
		silent = true,
		desc = "Previous highlighted semantic symbol reference or search match",
	})
end

local cleanup_group = vim.api.nvim_create_augroup("UserLspDocumentHighlightNavigation", {
	clear = true,
})

vim.api.nvim_create_autocmd("BufWipeout", {
	group = cleanup_group,
	callback = function(args)
		states[args.buf] = nil
	end,
})

-- A reloaded module must not inherit highlights without their navigation state.
for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
	clear_namespaces(bufnr)
end

return M
