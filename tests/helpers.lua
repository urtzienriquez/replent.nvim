-- Shared scaffolding for the specs.

local api = vim.api

local M = {}

--- A new buffer with `lines`, of `filetype`, made current (in the only window).
---@param filetype string
---@param lines string[]
---@return integer
function M.buffer(filetype, lines)
  local buf = api.nvim_create_buf(true, false)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  api.nvim_set_current_buf(buf)
  vim.bo[buf].filetype = filetype
  vim.bo[buf].modified = false
  return buf
end

--- Moves the cursor to line `row`.
function M.cursor(row, col)
  api.nvim_win_set_cursor(0, { row, col or 0 })
end

--- The cursor's line.
function M.row()
  return api.nvim_win_get_cursor(0)[1]
end

--- A REPL command that records the bytes typed into it (the terminal in raw mode: as sent) in
--- `path`, after showing a prompt (`delay` seconds after it starts, if given).
---@param path string
---@param delay? number
---@return string
function M.recorder(path, delay)
  local wait = delay and ("sleep %s; "):format(delay) or ""
  return ("sh -c '%sstty raw -echo; printf \"> \"; exec cat > %s'"):format(wait, vim.fn.shellescape(path))
end

--- What the recorder at `path` received, once nothing more arrives.
---@param path string
---@return string
function M.recorded(path)
  local last, stable = -1, 0
  vim.wait(3000, function()
    local stat = vim.uv.fs_stat(path)
    local size = stat and stat.size or -1
    stable = size == last and size >= 0 and stable + 1 or 0
    last = size
    return stable >= 3
  end, 30)
  local f = io.open(path, "rb")
  if not f then
    return ""
  end
  local data = f:read("*a")
  f:close()
  return data
end

--- Collects the messages vim.notify shows while `fn` runs.
---@param fn fun()
---@return string[]
function M.notifications(fn)
  local messages, notify = {}, vim.notify
  vim.notify = function(msg)
    messages[#messages + 1] = msg
  end
  local ok, err = pcall(fn)
  vim.notify = notify
  assert(ok, err)
  return messages
end

--- Stops every REPL, and leaves one window and one empty buffer.
function M.reset()
  for lang in pairs(require("replent.languages").builtin) do
    require("replent.repl").close(lang)
  end
  vim.cmd("silent! only!")
  vim.cmd("enew!")
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if buf ~= api.nvim_get_current_buf() then
      pcall(api.nvim_buf_delete, buf, { force = true })
    end
  end
  require("replent").setup({})
end

--- Whether tree-sitter can parse `lang`.
function M.has_parser(lang)
  local ok, added = pcall(vim.treesitter.language.add, lang)
  return ok and added == true
end

return M
