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
  -- (a missing parser isn't an error: add() returns nil and a message)
  local ok, added = pcall(vim.treesitter.language.add, parser_lang)
  if not (ok and added) then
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

--- Whether `node`, or a node it's part of, is a comment.
---@param node TSNode
---@return boolean
local function in_comment(node)
  local n = node ---@type TSNode?
  while n do
    if n:type():find("comment", 1, true) then
      return true
    end
    n = n:parent()
  end
  return false
end

--- The named node at the first character of line `row` (1-based, in the buffer) of the code parsed
--- as `tree` (starting at row `offset`), and the line; nil on a blank line.
---@param buf integer
---@param tree TSNode
---@param offset integer
---@param row integer
---@return TSNode?, string?
local function node_at(buf, tree, offset, row)
  local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
  if not line or not line:find("%S") then
    return nil, line
  end
  local r, c = row - 1 - offset, #line:match("^%s*")
  -- (the line's first character: an empty range where a node starts may give its parent)
  return tree:named_descendant_for_range(r, c, r, c + 1), line
end

--- Julia: whether `node` is a string that documents the statement on the line below it.
---@param lang string
---@param node TSNode
---@return boolean
local function is_docstring(lang, node)
  return lang == "julia" and node:type() == "string_literal" and not node:has_error()
end

--- The first line from `first` to `last` of `buf` (the code, in `lang`, being lines `first`..`last`)
--- with code on it: blank lines and comments (a whole block comment at once) are skipped.
---@param buf integer
---@param lang string
---@param first integer
---@param last integer
---@param row integer The line to start from
---@return integer?
function M.next_code(buf, lang, first, last, row)
  local tree, offset = root(buf, lang, first, last)
  local spec = require("replent.languages").get(lang)
  local is_blank = require("replent.document").is_blank
  while row <= last do
    local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
    if not line then
      return nil
    end
    if not tree then
      if not (spec and is_blank(line, spec.comment)) and line:find("%S") then
        return row
      end
    elseif line:find("%S") then
      local node = node_at(buf, tree, offset, row)
      if not node or not in_comment(node) then
        return row
      end
      -- (past the whole comment)
      while
        node:parent() and in_comment(node:parent() --[[@as TSNode]])
      do
        node = node:parent() --[[@as TSNode]]
      end
      row = math.max(row, end_row(node) + offset + 1)
    end
    row = row + 1
  end
  return nil
end

--- The lines to send for line `row` of `buf` (the code being lines `first`..`last`): those of the
--- top-level statements on it (in Julia, with the docstring just above). Nil if the line is blank or
--- a comment; the line alone if tree-sitter can't tell (no parser, or a syntax error in the
--- statement).
---@param buf integer
---@param lang string
---@param first integer
---@param last integer
---@param row integer
---@return integer?, integer?
function M.range(buf, lang, first, last, row)
  local tree, offset = root(buf, lang, first, last)
  if not tree then
    local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
    local spec = require("replent.languages").get(lang)
    if not line or not line:find("%S") or (spec and require("replent.document").is_blank(line, spec.comment)) then
      return nil
    end
    return row, row
  end
  local node, line = node_at(buf, tree, offset, row)
  if not line or not line:find("%S") then
    return nil
  end
  if not node or node:id() == tree:id() then
    return row, row
  end
  -- (a comment, even inside a statement; but a line of a string that starts with "#" is code)
  if in_comment(node) then
    return nil
  end
  local parent = node:parent()
  while parent and parent:id() ~= tree:id() do
    node, parent = parent, parent:parent()
  end
  if node:has_error() then
    return row, row
  end
  -- (and the statements sharing its first or last line: `x <- 1; y <- 2`)
  local s, e = node:start(), end_row(node)
  local head, tail = node, node
  repeat
    local grown = false
    local sibling = head:prev_named_sibling()
    while sibling and end_row(sibling) >= s do
      s, head = math.min(s, sibling:start()), sibling
      sibling = sibling:prev_named_sibling()
    end
    sibling = tail:next_named_sibling()
    while sibling and sibling:start() <= e do
      e, tail = math.max(e, end_row(sibling)), sibling
      sibling = sibling:next_named_sibling()
    end
    -- (Julia: a docstring and the statement it documents, on the line below it, go together)
    sibling = head:prev_named_sibling()
    if sibling and is_docstring(lang, sibling) and end_row(sibling) == s - 1 then
      s, head, grown = sibling:start(), sibling, true
    end
    sibling = tail:next_named_sibling()
    if sibling and is_docstring(lang, tail) and sibling:start() == e + 1 and not in_comment(sibling) then
      e, tail, grown = end_row(sibling), sibling, true
    end
  until not grown
  return s + offset + 1, e + offset + 1
end

return M
