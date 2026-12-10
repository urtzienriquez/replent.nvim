--- The running REPLs, one per language, and the only way code reaches them: the REPL replent
--- started for the language, which its backend checks still runs right before writing to it. Or,
--- with none, a terminal that runs exactly the language's REPL command, which a session brought
--- back (see adopt). Nothing is ever sent anywhere else.

local languages = require("replent.languages")

local api = vim.api

local M = {}

---@class replent.Backend
---@field start fun(command: string, name: string, on_exit: fun(code: integer), opts?: table): any?, string?
---@field alive fun(handle: any): boolean
---@field send fun(handle: any, text: string, opts: { bracketed: boolean, enters: integer }): boolean Sends only if alive
---@field show fun(handle: any)
---@field close fun(handle: any)
---@field adopt? fun(command: string): any?

---@class replent.Repl
---@field backend replent.Backend
---@field handle any
---@field closed? true Closed by replent (not exited on its own)

---@type table<string, replent.Repl>
local repls = {}

local function notify(msg, level)
  vim.notify("replent: " .. msg, level or vim.log.levels.INFO)
end

---@return replent.Backend
local function backend()
  return require("replent.backends." .. require("replent.config").options.strategy)
end

--- Makes `repl` the REPL of `lang`. sessman.nvim saves it with the session, and brings it back
--- through M.restore.
---@param lang string
---@param repl replent.Repl
local function register(lang, repl)
  repls[lang] = repl
  local buf = repl.handle.buf
  if buf and api.nvim_buf_is_valid(buf) then
    vim.b[buf].sessman_restore = ("require('replent.repl').restore(%q, ctx)"):format(lang)
  end
end

--- A REPL of `lang` that replent didn't start, running in a terminal a session brought back.
---@param lang string
---@return replent.Repl?
local function adopt(lang)
  local b, spec = backend(), languages.get(lang)
  local handle = spec and b.adopt and b.adopt(spec.command)
  if handle then
    local repl = { backend = b, handle = handle }
    register(lang, repl)
    return repl
  end
end

--- The REPL of `lang`, if it still runs.
---@param lang string
---@return replent.Repl?
local function running(lang)
  local repl = repls[lang]
  if repl and not repl.backend.alive(repl.handle) then
    repls[lang] = nil
    repl = nil
  end
  return repl or adopt(lang)
end

--- Whether a REPL of `lang` runs.
---@param lang string
---@return boolean
function M.is_running(lang)
  return running(lang) ~= nil
end

--- Starts `command` as the REPL of `lang`. When it exits on its own, its window closes, unless it
--- failed: then the window stays, with the error in it.
---@param lang string
---@param spec replent.Language
---@param command string
local function spawn(lang, spec, command, opts)
  local b = backend()
  local name = spec.name
  local repl ---@type replent.Repl?
  local handle, err = b.start(command, name, function(code)
    vim.schedule(function()
      if not repl or repl.closed then
        return
      end
      if repls[lang] == repl then
        repls[lang] = nil
      end
      if code == 0 then
        b.close(repl.handle)
      else
        notify(("the %s REPL exited (code %d)"):format(name, code), vim.log.levels.WARN)
      end
    end)
  end, opts)
  if not handle then
    notify(("could not start %s: %s"):format(name, err), vim.log.levels.ERROR)
    return
  end
  repl = { backend = b, handle = handle }
  register(lang, repl)
end

--- Starts the REPL of `lang`, or shows it if it runs already (in a hidden window).
---@param lang string
function M.start(lang)
  local repl = running(lang)
  if repl then
    repl.backend.show(repl.handle)
    return
  end
  local spec = languages.get(lang)
  if not spec then
    notify(("no REPL for %q"):format(lang), vim.log.levels.ERROR)
    return
  end
  if lang == "julia" and spec.command == languages.builtin.julia.command then
    require("replent.julia").choose_command(spec.command, function(command)
      if command and not running(lang) then
        spawn(lang, spec, command)
      end
    end)
    return
  end
  spawn(lang, spec, spec.command)
end

