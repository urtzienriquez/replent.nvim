--- REPLs in Neovim terminal buffers. Code goes to the terminal's job only, with nvim_chan_send, after
--- checking the buffer is still that job's terminal and the job still runs.

local api = vim.api

local M = {}

---@class replent.TerminalHandle
---@field buf integer
---@field job integer
---@field ready boolean The REPL has shown its prompt (or was given time to)
---@field queue { text: string, opts: { bracketed: boolean, enters: integer } }[] Sent before then

-- A REPL is taken to be ready, its prompt shown, once its output has settled (or after a while):
-- pasted before, the bracketed-paste codes would show raw, ahead of the prompt.
local SETTLE_MS, READY_TIMEOUT_MS = 150, 5000

local function options()
  return require("replent.config").options.terminal
end

--- Whether `win` is a window of the editor's layout (not a floating one).
---@param win integer
---@return boolean
local function is_split(win)
  return win ~= 0 and api.nvim_win_is_valid(win) and api.nvim_win_get_config(win).relative == ""
end

--- The window to split: the current one, or if it floats, the previous one, or any of the tab
--- page's that doesn't float.
---@return integer
local function window_to_split()
  local current = api.nvim_get_current_win()
  if is_split(current) then
    return current
  end
  local previous = vim.fn.win_getid(vim.fn.winnr("#"))
  if is_split(previous) and api.nvim_win_get_tabpage(previous) == api.nvim_get_current_tabpage() then
    return previous
  end
  for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
    if is_split(win) then
      return win
    end
  end
  return current
end

--- A new window, split from the current one (not a floating one: see window_to_split), showing
--- `buf`: a vertical split of the configured width (columns, or a fraction of that window) if that
--- window leaves the editor enough room, else a horizontal one.
---@param buf integer
---@return integer window
local function open_window(buf)
  local opts = options()
  local current = window_to_split()
  local width = api.nvim_win_get_width(current)
  local cols = opts.width < 1 and math.floor(width * opts.width) or opts.width
  local config ---@type vim.api.keyset.win_config
  if opts.width > 0 and width > cols + opts.min_editor_width then
    config = { split = opts.position == "left" and "left" or "right", width = cols }
  else
    config = { split = opts.position == "above" and "above" or "below" }
    if opts.height > 0 and opts.height < api.nvim_win_get_height(current) - 1 then
      config.height = opts.height
    end
  end
  config.win = current
  local win = api.nvim_open_win(buf, false, config)
  for name, value in pairs(opts.options) do
    vim.wo[win][0][name] = value
  end
  return win
end

--- Moves the cursor of each window showing `buf` to its last line, so it follows the output.
---@param buf integer
local function follow(buf)
  local last = api.nvim_buf_line_count(buf)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    api.nvim_win_set_cursor(win, { last, 0 })
  end
end

--- Types `text` into the REPL's job (see M.send).
---@param handle replent.TerminalHandle
---@param text string
---@param opts { bracketed: boolean, enters: integer }
local function write(handle, text, opts)
  text = text:gsub("\n", "\r")
  if opts.bracketed then
    text = "\27[200~" .. text .. "\27[201~"
  end
  api.nvim_chan_send(handle.job, text .. ("\r"):rep(opts.enters))
  follow(handle.buf)
end

--- Marks the REPL ready once its output settles (or after READY_TIMEOUT_MS), and then types the code
--- sent before, if it still runs.
---@param handle replent.TerminalHandle
local function watch(handle)
  local settle, timeout = assert(vim.uv.new_timer()), assert(vim.uv.new_timer())
  local function ready()
    if handle.ready then
      return
    end
    handle.ready = true
    for _, timer in ipairs({ settle, timeout }) do
      timer:stop()
      timer:close()
    end
    local queue = handle.queue
    handle.queue = {}
    for _, item in ipairs(queue) do
      if not M.alive(handle) then
        break
      end
      write(handle, item.text, item.opts)
    end
  end
  local on_ready = vim.schedule_wrap(ready)
  api.nvim_buf_attach(handle.buf, false, {
    on_lines = function()
      if handle.ready then
        return true -- (detaches)
      end
      settle:stop()
      settle:start(SETTLE_MS, 0, on_ready)
    end,
  })
  timeout:start(READY_TIMEOUT_MS, 0, on_ready)
end

