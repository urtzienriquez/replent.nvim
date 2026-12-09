--- The buffer around the cursor: the language there and, in literate documents (R Markdown, Quarto,
--- Rnoweb, jnoweb), the code chunks. Lines are 1-based throughout.

local api = vim.api

local M = {}

---@alias replent.ChunkSyntax "fenced"|"noweb"

---@class replent.DocumentKind
---@field syntax replent.ChunkSyntax
---@field lang? string The language of every chunk (noweb headers don't name one)

---@type table<string, replent.DocumentKind>
local DOCUMENTS = {
  rmd = { syntax = "fenced", lang = "r" },
  quarto = { syntax = "fenced" },
  rnoweb = { syntax = "noweb", lang = "r" },
  jnoweb = { syntax = "noweb", lang = "julia" },
}

-- Fenced chunks: ```{r label, echo = FALSE} ... ``` (a fence without braces is plain code, not a
-- chunk). Noweb chunks: <<label, options>>= ... @ (the @ line may go on with text).
local FENCE = "^%s*```"
local FENCED_HEADER = "^%s*```+%s*{%s*([%w_]+)"
local NOWEB_HEADER = "^<<.*>>=%s*$"

local BATCH = 256

--- Calls `fn(row, line)` on the lines of `buf` from `row` on (upward if `step` is -1) until it
--- returns a value, and returns what it returned. Lines are read in batches, not all at once.
---@param buf integer
---@param row integer
---@param step 1|-1
---@param fn fun(row: integer, line: string): any, any
---@return any, any
local function scan(buf, row, step, fn)
  local count = api.nvim_buf_line_count(buf)
  while row >= 1 and row <= count do
    local first = step == 1 and row or math.max(1, row - BATCH + 1)
    local last = step == 1 and math.min(count, row + BATCH - 1) or row
    local lines = api.nvim_buf_get_lines(buf, first - 1, last, false)
    for i = row - first + 1, step == 1 and #lines or 1, step do
      local a, b = fn(first + i - 1, lines[i])
      if a ~= nil then
        return a, b
      end
    end
    row = step == 1 and last + 1 or first - 1
  end
  return nil
end

--- The language named by the chunk header `line`; nil if `line` is no header.
---@param doc replent.DocumentKind
---@param line string
---@return string?
local function header_lang(doc, line)
  if doc.syntax == "noweb" then
    return line:match(NOWEB_HEADER) and doc.lang or nil
  end
  local lang = line:match(FENCED_HEADER)
  return lang and lang:lower()
end

--- Whether `line` ends a chunk.
---@param doc replent.DocumentKind
---@param line string
---@return boolean
local function is_end(doc, line)
  if doc.syntax == "noweb" then
    return line == "@" or line:match("^@%s") ~= nil
  end
  return line:match(FENCE) ~= nil
end

---@class replent.Chunk
---@field header integer Its header line
---@field first integer Its first line of code
---@field last integer Its last line of code (first - 1 when it has none)
---@field close? integer The line that closes it (none at the end of the buffer, or when the next
---  noweb chunk starts right away)
---@field lang string The language its header names

--- Whether the code of `buf` is in chunks.
---@param buf integer
---@return boolean
function M.is_document(buf)
  return DOCUMENTS[vim.bo[buf].filetype] ~= nil
end

--- The chunk `row` is in, or whose header `row` is; nil on the text around chunks and on closing
--- lines.
---@param buf integer
---@param row integer
---@return replent.Chunk?
function M.chunk_at(buf, row)
  local doc = DOCUMENTS[vim.bo[buf].filetype]
  if not doc then
    return nil
  end
  local header, lang = scan(buf, row, -1, function(r, line)
    local l = header_lang(doc, line)
    if l then
      return r, l
    elseif is_end(doc, line) then
      return false
    end
  end)
  if not header then
    return nil
  end
  local stop, closed = scan(buf, header + 1, 1, function(r, line)
    if header_lang(doc, line) then
      return r, false
    elseif is_end(doc, line) then
      return r, true
    end
  end)
  stop = stop or api.nvim_buf_line_count(buf) + 1
  if row >= stop then
    return nil
  end
  return { header = header, first = header + 1, last = stop - 1, close = closed and stop or nil, lang = lang }
end

--- The header line of the next chunk after `row` (the previous one, if `backward`).
---@param buf integer
---@param row integer
---@param backward? boolean
---@return integer?
function M.next_header(buf, row, backward)
  local doc = DOCUMENTS[vim.bo[buf].filetype]
  if not doc then
    return nil
  end
  local step = backward and -1 or 1
  local header = scan(buf, row + step, step, function(r, line)
    return header_lang(doc, line) and r or nil
  end)
  return header
end

--- The language of the code at `row`: the buffer's or, in a document, the chunk's. Outside chunks
--- (or without `row`), the document's: its first chunk's that replent supports, for Quarto. Nil if
--- replent supports none.
---@param buf integer
---@param row? integer
---@return string?
function M.language(buf, row)
  local languages = require("replent.languages")
  local ft = vim.bo[buf].filetype
  local doc = DOCUMENTS[ft]
  if not doc then
    return languages.get(ft) and ft or nil
  end
  local chunk = row and M.chunk_at(buf, row)
  if chunk and languages.get(chunk.lang) then
    return chunk.lang
  end
  if doc.lang then
    return doc.lang
  end
  local first = scan(buf, 1, 1, function(_, line)
    local lang = header_lang(doc, line)
    return lang and languages.get(lang) and lang or nil
  end)
  return first
end

--- The lines from `first` to `last` that are code of `lang`: in a document, those in its chunks.
---@param buf integer
---@param first integer
---@param last integer
---@param lang string
---@return string[]
function M.code_lines(buf, first, last, lang)
  local lines = api.nvim_buf_get_lines(buf, first - 1, last, false)
  local doc = DOCUMENTS[vim.bo[buf].filetype]
  if not doc then
    return lines
  end
  local chunk = M.chunk_at(buf, first)
  local inside = chunk ~= nil and chunk.header ~= first and chunk.lang == lang
  local indent = inside and M.indent(buf, chunk --[[@as replent.Chunk]]) or ""
  local code = {}
  for _, line in ipairs(lines) do
    local l = header_lang(doc, line)
    if l then
      inside, indent = l == lang, line:match("^%s*")
    elseif is_end(doc, line) then
      inside = false
    elseif inside then
      code[#code + 1] = M.unindent({ line }, indent)[1]
    end
  end
  return code
end

--- The indentation of the chunk's header (a chunk in a list item is indented with it).
---@param buf integer
---@param chunk replent.Chunk
---@return string
function M.indent(buf, chunk)
  return api.nvim_buf_get_lines(buf, chunk.header - 1, chunk.header, false)[1]:match("^%s*")
end

--- `lines` without the indentation `indent` (a chunk's) at their start.
---@param lines string[]
---@param indent string
---@return string[]
function M.unindent(lines, indent)
  if indent == "" then
    return lines
  end
  return vim.tbl_map(function(line)
    if vim.startswith(line, indent) then
      return line:sub(#indent + 1)
    end
    return line:match("^%s*$") and "" or line
  end, lines)
end

--- Whether `line` holds no code: it's blank, or only a comment (by its text alone: without a parser).
---@param line string
---@param comment string The language's comment prefix
---@return boolean
function M.is_blank(line, comment)
  local text = line:match("^%s*(.*)$")
  return text == "" or vim.startswith(text, comment)
end

return M
