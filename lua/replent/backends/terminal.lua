--- REPLs in Neovim terminal buffers. Code goes to the terminal's job only, with nvim_chan_send, after
--- checking the buffer is still that job's terminal and the job still runs.

local api = vim.api

local M = {}

---@class replent.TerminalHandle
---@field buf integer
---@field job integer

local function options()
  return require("replent.config").options.terminal
end

--- A new window, split from the current one, showing `buf`: a vertical split of the configured
--- width if the current window leaves the editor enough room, else a horizontal one.
---@param buf integer
---@return integer window
local function open_window(buf)
  local opts = options()
  local current = api.nvim_get_current_win()
  local width = api.nvim_win_get_width(current)
  local config ---@type vim.api.keyset.win_config
  if opts.width > 0 and width > opts.width + opts.min_editor_width then
    config = { split = opts.position == "left" and "left" or "right", width = opts.width }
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

--- Names the terminal `buf` after the language (`terminal.name`), with a number if a buffer has that
--- name already (a REPL that failed, kept to show its error).
---@param buf integer
---@param lang_name string
local function rename(buf, lang_name)
  local old = api.nvim_buf_get_name(buf)
  local taken = {}
  for _, b in ipairs(api.nvim_list_bufs()) do
    taken[api.nvim_buf_get_name(b)] = b
  end
  local base = options().name:format(lang_name)
  local name, n = base, 1
  while taken[name] do
    n = n + 1
    name = ("%s (%d)"):format(base, n)
  end
  api.nvim_buf_set_name(buf, name)
  -- (renaming leaves an unloaded buffer of the old name behind, as the alternate file: wiped)
  for _, b in ipairs(api.nvim_list_bufs()) do
    if b ~= buf and not api.nvim_buf_is_loaded(b) and api.nvim_buf_get_name(b) == old then
      api.nvim_buf_delete(b, { force = true })
    end
  end
end

--- Starts `command` in a terminal in a new split (the cursor stays where it is), in a buffer named
--- after the language.
---@param command string
---@param lang_name string The language's name ("R", "Python"...)
---@param on_exit fun(code: integer) Called when the REPL exits (not when its buffer was deleted)
---@return replent.TerminalHandle? handle
---@return string? error
function M.start(command, lang_name, on_exit)
  local cwd = vim.fn.getcwd() -- (the code window's)
  local buf = api.nvim_create_buf(options().listed, false)
  local win = open_window(buf)
  local ok, job = pcall(api.nvim_buf_call, buf, function()
    return vim.fn.jobstart(command, {
      term = true,
      cwd = cwd,
      on_exit = function(_, code)
        if api.nvim_buf_is_valid(buf) then
          on_exit(code)
        end
      end,
    })
  end)
  if not ok or type(job) ~= "number" or job <= 0 then
    pcall(api.nvim_win_close, win, true)
    pcall(api.nvim_buf_delete, buf, { force = true })
    return nil, ok and ("could not run %q"):format(command) or tostring(job)
  end
  rename(buf, lang_name)
  return { buf = buf, job = job }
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
--- make the REPL take it as one paste (no auto-indentation, blank lines kept).
---@param handle replent.TerminalHandle
---@param text string Code without control characters
---@param opts { bracketed: boolean, enters: integer }
---@return boolean sent
function M.send(handle, text, opts)
  if not M.alive(handle) then
    return false
  end
  text = text:gsub("\n", "\r")
  if opts.bracketed then
    text = "\27[200~" .. text .. "\27[201~"
  end
  api.nvim_chan_send(handle.job, text .. ("\r"):rep(opts.enters))
  follow(handle.buf)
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
  open_window(handle.buf)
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