--- Starts `command` in a terminal in a new split (the cursor stays where it is), in a buffer of
--- Neovim's naming (term://...). With `opts.buf`, in that buffer instead, in the windows that show it, run
--- by `opts.run` (sessman's ctx.start, which shows the saved scrollback first).
---@param command string
---@param _ string The language's name ("R", "Python"...): unused
---@param on_exit fun(code: integer) Called when the REPL exits (not when its buffer was deleted)
---@param opts? { buf?: integer, cwd?: string, run?: fun(cmd: string, opts: table): integer }
---@return replent.TerminalHandle? handle
---@return string? error
function M.start(command, _, on_exit, opts)
  opts = opts or {}
  local cwd = opts.cwd or vim.fn.getcwd() -- (the code window's)
  local buf, win = opts.buf, nil
  if not buf then
    buf = api.nvim_create_buf(options().listed, false)
    local opened
    opened, win = pcall(open_window, buf)
    if not opened then
      pcall(api.nvim_buf_delete, buf, { force = true })
      return nil, tostring(win)
    end
  end
  local job_opts = {
    on_exit = function(_, code)
      if api.nvim_buf_is_valid(buf) then
        on_exit(code)
      end
    end,
  }
  local ok, job
  if opts.run then
    ok, job = pcall(opts.run, command, job_opts)
  else
    ok, job = pcall(api.nvim_buf_call, buf, function()
      return vim.fn.jobstart(command, vim.tbl_extend("force", job_opts, { term = true, cwd = cwd }))
    end)
  end
  if not ok or type(job) ~= "number" or job <= 0 then
    if win then
      pcall(api.nvim_win_close, win, true)
      pcall(api.nvim_buf_delete, buf, { force = true })
    end
    return nil, ok and ("could not run %q"):format(command) or tostring(job)
  end
  local handle = { buf = buf, job = job, ready = false, queue = {} } ---@type replent.TerminalHandle
  watch(handle)
  return handle
end

--- A REPL running `command` that replent didn't start: a terminal buffer whose job still runs, and
--- whose name (term://CWD//PID:COMMAND) says it runs `command` itself (not a shell running it), as
--- when a session (:mksession with 'sessionoptions' "terminal") brings terminals back. A juliaup
--- channel after the program (`julia +1.11`) is ignored.
---@param command string
---@return replent.TerminalHandle? handle
function M.adopt(command)
  for _, buf in ipairs(api.nvim_list_bufs()) do
    local ran = api.nvim_buf_get_name(buf):match("^term://.-//%d+:(.*)$")
    local job = vim.bo[buf].channel
    if
      ran
      and vim.bo[buf].buftype == "terminal"
      and job > 0
      and vim.fn.jobwait({ job }, 0)[1] == -1
      and (ran == command or ran:gsub("^(%S+) %+%S+", "%1", 1) == command)
    then
      local handle = { buf = buf, job = job, ready = false, queue = {} } ---@type replent.TerminalHandle
      watch(handle)
      return handle
    end
  end
end

--- Whether the REPL still runs, in its terminal buffer.
---@param handle replent.TerminalHandle
---@return boolean
function M.alive(handle)
  local buf, job = handle.buf, handle.job
  return api.nvim_buf_is_valid(buf)
    and vim.bo[buf].buftype == "terminal"
    and vim.bo[buf].channel == job
    and vim.fn.jobwait({ job }, 0)[1] == -1
end

--- Types `text` into the REPL, then presses Enter `enters` times. Bracketed-paste codes around it
--- make the REPL take it as one paste (no auto-indentation, blank lines kept). Bracketed code sent
--- before the REPL is ready waits for it (and the code sent after that, to keep the order).
---@param handle replent.TerminalHandle
---@param text string Code without control characters
---@param opts { bracketed: boolean, enters: integer }
---@return boolean sent
function M.send(handle, text, opts)
  if not M.alive(handle) then
    return false
  end
  if not handle.ready and (opts.bracketed or #handle.queue > 0) then
    handle.queue[#handle.queue + 1] = { text = text, opts = opts }
    return true
  end
  write(handle, text, opts)
  return true
end

--- Shows the REPL in a window of the current tab page, if none shows it there.
---@param handle replent.TerminalHandle
function M.show(handle)
  local tab = api.nvim_get_current_tabpage()
  for _, win in ipairs(vim.fn.win_findbuf(handle.buf)) do
    if api.nvim_win_get_tabpage(win) == tab then
      return
    end
  end
  local ok, err = pcall(open_window, handle.buf)
  if not ok then
    vim.notify("replent: " .. tostring(err), vim.log.levels.ERROR)
    return
  end
  follow(handle.buf)
end

--- Stops the REPL and deletes its buffer (closing its windows).
---@param handle replent.TerminalHandle
function M.close(handle)
  vim.fn.jobstop(handle.job)
  if not api.nvim_buf_is_valid(handle.buf) then
    return
  end
  for _, win in ipairs(vim.fn.win_findbuf(handle.buf)) do
    pcall(api.nvim_win_close, win, true) -- (fails on the last window: the buffer's deletion then empties it)
  end
  api.nvim_buf_delete(handle.buf, { force = true })
end

return M
