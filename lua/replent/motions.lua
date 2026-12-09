--- The filetype's own `]]` and `[[` (its ftplugin's buffer mappings, such as Python's), kept before
--- `on_attach` maps these keys, so that next_chunk() and prev_chunk() can still do them outside
--- documents. Each is copied, as it was, to a `<Plug>` mapping of the buffer.

local M = {}

local KEYS = { "]]", "[[" }

--- Per buffer, the mappings of `]]` and `[[` that `on_attach` left (not the filetype's own).
---@type table<integer, table<string, table>>
local attached = {}

--- The `<Plug>` mapping that keeps the filetype's `lhs`.
---@param lhs "]]"|"[["
---@return string
function M.plug(lhs)
  return ("<Plug>(replent-default-%s)"):format(lhs == "]]" and "next" or "prev")
end

--- Whether two mappings (as maparg() gives them) do the same.
local function same(a, b)
  return a.callback == b.callback and a.rhs == b.rhs and a.sid == b.sid
end

--- Keeps the current buffer mappings of `]]` and `[[` in `buf` (if any, and not those `on_attach`
--- made: see M.attached) as `<Plug>` mappings. Call before `on_attach`.
---@param buf integer
function M.keep(buf)
  vim.api.nvim_buf_call(buf, function()
    for _, lhs in ipairs(KEYS) do
      local map = vim.fn.maparg(lhs, "n", false, true)
      local own = attached[buf] and attached[buf][lhs]
      if not (own and map.buffer == 1 and same(map, own)) then
        local plug = M.plug(lhs)
        pcall(vim.keymap.del, "n", plug, { buffer = buf })
        if map.buffer == 1 then
          map.lhs, map.lhsraw, map.lhsrawalt = plug, vim.keycode(plug), nil
          vim.fn.mapset("n", false, map)
        end
      end
    end
  end)
end

--- Notes the mappings of `]]` and `[[` that `on_attach` left in `buf`. Call after `on_attach`.
---@param buf integer
function M.attached(buf)
  vim.api.nvim_buf_call(buf, function()
    attached[buf] = {}
    for _, lhs in ipairs(KEYS) do
      local map = vim.fn.maparg(lhs, "n", false, true)
      attached[buf][lhs] = map.buffer == 1 and map or nil
    end
  end)
end

return M
