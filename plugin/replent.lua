-- replent.nvim: only the :Replent command and a FileType autocommand are defined here; everything
-- else loads on first use. No keymaps are set: see :help replent-keymaps.

if vim.g.loaded_replent then
  return
end
vim.g.loaded_replent = true

-- subcommand -> what it does (with the command's options, and its argument)
local SUBCOMMANDS = {
  start = function(_, arg)
    require("replent").start(arg)
  end,
  close = function(_, arg)
    require("replent").close(arg)
  end,
  send = function(o)
    if o.range > 0 then
      require("replent").send_lines(o.line1, o.line2)
    else
      require("replent").send_block()
    end
  end,
  buffer = function()
    require("replent").send_buffer()
  end,
  cd = function()
    require("replent").cd()
  end,
}

local function matching(items, lead)
  local out = vim.tbl_filter(function(item)
    return vim.startswith(item, lead)
  end, items)
  table.sort(out)
  return out
end

vim.api.nvim_create_user_command("Replent", function(o)
  local sub, arg = o.args:match("^%s*(%S*)%s*(%S*)")
  local run = SUBCOMMANDS[sub]
  if not run then
    vim.notify("replent: unknown subcommand " .. sub .. " (start, close, send, buffer, cd)", vim.log.levels.ERROR)
    return
  end
  run(o, arg ~= "" and arg or nil)
end, {
  nargs = "+",
  range = true,
  desc = "REPL: start [lang], close [lang], send (the range, or the code at the cursor), buffer, cd",
  complete = function(lead, line)
    local words = vim.split(line:sub(1, #line - #lead), "%s+", { trimempty = true })
    if #words == 1 then
      return matching(vim.tbl_keys(SUBCOMMANDS), lead)
    elseif #words == 2 and (words[2] == "start" or words[2] == "close") then
      return matching(vim.tbl_keys(require("replent.languages").builtin), lead)
    end
    return {}
  end,
})

--- Calls the user's on_attach for `buf` if replent handles it: its filetype is one of `filetypes`,
--- and its code is in a language replent supports.
---@param buf integer
local function attach(buf)
  local config = require("replent.config").options
  if not config.on_attach or not vim.tbl_contains(config.filetypes, vim.bo[buf].filetype) then
    return
  end
  local lang = require("replent.document").language(buf)
  if lang then
    vim.b[buf].replent_attached = true
    -- (the ftplugin's ]] and [[, that next_chunk() does outside documents if on_attach maps them)
    local motions = require("replent.motions")
    motions.keep(buf)
    config.on_attach(buf, lang)
    motions.attached(buf)
  end
end

vim.api.nvim_create_autocmd("FileType", {
  group = vim.api.nvim_create_augroup("replent", { clear = true }),
  callback = function(ev)
    attach(ev.buf)
  end,
})

-- (buffers already open when replent is loaded late: once setup() has run)
vim.schedule(function()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].filetype ~= "" and not vim.b[buf].replent_attached then
      attach(buf)
    end
  end
end)
