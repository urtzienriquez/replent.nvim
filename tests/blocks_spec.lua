local blocks = require("replent.blocks")
local h = require("tests.helpers")

--- The lines blocks.range gives for each row of a buffer of `ft` holding `lines`.
local function ranges(ft, lines, rows)
  local buf = h.buffer(ft, lines)
  local out = {}
  for _, row in ipairs(rows) do
    local s, e = blocks.range(buf, ft, 1, #lines, row)
    out[#out + 1] = s and { s, e } or false
  end
  return out
end

local function with_parser(lang, name, fn)
  if h.has_parser(lang) then
    it(name, fn)
  else
    pending(name .. " (no " .. lang .. " parser)")
  end
end

describe("blocks", function()
  after_each(h.reset)

  with_parser("r", "R: whole statements, statements sharing a line, comments", function()
    local lines = {
      "# note", -- 1
      "f <- function(x) {", -- 2
      "  y <- x + 1", -- 3
      "", -- 4
      "  y", -- 5
      "}", -- 6
      "z <- c(1,", -- 7
      "       2) |>", -- 8
      "  sum()", -- 9
      "a <- 1; b <- 2", -- 10
      "if (a) {", -- 11
      "  b", -- 12
      "} else {", -- 13
      "  a", -- 14
      "}", -- 15
    }
    assert.same(
      { false, { 2, 6 }, { 2, 6 }, { 2, 6 }, { 7, 9 }, { 7, 9 }, { 10, 10 }, { 11, 15 }, { 11, 15 } },
      ranges("r", lines, { 1, 2, 3, 6, 7, 9, 10, 11, 13 })
    )
  end)

  with_parser("r", "R: the line alone on a syntax error", function()
    assert.same({ { 2, 2 }, { 1, 1 } }, ranges("r", { "x <- 1", "y <- (2 +", "z <- 3" }, { 2, 1 }))
  end)

  with_parser("python", "Python: decorated definitions, multi-line calls, compound statements", function()
    local lines = {
      "import os", -- 1
      "@dec", -- 2
      "def f(x):", -- 3
      "    if x:", -- 4
      "        return 1", -- 5
      "", -- 6
      "    return 0", -- 7
      "total = sum([1,", -- 8
      "             2])", -- 9
      "for i in range(2): print(i)", -- 10
    }
    assert.same(
      { { 1, 1 }, { 2, 7 }, { 2, 7 }, { 2, 7 }, { 8, 9 }, { 8, 9 }, { 10, 10 } },
      ranges("python", lines, { 1, 2, 3, 5, 8, 9, 10 })
    )
  end)

  with_parser("julia", "Julia: blocks, one-line blocks, multi-line literals", function()
    local lines = {
      "function f(x)", -- 1
      "    if x", -- 2
      "        return 1", -- 3
      "    end", -- 4
      "    0", -- 5
      "end", -- 6
      "for i in 1:2 println(i) end", -- 7
      "v = [1,", -- 8
      "     2]", -- 9
    }
    assert.same({ { 1, 6 }, { 1, 6 }, { 1, 6 }, { 7, 7 }, { 8, 9 } }, ranges("julia", lines, { 1, 3, 6, 7, 9 }))
  end)

  with_parser("julia", "Julia: a docstring goes with the statement on the line below it", function()
    local lines = {
      '"""', -- 1
      "    f(x)", -- 2
      '"""', -- 3
      "function f(x)", -- 4
      "    2x", -- 5
      "end", -- 6
      '"g" g(x) = x', -- 7 (not on the line above)
      '"just a string"', -- 8
      "", -- 9
      "h(x) = x", -- 10
      '"doc"', -- 11
      "const K = 1", -- 12
    }
    assert.same(
      { { 1, 6 }, { 1, 6 }, { 1, 6 }, { 8, 8 }, { 10, 10 }, { 11, 12 }, { 11, 12 } },
      ranges("julia", lines, { 1, 2, 4, 8, 10, 11, 12 })
    )
  end)

  with_parser("r", "R: a line of a multi-line string is code, even if it starts with #", function()
    assert.same({ { 1, 3 }, false }, ranges("r", { "s <- 'a", "# b", "c'", "# note" }, { 2, 4 }))
  end)

  with_parser("python", "Python: an indented chunk's code", function()
    local buf =
      h.buffer("quarto", { "1. Item", "    ```{python}", "    def g():", "        return 5", "    g()", "    ```" })
    assert.same({ 3, 4 }, { blocks.range(buf, "python", 3, 5, 4) })
    assert.same({ 5, 5 }, { blocks.range(buf, "python", 3, 5, 5) })
  end)

  with_parser("julia", "next_code skips blank lines and whole block comments", function()
    local buf = h.buffer("julia", { "x = 1", "", "#= a", "b", "=#", "# c", "y = 2" })
    assert.equal(7, blocks.next_code(buf, "julia", 1, 7, 2))
    assert.equal(7, blocks.next_code(buf, "julia", 1, 7, 4))
    assert.is_nil(blocks.next_code(buf, "julia", 1, 6, 2))
  end)

  with_parser("r", "R in a chunk: parses the chunk alone, at its place in the buffer", function()
    local buf = h.buffer("rmd", { "Prose (x <- 1", "```{r}", "f <- function() {", "  1", "}", "```" })
    assert.same({ 3, 5 }, { blocks.range(buf, "r", 3, 5, 4) })
  end)

  it("sends the line alone without a parser (and says so once)", function()
    local buf = h.buffer("r", { "x <- 1" })
    local notified = h.notifications(function()
      local add = vim.treesitter.language.add
      vim.treesitter.language.add = function()
        error("no parser")
      end
      assert.same({ 1, 1 }, { blocks.range(buf, "nolang", 1, 1, 1) })
      assert.same({ 1, 1 }, { blocks.range(buf, "nolang", 1, 1, 1) })
      vim.treesitter.language.add = add
    end)
    assert.equal(1, #notified)
  end)

  it("sends the line alone when the parser just isn't installed (add() returns nil, no error)", function()
    local buf = h.buffer("r", { "x <- 1", "", "y <- 2" })
    local notified = h.notifications(function()
      assert.same({ 1, 1 }, { blocks.range(buf, "uninstalledlang", 1, 3, 1) })
      assert.equal(3, blocks.next_code(buf, "uninstalledlang", 1, 3, 2))
    end)
    assert.equal(1, #notified)
  end)
end)
