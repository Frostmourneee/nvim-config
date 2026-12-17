local M = {}

local argument_list_types = {
	argument_list = true,
	arguments = true,
}

local call_types = {
	call = true,
	call_expression = true,
}

local function argument_at_cursor()
	local ok, node = pcall(vim.treesitter.get_node, {
		bufnr = 0,
		ignore_injections = false,
	})
	if not ok or node == nil then
		return nil
	end

	while node ~= nil do
		local parent = node:parent()
		if parent == nil then
			return nil
		end

		if argument_list_types[parent:type()] then
			local call = parent:parent()
			if call ~= nil and call_types[call:type()] then
				return node
			end
		end

		node = parent
	end

	return nil
end

local function last_character_position(text, start_row, start_col)
	for index = #text, 1, -1 do
		local line = text[index]
		if line ~= "" then
			local character_start = line:find("[^\128-\191][\128-\191]*$")
			if character_start == nil then
				return nil
			end

			local row = start_row + index - 1
			local col = character_start - 1
			if index == 1 then
				col = col + start_col
			end

			return row, col
		end
	end

	return nil
end

function M.select()
	local node = argument_at_cursor()
	if node == nil then
		return
	end

	local bufnr = vim.api.nvim_get_current_buf()
	local start_row, start_col, end_row, end_col = node:range()
	local text = vim.api.nvim_buf_get_text(
		bufnr,
		start_row,
		start_col,
		end_row,
		end_col,
		{}
	)
	local last_row, last_col = last_character_position(
		text,
		start_row,
		start_col
	)
	if last_row == nil then
		return
	end

	vim.api.nvim_win_set_cursor(0, { start_row + 1, start_col })
	vim.cmd("normal! v")
	vim.api.nvim_win_set_cursor(0, { last_row + 1, last_col })
end

function M.wrap()
	local node = argument_at_cursor()
	if node == nil then
		return
	end

	local bufnr = vim.api.nvim_get_current_buf()
	local start_row, start_col, end_row, end_col = node:range()
	local text = vim.api.nvim_buf_get_text(
		bufnr,
		start_row,
		start_col,
		end_row,
		end_col,
		{}
	)
	if #text == 0 then
		return
	end

	text[1] = "(" .. text[1]
	text[#text] = text[#text] .. ")"
	vim.api.nvim_buf_set_text(
		bufnr,
		start_row,
		start_col,
		end_row,
		end_col,
		text
	)
	vim.api.nvim_win_set_cursor(0, { start_row + 1, start_col })
end

return M
