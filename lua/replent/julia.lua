--- Julia: the channel to start, among those juliaup has installed.

local M = {}

--- The channels in the output of `juliaup status`.
---@param output string
---@return string[]
function M.parse_channels(output)
  local channels = {}
  local in_table = false
  for line in output:gmatch("[^\r\n]+") do
    if line:match("Default%s+Channel") then
      in_table = true
    elseif in_table and not line:match("^%-+$") then
      local channel = line:match("^%s*%*?%s+(%S+)")
      if channel then
        channels[#channels + 1] = channel
      end
    end
  end
  return channels
end

--- The channels juliaup has installed (none without juliaup).
---@return string[]
function M.channels()
  if vim.fn.executable("juliaup") == 0 then
    return {}
  end
  local result = vim.system({ "juliaup", "status" }, { text = true }):wait()
  return result.code == 0 and M.parse_channels(result.stdout or "") or {}
end

--- Picks one of `items` (with fzf-lua if it's installed), then calls `on_choice` with it (not
--- called, or with nil, if the pick is cancelled).
---@param items string[]
---@param on_choice fun(item: string?)
local function pick(items, on_choice)
  local ok, fzf = pcall(require, "fzf-lua")
  if ok then
    fzf.fzf_exec(items, {
      prompt = "Julia channel> ",
      winopts = { title = " Julia channel ", height = 0.4, width = 0.5 },
      actions = {
        default = function(selected)
          if selected[1] then
            on_choice(selected[1])
          end
        end,
      },
    })
  else
    vim.ui.select(items, { prompt = "Julia channel: " }, on_choice)
  end
end

--- Calls `on_command` with the command that starts Julia: `command` itself with juliaup's default
--- channel, or with the channel the user picks when juliaup has several (`julia +1.11 ...`). Not
--- called, or with nil, if the pick is cancelled.
---@param command string
---@param on_command fun(command: string?)
function M.choose_command(command, on_command)
  local channels = M.channels()
  if #channels < 2 then
    on_command(command)
    return
  end
  pick(channels, function(channel)
    on_command(channel and command:gsub("^(%S+)", "%1 +" .. channel, 1) or nil)
  end)
end

return M
