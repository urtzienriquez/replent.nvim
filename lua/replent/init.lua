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
--- Once the last statement is sent, pressing again sends nothing (until the buffer changes).
function M.send_block()
  local buf, row = api.nvim_get_current_buf(), cursor_row()
  local count = api.nvim_buf_line_count(buf)
  local first, last, lang = 1, count, vim.bo[buf].filetype
  local after ---@type integer? (in a chunk: the line after it)
  local indent = "" -- (a chunk's)

  -- (at the end of the code, where the last statement sent left the cursor)
  local done = vim.b[buf].replent_end
  vim.b[buf].replent_end = nil
  if done and done[1] == vim.b[buf].changedtick and done[2] == row then
    vim.b[buf].replent_end = done
    vim.notify("replent: end of the code", vim.log.levels.INFO)
    return
  end

  if document.is_document(buf) then
    local chunk = document.chunk_at(buf, row)
    if not chunk then
      goto_row(document.next_header(buf, row) or row)
      return
    end
    if chunk.close then
      after = chunk.close + 1
    elseif chunk.last < count then -- (a noweb chunk the next one ends)
      after = chunk.last + 1
    end
    indent = document.indent(buf, chunk)
    local supported = languages.get(chunk.lang) ~= nil -- (not a bash chunk...)
    if row == chunk.header or not supported then
      local lines = api.nvim_buf_get_lines(buf, chunk.first - 1, chunk.last, false)
      local empty = not table.concat(lines):find("%S")
      if not supported or empty or M.send(document.unindent(lines, indent), chunk.lang) then
        goto_row(document.next_header(buf, row) or after or chunk.last)
      end
      return
    end
    first, last, lang = chunk.first, chunk.last, chunk.lang
  end

  if not languages.get(lang) then
    vim.notify("replent: no REPL for this code", vim.log.levels.WARN)
    return
  end
  local blocks = require("replent.blocks")
  local s, e = blocks.range(buf, lang, first, last, row)
  if not s then -- (no code here: on to the next)
    goto_row(blocks.next_code(buf, lang, first, last, row + 1) or after or row)
    return
  end
  local lines = document.unindent(api.nvim_buf_get_lines(buf, s - 1, e, false), indent)
  if M.send(lines, lang) then
    local next = blocks.next_code(buf, lang, first, last, e + 1) or after
    goto_row(next or last)
    if not next then
      vim.b[buf].replent_end = { vim.b[buf].changedtick, cursor_row() }
    end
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

--- Outside documents: the filetype's own `lhs` motion (its ftplugin's mapping, which `on_attach`
--- may have replaced, else Vim's), with the count given.
---@param lhs "]]"|"[["
local function default_motion(lhs)
  local count = vim.v.count > 0 and tostring(vim.v.count) or ""
  local plug = require("replent.motions").plug(lhs)
  if vim.fn.maparg(plug, "n") ~= "" then
    api.nvim_feedkeys(count .. vim.keycode(plug), "m", false)
  else
    pcall(vim.cmd, "normal! " .. count .. lhs)
  end
end

--- Moves the cursor to the first line of the next chunk (the previous one, if `backward`):
--- forward, the first chunk whose header is below the cursor; backward, the chunk before the one
--- the cursor is in (its header, code or closing line), or between chunks, the one above. With a
--- count, that many chunks. Returns whether the cursor moved to a chunk.
---
--- Outside documents (R, Python... files), it does what `]]` (`[[`) does there: the ftplugin's
--- mapping, if it had one before `on_attach` mapped these keys, else Vim's motion.
---@param backward? boolean
---@return boolean
function M.next_chunk(backward)
  if not document.is_document(0) then
    default_motion(backward and "[[" or "]]")
    return false
  end
  local row = cursor_row()
  local header ---@type integer?
  for _ = 1, vim.v.count1 do
    local from = row
    if backward then
      local chunk = document.chunk_at(0, row)
      if not chunk and row > 1 then -- (on its closing line)
        chunk = document.chunk_at(0, row - 1)
        chunk = chunk and chunk.close == row and chunk or nil
      end
      from = chunk and chunk.header or row
    end
    local h = document.next_header(0, from, backward)
    if not h then
      break
    end
    header, row = h, h
  end
  if header then
    goto_row(header + 1)
    return true
  end
  return false
end

--- Moves the cursor to the first line of the previous chunk (see |replent.next_chunk()|).
---@return boolean
function M.prev_chunk()
  return M.next_chunk(true)
end

--- Julia: activates the project in the REPL's directory and installs its dependencies.
function M.julia_instantiate()
  M.send('using Pkg; Pkg.activate("."); Pkg.instantiate()', "julia")
end

return M
