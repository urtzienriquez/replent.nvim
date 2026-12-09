local api = vim.api
local h = require("tests.helpers")
local replent = require("replent")
local repl = require("replent.repl")

describe("replent API", function()
  local sent ---@type { lang: string, text: string }[]
  local real_send, real_running

  before_each(function()
    sent = {}
    real_send, real_running = repl.send, repl.is_running
    repl.send = function(lang, text)
      sent[#sent + 1] = { lang = lang, text = text }
      return true
    end
  end)

  after_each(function()
    repl.send, repl.is_running = real_send, real_running
    h.reset()
  end)

  --- Presses send_block from `row` `times` times: the rows the cursor went through.
  local function walk(row, times)
    h.cursor(row)
    local rows = {}
    for _ = 1, times do
      replent.send_block()
      rows[#rows + 1] = h.row()
    end
    return rows
  end

  describe("send_block", function()
    if not h.has_parser("r") then
      pending("(no r parser)")
      return
    end

    it("sends statement after statement, skipping comments and blank lines", function()
      h.buffer("r", { "# note", "f <- function() {", "  1", "}", "", "x <- f()", "y <- 2" })
      assert.same({ 2, 6, 7, 7 }, walk(1, 4))
      assert.same(
        { "f <- function() {\n  1\n}", "x <- f()", "y <- 2" },
        vim.tbl_map(function(s)
          return s.text
        end, sent)
      )
    end)

    it("doesn't move the cursor when nothing was sent", function()
      h.buffer("r", { "x <- 1", "y <- 2" })
      repl.send = function()
        return false
      end
      assert.same({ 1 }, walk(1, 1))
    end)

    it("in a document: chunk by chunk from their headers, statement by statement inside", function()
      h.buffer("rmd", {
        "Prose.", -- 1
        "```{r}", -- 2
        "x <- 1", -- 3
        "y <- 2", -- 4
        "```", -- 5
        "More prose.", -- 6
        "```{bash}", -- 7
        "ls", -- 8
        "```", -- 9
        "```{python}", -- 10
        "z = 3", -- 11
        "```", -- 12
        "End.", -- 13
      })
      assert.same({ 2, 7, 10, 13 }, walk(1, 4)) -- (the bash chunk: skipped)
      assert.same({ { lang = "r", text = "x <- 1\ny <- 2" }, { lang = "python", text = "z = 3" } }, sent)

      sent = {}
      assert.same({ 4, 6, 7, 10 }, walk(3, 4))
      assert.same({ { lang = "r", text = "x <- 1" }, { lang = "r", text = "y <- 2" } }, sent)

      sent = {}
      walk(2, 1)
      assert.same({ { lang = "r", text = "x <- 1\ny <- 2" } }, sent)
    end)

    it("in a document: skips empty chunks", function()
      h.buffer("rmd", { "```{r}", "", "```", "```{r}", "x <- 1", "```" })
      assert.same({ 4 }, walk(1, 1))
      assert.same({}, sent)
    end)

    it("in Rnoweb: never past the chunk", function()
      h.buffer("rnoweb", { "<<a>>=", "f <- function() {", "  1", "}", "@", "Text." })
      assert.same({ 6 }, walk(2, 1))
      assert.same({ { lang = "r", text = "f <- function() {\n  1\n}" } }, sent)
    end)
  end)

  describe("send_selection", function()
    it("sends the characters selected", function()
      h.buffer("r", { "x <- mean(1:10)" })
      h.cursor(1, 5)
      vim.cmd("normal! vt)")
      replent.send_selection()
      assert.same({ { lang = "r", text = "mean(1:10" } }, sent)
      assert.equal("n", api.nvim_get_mode().mode)
    end)

    it("sends whole lines, in a document only the code, and moves below them", function()
      h.buffer("rmd", { "```{r}", "x <- 1", "```", "Prose.", "```{r}", "y <- 2", "```", "End." })
      h.cursor(1)
      vim.cmd("normal! V6j")
      replent.send_selection()
      assert.same({ { lang = "r", text = "x <- 1\ny <- 2" } }, sent)
      assert.equal(8, h.row())
    end)
  end)

  describe("send_buffer", function()
    it("sources a saved R file itself", function()
      local path = vim.fn.tempname() .. ".R"
      vim.fn.writefile({ "x <- 1" }, path)
      vim.cmd.edit(path)
      replent.send_buffer()
      assert.same({ ("source(%q, echo = TRUE, max.deparse.length = Inf)"):format(path) }, { sent[1].text })
    end)

    it("sources a copy of a modified R buffer, and of a document's code", function()
      h.buffer("rmd", { "```{r}", "x <- 1", "```", "Prose.", "```{r}", "y <- 2", "```" })
      replent.send_buffer()
      local copy = sent[1].text:match('^source%("([^"]+)"')
      assert.same({ "x <- 1", "y <- 2" }, vim.fn.readfile(copy))
    end)

    it("pastes the whole buffer in other languages", function()
      h.buffer("python", { "x = 1", "y = 2" })
      replent.send_buffer()
      assert.same({ { lang = "python", text = "x = 1\ny = 2" } }, sent)
    end)
  end)

  it("cd: the REPL goes to the file's folder", function()
    local dir = vim.fn.tempname()
    vim.fn.mkdir(dir, "p")
    vim.cmd.edit(dir .. "/a.jl")
    h.notifications(replent.cd)
    assert.same({ { lang = "julia", text = ('cd("%s")'):format(dir) } }, sent)
  end)

  it("next_chunk / prev_chunk: to the first line of the next or previous chunk", function()
    h.buffer("quarto", { "```{r}", "1", "```", "```{r}", "2", "```", "```{r}", "3", "```" })
    h.cursor(1)
    replent.next_chunk()
    assert.equal(5, h.row())
    replent.next_chunk()
    assert.equal(8, h.row())
    replent.next_chunk()
    assert.equal(8, h.row())
    replent.prev_chunk()
    assert.equal(5, h.row())
    replent.prev_chunk()
    assert.equal(2, h.row())
  end)

  it("send: to the REPL of the language at the cursor, or of the one given", function()
    h.buffer("rmd", { "```{python}", "x = 1", "```" })
    h.cursor(2)
    replent.send({ "a", "b" })
    replent.send("c", "julia")
    assert.same({ { lang = "python", text = "a\nb" }, { lang = "julia", text = "c" } }, sent)
  end)

  it("says so in a buffer without a supported language", function()
    h.buffer("lua", { "x = 1" })
    local messages = h.notifications(function()
      replent.send_block()
      replent.start()
    end)
    assert.equal(2, #messages)
    assert.same({}, sent)
  end)
end)
