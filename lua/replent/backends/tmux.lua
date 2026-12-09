--- REPLs in tmux panes. A pane is addressed by its id (`%12`) on the server Neovim runs in, and
--- before code goes to it, the pane must still be there and run the process replent started: tmux
--- never picks another pane in its place.

local M = {}

---@class replent.TmuxHandle
---@field socket string The tmux server's socket
---@field pane string Pane id
---@field pid string The pane's process id

local BUFFER = "replent"

local SPLITS = {
  right = { "-h" },
  left = { "-h", "-b" },
  below = { "-v" },
  above = { "-v", "-b" },
}

--- Runs a tmux command (a list of arguments; ";" separates several) on `socket`.
---@param socket string
---@param args string[]
---@param stdin? string
---@return vim.SystemCompleted
local function tmux(socket, args, stdin)
  return vim.system(vim.list_extend({ "tmux", "-S", socket }, args), { stdin = stdin, text = true }):wait()
end

--- Starts `command` in a new pane beside Neovim's (the focus stays on Neovim).
---@param command string
---@param _ string The language's name (the pane's title is the REPL's own)
---@return replent.TmuxHandle? handle
---@return string? error
function M.start(command, _)
  local socket = (vim.env.TMUX or ""):match("^([^,]+)")
  if not socket then
    return nil, "Neovim isn't running in tmux"
  end
  local opts = require("replent.config").options.tmux
  local args = { "split-window", "-d", "-P", "-F", "#{pane_id} #{pane_pid}", "-c", vim.fn.getcwd() }
  vim.list_extend(args, SPLITS[opts.position])
  if vim.env.TMUX_PANE then
    vim.list_extend(args, { "-t", vim.env.TMUX_PANE })
  end
  if opts.size then
    vim.list_extend(args, { "-l", tostring(opts.size) })
  end
  args[#args + 1] = command
  local result = tmux(socket, args)
  local pane, pid = (result.stdout or ""):match("^(%%%d+) (%d+)")
  if result.code ~= 0 or not pane or not pid then
    return nil, vim.trim(result.stderr or "tmux split-window failed")
  end
  return { socket = socket, pane = pane, pid = pid }
end

--- Whether the pane is still there, running the REPL's process.
---@param handle replent.TmuxHandle
---@return boolean
function M.alive(handle)
  local result = tmux(handle.socket, { "display-message", "-p", "-t", handle.pane, "#{pane_pid}" })
  return result.code == 0 and vim.trim(result.stdout or "") == handle.pid
end

--- Pastes `text` into the pane (bracketed, if the REPL asked tmux for it), then presses Enter
--- `enters` times.
---@param handle replent.TmuxHandle
---@param text string Code without control characters
---@param opts { enters: integer }
---@return boolean sent
function M.send(handle, text, opts)
  if not M.alive(handle) then
    return false
  end
  local args = { "load-buffer", "-b", BUFFER, "-", ";", "paste-buffer", "-d", "-p", "-b", BUFFER, "-t", handle.pane }
  vim.list_extend(args, { ";", "send-keys", "-t", handle.pane })
  for _ = 1, opts.enters do
    args[#args + 1] = "Enter"
  end
  if tmux(handle.socket, args, text).code ~= 0 then
    tmux(handle.socket, { "delete-buffer", "-b", BUFFER })
    return false
  end
  return true
end

--- tmux panes stay visible: nothing to do.
function M.show(_) end

--- Kills the pane.
---@param handle replent.TmuxHandle
function M.close(handle)
  if M.alive(handle) then
    tmux(handle.socket, { "kill-pane", "-t", handle.pane })
  end
end

return M
