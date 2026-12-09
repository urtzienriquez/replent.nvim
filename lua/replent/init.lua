--- replent.nvim: send code from a buffer to its language's REPL.
---
--- Every function acts on the current buffer, for the language of the code under the cursor (in R
--- Markdown, Quarto, Rnoweb and jnoweb documents, the chunk's).

local api = vim.api
local document = require("replent.document")
local languages = require("replent.languages")
local repl = require("replent.repl")

local M = {}

---@param opts? replent.Config
function M.setup(opts)
  require("replent.config").setup(opts)
end

local function cursor_row()
  return api.nvim_win_get_cursor(0)[1]
end

local function goto_row(row)
  api.nvim_win_set_cursor(0, { math.max(1, math.min(row, api.nvim_buf_line_count(0))), 0 })
end

--- The language of the code under the cursor, or nil (with a message) if replent supports none.
---@param row? integer
---@return string?
local function current_language(row)
  local lang = document.language(0, row or cursor_row())
  if not lang then
    vim.notify("replent: no REPL for this buffer", vim.log.levels.WARN)
  end
  return lang
end

--- Starts the REPL of the current language (`lang`, if given), or shows it if it runs.
---@param lang? string
function M.start(lang)
  lang = lang or current_language()
  if lang then
    repl.start(lang)
  end
end

--- Stops the REPL of the current language (`lang`, if given).
---@param lang? string
function M.close(lang)
  lang = lang or current_language()
  if lang then
    repl.close(lang)
  end
end

--- Whether the REPL of the current language (`lang`, if given) runs.
---@param lang? string
---@return boolean
function M.is_running(lang)
  lang = lang or document.language(0, cursor_row())
  return lang ~= nil and repl.is_running(lang)
end

--- Sends `text` to the REPL of the current language (`lang`, if given). Returns whether it was sent.
---@param text string|string[]
---@param lang? string
---@return boolean
function M.send(text, lang)
  lang = lang or current_language()
  if not lang then
    return false
  end
  if type(text) == "table" then
    text = table.concat(text, "\n")
  end
  return repl.send(lang, text)
end

--- Sends the code at the cursor, and moves the cursor to the next code:
--- - on code: the whole top-level statement(s) on that line (a function, a loop, a pipeline...);
--- - on a chunk's header: the whole chunk (the cursor goes to the next chunk);
--- - on a blank line, a comment, or the text around chunks: nothing; the cursor moves on to code.
function M.send_block()
  local buf, row = api.nvim_get_current_buf(), cursor_row()
  local first, last, lang = 1, api.nvim_buf_line_count(buf), vim.bo[buf].filetype
  local after ---@type integer? (in a chunk: the line after it)

  if document.is_document(buf) then
    local chunk = document.chunk_at(buf, row)
    if not chunk then
      goto_row(document.next_header(buf, row) or row)
      return
    end
    after = chunk.close and chunk.close + 1
    local supported = languages.get(chunk.lang) ~= nil -- (not a bash chunk...)
    if row == chunk.header or not supported then
      local lines = api.nvim_buf_get_lines(buf, chunk.first - 1, chunk.last, false)
      local empty = not table.concat(lines):find("%S")
      if not supported or empty or M.send(lines, chunk.lang) then
        goto_row(document.next_header(buf, row) or after or chunk.last)
      end
      return
    end
    first, last, lang = chunk.first, chunk.last, chunk.lang
  end

  local spec = languages.get(lang)
  if not spec then
    vim.notify("replent: no REPL for this code", vim.log.levels.WARN)
    return
  end
  local line = api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
  local s, e
  if not document.is_blank(line, spec.comment) then
    s, e = require("replent.blocks").range(buf, lang, first, last, row)
  end
  if not s then -- (no code here: on to the next)
    goto_row(document.next_code(buf, row + 1, last, spec.comment) or after or row)
    return
  end
  if M.send(api.nvim_buf_get_lines(buf, s - 1, e, false), lang) then
    goto_row(document.next_code(buf, e + 1, last, spec.comment) or after or last)
  end
end

--- Sends the visual selection (as selected: characters, lines or a block; in a document, of the
--- selected lines only the code), and leaves visual mode with the cursor below it.
function M.send_selection()
  local mode = vim.fn.mode()
  local from, to
  if mode:match("^[vV\22]") then
    from, to = vim.fn.getpos("v"), vim.fn.getpos(".")
    api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
  else -- (called after visual mode ended: the last selection)
    mode, from, to = vim.fn.visualmode(), vim.fn.getpos("'<"), vim.fn.getpos("'>")
  end
  local first, last = math.min(from[2], to[2]), math.max(from[2], to[2])
  local lang = current_language(first)
  if not lang then
    return
  end
  local lines
  if mode == "V" then
    lines = document.code_lines(0, first, last, lang)
  else
    lines = vim.fn.getregion(from, to, { type = mode })
  end
  if M.send(lines, lang) then
    goto_row(last + 1)
  end
end

--- Sends lines `first` to `last` (in a document, the code among them).
---@param first integer
---@param last integer
function M.send_lines(first, last)
  local lang = current_language(first)
  if lang then
    M.send(document.code_lines(0, first, last, lang), lang)
  end
end

--- Sends the whole buffer (in a document, the code of its chunks in the current language). A
--- language that can source files (R) sources it: the file itself if it's saved, else a copy.
function M.send_buffer()
  local buf = api.nvim_get_current_buf()
  local lang = current_language()
  if not lang then
    return
  end
  local spec = languages.get(lang) --[[@as replent.Language]]
  local lines = document.code_lines(buf, 1, api.nvim_buf_line_count(buf), lang)
  if not spec.source then
    M.send(lines, lang)
    return
  end
  local path = api.nvim_buf_get_name(buf)
  local saved = not document.is_document(buf)
    and path ~= ""
    and not vim.bo[buf].modified
    and vim.uv.fs_stat(path) ~= nil
  M.send(saved and spec.source(path) or repl.source_command(spec, lines), lang)
end

--- Sets the REPL's working directory to the buffer's file's folder (Neovim's for a buffer without
--- a file).
function M.cd()
  local lang = current_language()
  if not lang then
    return
  end
  local path = api.nvim_buf_get_name(0)
  local dir = path ~= "" and vim.fs.dirname(vim.fs.abspath(path)) or vim.fn.getcwd()
  local spec = languages.get(lang) --[[@as replent.Language]]
  if M.send(spec.cd(dir), lang) then
    vim.notify(("replent: %s → %s"):format(spec.name, vim.fn.fnamemodify(dir, ":~")))
  end
end

--- Moves the cursor to the first line of the next chunk (the previous one, if `backward`).
---@param backward? boolean
function M.next_chunk(backward)
  local row = cursor_row()
  local chunk = backward and document.chunk_at(0, row)
  local header = document.next_header(0, chunk and chunk.header or row, backward)
  if header then
    goto_row(header + 1)
  end
end

function M.prev_chunk()
  M.next_chunk(true)
end

--- Julia: activates the project in the REPL's directory and installs its dependencies.
function M.julia_instantiate()
  M.send('using Pkg; Pkg.activate("."); Pkg.instantiate()', "julia")
end

return M
