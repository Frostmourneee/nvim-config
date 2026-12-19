local M = {}

local structural_types = {
	block = true,
	class_body = true,
	declaration = true,
	document = true,
	module = true,
	program = true,
	source_file = true,
	statement_block = true,
	translation_unit = true,
}

local function is_whitespace(character)
	return character ~= nil and character:match("%s") ~= nil
end

local function is_structural(node_type)
	if structural_types[node_type] then
		return true
	end

	return node_type:match("_statement$") ~= nil
		or node_type:match("_declaration$") ~= nil
		or node_type:match("_definition$") ~= nil
		or node_type:match("_item$") ~= nil
end

local function has_parse_error(node)
	local ok, result = pcall(node.has_error, node)
	return ok and result
end

local function byte_at(line, zero_based_col)
	if zero_based_col < 0 or zero_based_col >= #line then
		return nil
	end

	return line:sub(zero_based_col + 1, zero_based_col + 1)
end

local function seed_at_cursor()
	local cursor = vim.api.nvim_win_get_cursor(0)
	local row = cursor[1] - 1
	local col = cursor[2]
	local line = vim.api.nvim_get_current_line()
	local character = byte_at(line, col)

	if character == nil or is_whitespace(character) then
		return nil
	end

	local start_col = col
	while start_col > 0 and not is_whitespace(byte_at(line, start_col - 1)) do
		start_col = start_col - 1
	end

	local end_col = col + 1
	while end_col < #line and not is_whitespace(byte_at(line, end_col)) do
		end_col = end_col + 1
	end

	return {
		start_row = row,
		start_col = start_col,
		end_row = row,
		end_col = end_col,
	}
end

local function range_contains(node, seed)
	local start_row, start_col, end_row, end_col = node:range()
	local starts_before_seed = start_row < seed.start_row
		or (start_row == seed.start_row and start_col <= seed.start_col)
	local ends_after_seed = end_row > seed.end_row
		or (end_row == seed.end_row and end_col >= seed.end_col)

	return starts_before_seed and ends_after_seed
end

local function character_before(row, col)
	if col > 0 then
		local line = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]
		return line and byte_at(line, col - 1) or nil
	end

	if row > 0 then
		return "\n"
	end

	return nil
end

local function character_after(row, col)
	local line = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1]
	if line ~= nil and col < #line then
		return byte_at(line, col)
	end

	if row + 1 < vim.api.nvim_buf_line_count(0) then
		return "\n"
	end

	return nil
end

local function is_whitespace_bounded(node)
	local start_row, start_col, end_row, end_col = node:range()
	local before = character_before(start_row, start_col)
	local after = character_after(end_row, end_col)

	return (before == nil or is_whitespace(before))
		and (after == nil or is_whitespace(after))
end

local function is_string_or_comment(node_type)
	return node_type:find("string", 1, true) ~= nil
		or node_type:find("comment", 1, true) ~= nil
		or node_type == "char_literal"
		or node_type == "character_literal"
end

local function string_or_comment_ancestor(node)
	local result = nil

	while node ~= nil do
		if is_string_or_comment(node:type()) and not has_parse_error(node) then
			result = node
		elseif result ~= nil then
			break
		end

		node = node:parent()
	end

	return result
end

local function node_at_cursor()
	local ok, node = pcall(vim.treesitter.get_node, {
		bufnr = 0,
		ignore_injections = false,
	})
	if ok and node ~= nil then
		return node
	end

	-- A parser can be attached before its first tree has been produced (most
	-- noticeably immediately after setting a buffer's filetype). Parse once
	-- synchronously in that case so the mapping does not depend on redraw timing.
	local parser_ok, parser = pcall(vim.treesitter.get_parser, 0)
	if not parser_ok or parser == nil then
		return nil
	end

	local parse_ok = pcall(parser.parse, parser)
	if not parse_ok then
		return nil
	end

	local retry_ok, retry_node = pcall(vim.treesitter.get_node, {
		bufnr = 0,
		ignore_injections = false,
	})
	if not retry_ok then
		return nil
	end

	return retry_node
end

local function object_at_cursor(seed)
	local node = node_at_cursor()
	if node == nil then
		return nil
	end

	local literal = string_or_comment_ancestor(node)
	if literal ~= nil then
		return literal
	end

	while node ~= nil do
		local node_type = node:type()
		if is_structural(node_type) then
			return nil
		end

		if range_contains(node, seed)
			and not has_parse_error(node)
			and is_whitespace_bounded(node)
		then
			return node
		end

		node = node:parent()
	end

	return nil
end

local function last_character_position(node)
	local start_row, start_col, end_row, end_col = node:range()
	local text = vim.api.nvim_buf_get_text(
		0,
		start_row,
		start_col,
		end_row,
		end_col,
		{}
	)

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
	local seed = seed_at_cursor()
	if seed == nil then
		return
	end

	local node = object_at_cursor(seed)
	if node == nil then
		vim.notify("No complete Tree-sitter object at cursor", vim.log.levels.INFO)
		return
	end

	local start_row, start_col = node:range()
	local end_row, end_col = last_character_position(node)
	if end_row == nil then
		return
	end

	vim.api.nvim_win_set_cursor(0, { start_row + 1, start_col })
	vim.cmd("normal! v")
	vim.api.nvim_win_set_cursor(0, { end_row + 1, end_col })
end

return M
