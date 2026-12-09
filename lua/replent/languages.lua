--- What replent knows about each language: how to start its REPL, how code must be pasted into it,
--- and the commands it sends on its own (changing directory, sourcing a file).

---@class replent.Language
---@field name string Shown in messages
---@field command string Starts the REPL
---@field comment string Line-comment prefix
---@field bracketed_paste boolean Code is wrapped in bracketed-paste codes (terminal strategy)
---@field cd fun(dir: string): string The command that changes the REPL's directory
---@field source? fun(path: string): string The command that runs a file, echoing its code
---@field extension? string Of the temporary file `source` runs
---@field needs_source? fun(text: string): boolean Code that can't be pasted, and is sourced instead
---@field enters? fun(text: string): integer Enter presses that run pasted code
---@field dedent? boolean Code is sent without the indentation its lines share (Python: indented
---  code, from inside a function or an indented chunk, would be an IndentationError)
---@field expand_tabs? boolean Tabs are sent as spaces (MATLAB: a typed tab may complete)

local M = {}

--- A double-quoted string literal (backslashes and quotes escaped, and `extra` characters).
local function dquote(s, extra)
  local pattern = '[\\"' .. (extra or "") .. "]"
  return '"' .. s:gsub(pattern, "\\%0") .. '"'
end

--- A single-quoted string literal in which a quote is doubled (MATLAB).
local function squote_doubled(s)
  return "'" .. s:gsub("'", "''") .. "'"
end

-- R's console reads at most 4096 bytes per line, and a tab triggers readline's completion: such
-- code is sourced from a file instead.
local R_MAX_LINE = 4000

local function r_needs_source(text)
  if text:find("\t", 1, true) then
    return true
  end
  for line in text:gmatch("[^\n]+") do
    if #line > R_MAX_LINE then
      return true
    end
  end
  return false
end

-- Python's REPLs run pasted code that spans lines, or a compound statement (def, for...), only
-- after an empty line.
local PY_COMPOUND = {
  "def",
  "class",
  "if",
  "for",
  "while",
  "with",
  "try",
  "match",
  "async",
}

local function python_enters(text)
  if text:find("\n", 1, true) then
    return 2
  end
  local first = text:match("^%s*([%a_]+)")
  return vim.tbl_contains(PY_COMPOUND, first) and 2 or 1
end

---@type table<string, replent.Language>
M.builtin = {
  r = {
    name = "R",
    command = "R --no-save --quiet",
    comment = "#",
    bracketed_paste = false,
    cd = function(dir)
      return "setwd(" .. dquote(dir) .. ")"
    end,
    source = function(path)
      return "source(" .. dquote(path) .. ", echo = TRUE, max.deparse.length = Inf)"
    end,
    extension = ".R",
    needs_source = r_needs_source,
  },
  python = {
    name = "Python",
    command = "ipython --no-confirm-exit --no-banner --quiet",
    comment = "#",
    bracketed_paste = true,
    cd = function(dir)
      return "import os; os.chdir(" .. dquote(dir) .. ")"
    end,
    enters = python_enters,
    dedent = true,
  },
  julia = {
    name = "Julia",
    command = "julia",
    comment = "#",
    bracketed_paste = true,
    cd = function(dir)
      return "cd(" .. dquote(dir, "$") .. ")"
    end,
  },
  matlab = {
    name = "MATLAB",
    command = "matlab -nodesktop -nosplash",
    comment = "%",
    bracketed_paste = false,
    cd = function(dir)
      return "cd(" .. squote_doubled(dir) .. ")"
    end,
    expand_tabs = true,
  },
}

--- The language `lang`, with the user's overrides; nil if replent doesn't know it.
---@param lang string
---@return replent.Language?
function M.get(lang)
  local spec = M.builtin[lang]
  if not spec then
    return nil
  end
  local overrides = require("replent.config").options.languages[lang]
  if overrides then
    spec = vim.tbl_extend("force", spec, overrides)
  end
  return spec
end

--- How many Enter presses run `text` once pasted.
---@param spec replent.Language
---@param text string
---@return integer
function M.enters(spec, text)
  return spec.enters and spec.enters(text) or 1
end

return M