--- Brings back the REPL of `lang` in a session sessman.nvim loads (b:sessman_restore): started
--- again in `ctx.buf`, after its scrollback. One already started while the session loaded (e.g.
--- by on_attach) is moved there instead.
---@param lang string
---@param ctx { buf: integer, cwd?: string, start: fun(cmd: string|string[], opts?: table): integer }
function M.restore(lang, ctx)
  local repl = running(lang)
  if repl then
    local buf = repl.handle.buf
    if not buf or buf == ctx.buf or not api.nvim_buf_is_valid(buf) then
      return
    end
    local wins = vim.fn.win_findbuf(ctx.buf)
    if #wins > 0 then
      for _, win in ipairs(vim.fn.win_findbuf(buf)) do
        pcall(api.nvim_win_close, win, false)
      end
      for _, win in ipairs(wins) do
        api.nvim_win_set_buf(win, buf)
      end
    end
    pcall(api.nvim_buf_delete, ctx.buf, { force = true })
    return
  end
  local spec = languages.get(lang)
  if not spec or backend() ~= require("replent.backends.terminal") then
    return
  end
  spawn(lang, spec, spec.command, { buf = ctx.buf, cwd = ctx.cwd, run = ctx.start })
end

--- Stops the REPL of `lang`.
---@param lang string
function M.close(lang)
  local repl = repls[lang]
  repls[lang] = nil
  if repl then
    repl.closed = true
    repl.backend.close(repl.handle)
  end
end

--- Removes what a terminal would take as keys rather than text: control characters (but tabs and
--- newlines), with Windows and old-Mac line ends made newlines; and the trailing newlines.
---@param text string
---@return string
local function clean(text)
  text = text:gsub("\r\n?", "\n"):gsub("[%z\1-\8\11-\31\127]", ""):gsub("%s+$", "")
  return text
end

--- `text` without the indentation all its lines share (blank lines aside).
---@param text string
---@return string
local function dedent(text)
  local lines = vim.split(text, "\n", { plain = true })
  local prefix ---@type string?
  for _, line in ipairs(lines) do
    if line:find("%S") then
      local ws = line:match("^%s*")
      if not prefix then
        prefix = ws
      else
        local n = 0
        while n < #prefix and n < #ws and prefix:byte(n + 1) == ws:byte(n + 1) do
          n = n + 1
        end
        prefix = prefix:sub(1, n)
      end
      if prefix == "" then
        return text
      end
    end
  end
  if not prefix then
    return text
  end
  for i, line in ipairs(lines) do
    lines[i] = vim.startswith(line, prefix) and line:sub(#prefix + 1) or ""
  end
  return table.concat(lines, "\n")
end

--- Sends `text` to the REPL of `lang`, to run. Returns whether it was sent (not if no REPL of `lang`
--- runs).
---@param lang string
---@param text string
---@return boolean
function M.send(lang, text)
  local spec = languages.get(lang)
  if not spec then
    notify(("no REPL for %q"):format(lang), vim.log.levels.ERROR)
    return false
  end
  text = clean(text)
  if text == "" then
    return false
  end
  if spec.dedent then
    text = dedent(text)
  end
  if spec.expand_tabs then
    text = text:gsub("\t", "    ")
  end
  local repl = running(lang)
  if repl then
    if spec.needs_source and spec.needs_source(text) then
      text = M.source_command(spec, vim.split(text, "\n", { plain = true }))
    end
    local opts = { bracketed = spec.bracketed_paste, enters = languages.enters(spec, text) }
    if repl.backend.send(repl.handle, text, opts) then
      return true
    end
    repls[lang] = nil
  end
  notify(("no %s REPL is running"):format(spec.name), vim.log.levels.WARN)
  return false
end

--- The command that runs `lines` from a temporary file (for a language with `source`).
---@param spec replent.Language
---@param lines string[]
---@return string
function M.source_command(spec, lines)
  local path = vim.fn.tempname() .. (spec.extension or "")
  vim.fn.writefile(lines, path)
  return spec.source(path)
end

return M
