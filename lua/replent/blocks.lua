--- The code to send for a line: the whole top-level statement(s) it's part of (a function
--- definition, a loop, a pipeline over several lines...), found with tree-sitter.

local api = vim.api

local M = {}

local warned = {} ---@type table<string, true>

--- The tree-sitter root for lines `first`..`last` of `buf`, in `lang`, and the row it starts at.
--- A code file uses the buffer's own parser (kept up to date incrementally); a chunk is parsed
--- alone.
---@param buf integer
---@param lang string
---@param first integer
---@param last integer
---@return TSNode?, integer
local function root(buf, lang, first, last)
  local parser_lang = vim.treesitter.language.get_lang(lang) or lang
  if not pcall(vim.treesitter.language.add, parser_lang) then
    if not warned[lang] then
      warned[lang] = true
      vim.notify(("replent: no tree-sitter parser for %s: code is sent line by line"):format(lang), vim.log.levels.WARN)
    end
    return nil, 0
  end
  local whole = first == 1 and last == api.nvim_buf_line_count(buf)
  if whole and vim.treesitter.language.get_lang(vim.bo[buf].filetype) == parser_lang then
    local parser = vim.treesitter.get_parser(buf, parser_lang, { error = false })
    if parser then
      return parser:parse()[1]:root(), 0
    end
  end
  local text = table.concat(api.nvim_buf_get_lines(buf, first - 1, last, false), "\n")
  return vim.treesitter.get_string_parser(text, parser_lang):parse()[1]:root(), first - 1
end

--- The last row a node covers (a node that ends at column 0 ends on the row before).
---@param node TSNode
---@return integer
local function end_row(node)
  local row, col = select(3, node:range())
  return (col == 0 and row > node:start()) and row - 1 or row
end

--- The lines to send for line `row` of `buf` (the code being lines `first`..`last`): those of the
--- top-level statements on it. Nil if the line is only a comment; the line alone if tree-sitter
--- can't tell (no parser, or a syntax error in the statement).
---@param buf integer
---@param lang string
---@param first integer
---@param last integer
---@param row integer
---@return integer?, integer?
function M.range(buf, lang, first, last, row)
  local tree, offset = root(buf, lang, first, last)
  if not tree then
    return row, row
  end
  local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
  if not line then
    return nil
  end
  local r, c = row - 1 - offset, #line:match("^%s*")
  -- (the line's first character: an empty range where a node starts may give its parent)
  local node = tree:named_descendant_for_range(r, c, r, c + 1)
  if not node or node:id() == tree:id() then
    return row, row
  end
  local parent = node:parent()
  while parent and parent:id() ~= tree:id() do
    node, parent = parent, parent:parent()
  end
  if node:has_error() then
    return row, row
  end
  if node:type():find("comment", 1, true) then
    return nil
  end
  -- (and the statements sharing its first or last line: `x <- 1; y <- 2`)
  local s, e = node:start(), end_row(node)
  local sibling = node:prev_named_sibling()
  while sibling and end_row(sibling) >= s do
    s = math.min(s, sibling:start())
    sibling = sibling:prev_named_sibling()
  end
  sibling = node:next_named_sibling()
  while sibling and sibling:start() <= e do
    e = math.max(e, end_row(sibling))
    sibling = sibling:next_named_sibling()
  end
  return s + offset + 1, e + offset + 1
end

return M
