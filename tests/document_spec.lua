local document = require("replent.document")
local h = require("tests.helpers")

describe("document", function()
  after_each(h.reset)

  describe("fenced chunks (R Markdown, Quarto)", function()
    local lines = {
      "---", -- 1
      "title: x", -- 2
      "---", -- 3
      "Prose.", -- 4
      "```{r setup, echo = FALSE}", -- 5
      "x <- 1", -- 6
      "", -- 7
      "y <- 2", -- 8
      "```", -- 9
      "```python", -- 10 (plain code, not a chunk)
      "z = 3", -- 11
      "```", -- 12
      "```{Python}", -- 13
      "w = 4", -- 14
    }

    it("finds the chunk around a line, its header included", function()
      local buf = h.buffer("rmd", lines)
      local chunk = assert(document.chunk_at(buf, 7))
      assert.same({ header = 5, first = 6, last = 8, close = 9, lang = "r" }, chunk)
      assert.same(chunk, document.chunk_at(buf, 5))
    end)

    it("finds none on prose, YAML, closing fences and plain code blocks", function()
      local buf = h.buffer("rmd", lines)
      for _, row in ipairs({ 1, 2, 4, 9, 10, 11, 12 }) do
        assert.is_nil(document.chunk_at(buf, row), "row " .. row)
      end
    end)

    it("takes an unclosed chunk to the end of the buffer, and lowercases its language", function()
      local buf = h.buffer("quarto", lines)
      assert.same({ header = 13, first = 14, last = 14, lang = "python" }, document.chunk_at(buf, 14))
    end)

    it("finds the next and previous chunk headers", function()
      local buf = h.buffer("rmd", lines)
      assert.equal(5, document.next_header(buf, 1))
      assert.equal(13, document.next_header(buf, 6))
      assert.is_nil(document.next_header(buf, 13))
      assert.equal(5, document.next_header(buf, 13, true))
      assert.is_nil(document.next_header(buf, 5, true))
    end)

    it("knows the language at a line, and the document's", function()
      local buf = h.buffer("quarto", lines)
      assert.equal("python", document.language(buf, 14))
      assert.equal("r", document.language(buf, 6))
      assert.equal("r", document.language(buf, 4)) -- (Quarto: its first supported chunk's)
      local rmd = h.buffer("rmd", { "Prose." })
      assert.equal("r", document.language(rmd, 1))
      local prose = h.buffer("quarto", { "Prose.", "```{bash}", "ls", "```" })
      assert.is_nil(document.language(prose, 1))
    end)

    it("keeps only the code of a language among lines", function()
      local buf = h.buffer("quarto", lines)
      assert.same({ "x <- 1", "", "y <- 2" }, document.code_lines(buf, 1, 14, "r"))
      assert.same({ "", "y <- 2" }, document.code_lines(buf, 7, 14, "r"))
      assert.same({ "w = 4" }, document.code_lines(buf, 1, 14, "python"))
    end)

    it("reads chunks beyond a batch of lines", function()
      local big = { "```{r}" }
      for i = 1, 1000 do
        big[#big + 1] = "x" .. i .. " <- " .. i
      end
      big[#big + 1] = "```"
      local buf = h.buffer("rmd", big)
      assert.same({ header = 1, first = 2, last = 1001, close = 1002, lang = "r" }, document.chunk_at(buf, 600))
    end)
  end)

  describe("noweb chunks (Rnoweb, jnoweb)", function()
    local lines = {
      "\\documentclass{article}", -- 1
      "<<a>>=", -- 2
      "x <- 1", -- 3
      "@", -- 4
      "Text.", -- 5
      "<<b, echo=FALSE>>=", -- 6
      "y <- 2", -- 7
      "<<c>>=", -- 8 (starts right after b: b has no @)
      "z <- 3", -- 9
      "@ more text", -- 10
    }

    it("finds chunks, ended by @ or by the next header", function()
      local buf = h.buffer("rnoweb", lines)
      assert.same({ header = 2, first = 3, last = 3, close = 4, lang = "r" }, document.chunk_at(buf, 3))
      assert.same({ header = 6, first = 7, last = 7, lang = "r" }, document.chunk_at(buf, 7))
      assert.same({ header = 8, first = 9, last = 9, close = 10, lang = "r" }, document.chunk_at(buf, 9))
      for _, row in ipairs({ 1, 4, 5, 10 }) do
        assert.is_nil(document.chunk_at(buf, row), "row " .. row)
      end
    end)

    it("gives jnoweb chunks to Julia", function()
      local buf = h.buffer("jnoweb", lines)
      assert.equal("julia", document.chunk_at(buf, 3).lang)
      assert.equal("julia", document.language(buf, 5))
    end)
  end)

  it("gives a code file its filetype's language, if supported", function()
    assert.equal("python", document.language(h.buffer("python", { "x = 1" }), 1))
    assert.is_nil(document.language(h.buffer("lua", { "x = 1" }), 1))
    assert.is_false(document.is_document(h.buffer("r", {})))
    assert.is_nil(document.chunk_at(h.buffer("r", { "x" }), 1))
  end)

  it("tells lines without code", function()
    assert.is_true(document.is_blank("   ", "#"))
    assert.is_true(document.is_blank("  # note", "#"))
    assert.is_true(document.is_blank("% note", "%"))
    assert.is_false(document.is_blank("x <- 1 # note", "#"))
  end)
end)
