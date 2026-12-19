local M = {}

local call_types = {
	call = true,
	call_expression = true,
}

local function node_at_cursor()
	local ok, node = pcall(vim.treesitter.get_node, {
		bufnr = 0,
		ignore_injections = false,
	})

	if not ok then
		return nil
	end

	return node
end

local function last_position(node)
	local start_row, start_col, end_row, end_col = node:range()
	if end_col > 0 then
		return end_row, end_col - 1
	end

	for row = end_row - 1, start_row, -1 do
		local line = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]
		local minimum_col = row == start_row and start_col or 0
		if line ~= nil and #line > minimum_col then
			return row, #line - 1
		end
	end

	return start_row, start_col
end

local function boundary(node, destination)
	if destination == "start" then
		local row, col = node:range()
		return row, col
	end

	return last_position(node)
end

local function containing_call_boundary(destination)
	local node = node_at_cursor()
	if node == nil then
		return nil
	end

	local cursor = vim.api.nvim_win_get_cursor(0)
	local cursor_row = cursor[1] - 1
	local cursor_col = cursor[2]

	while node ~= nil do
		if call_types[node:type()] then
			local row, col = boundary(node, destination)
			-- When already at this boundary, continue through the syntax tree so a
			-- repeated motion can reach an enclosing call.
			if row ~= cursor_row or col ~= cursor_col then
				return row, col
			end
		end

		node = node:parent()
	end

	return nil
end

local function move(destination)
	for _ = 1, vim.v.count1 do
		local row, col = containing_call_boundary(destination)
		if row == nil then
			return
		end

		vim.api.nvim_win_set_cursor(0, { row + 1, col })
	end
end

function M.to_start()
	move("start")
end

function M.to_end()
	move("end")
end

return M
