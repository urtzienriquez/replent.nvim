---@class replent.WindowConfig
---@field width number Columns of a vertical REPL split, or a fraction (<1) of the window (0: always split horizontally)
---@field min_editor_width integer Columns left to the editor before a vertical split is used
---@field height integer Rows of a horizontal REPL split (0: an equal split)
---@field position "right"|"left"|"below"|"above"
---@field listed boolean Whether the REPL buffer shows in `:ls`
---@field name string The REPL buffer's name: `%s` is the language's ("R", "Python"...)
---@field options table<string, any> Window-local options of the REPL window

---@class replent.TmuxConfig
---@field position "right"|"left"|"below"|"above"
---@field size? string|integer Size of the new pane (`tmux split-window -l`), e.g. 80 or "40%"

---@class replent.LanguageConfig
---@field command? string Command that starts the REPL
---@field bracketed_paste? boolean Wrap sent code in bracketed-paste codes (terminal strategy)

---@class replent.Config
---@field strategy "terminal"|"tmux"
---@field filetypes string[] Filetypes in which `on_attach` runs
---@field on_attach? fun(buf: integer, lang: string) Called for every buffer replent handles
---@field languages table<string, replent.LanguageConfig> Overrides of the built-in languages
---@field terminal replent.WindowConfig
---@field tmux replent.TmuxConfig

local M = {}

---@type replent.Config
M.defaults = {
  strategy = "terminal",
  filetypes = { "r", "python", "julia", "matlab", "rmd", "quarto", "rnoweb", "jnoweb" },
  on_attach = nil,
  languages = {},
  terminal = {
    width = 0.5,
    min_editor_width = 80,
    height = 15,
    position = "right",
    listed = true,
    name = "repl://%s",
    -- (a fixed height: resizing the editor resizes the code, not a horizontal REPL; a vertical one
    -- stays as wide as the code, through <C-w>=)
    options = { winfixheight = true },
  },
  tmux = {
    position = "right",
    size = nil,
  },
}

---@type replent.Config
M.options = vim.deepcopy(M.defaults)

local STRATEGIES = { terminal = true, tmux = true }
local POSITIONS = { right = true, left = true, below = true, above = true }

---@param opts? table
function M.setup(opts)
  local merged = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts or {})
  -- (lists replace the defaults instead of being merged into them)
  if opts and opts.filetypes then
    merged.filetypes = opts.filetypes
  end
  vim.validate("strategy", merged.strategy, function(s)
    return STRATEGIES[s] ~= nil
  end, '"terminal" or "tmux"')
  vim.validate("on_attach", merged.on_attach, "function", true)
  vim.validate("filetypes", merged.filetypes, "table")
  vim.validate("languages", merged.languages, "table")
  vim.validate("terminal.name", merged.terminal.name, "string")
  for _, section in ipairs({ "terminal", "tmux" }) do
    vim.validate(section .. ".position", merged[section].position, function(p)
      return POSITIONS[p] ~= nil
    end, '"right", "left", "below" or "above"')
  end
  M.options = merged
end

return M
