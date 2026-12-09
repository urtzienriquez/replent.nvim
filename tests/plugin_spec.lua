local h = require("tests.helpers")

describe("plugin", function()
  after_each(h.reset)

  it("calls on_attach for supported buffers only, with their language", function()
    local attached = {}
    require("replent").setup({
      on_attach = function(buf, lang)
        attached[#attached + 1] = { buf, lang }
      end,
    })
    local r = h.buffer("r", { "x <- 1" })
    h.buffer("lua", { "x = 1" })
    h.buffer("quarto", { "Prose only." })
    local qmd = h.buffer("quarto", { "```{julia}", "x = 1", "```" })
    assert.same({ { r, "r" }, { qmd, "julia" } }, attached)
  end)

  it("respects the filetypes option", function()
    local attached = 0
    require("replent").setup({
      filetypes = { "python" },
      on_attach = function()
        attached = attached + 1
      end,
    })
    h.buffer("r", { "x <- 1" })
    h.buffer("python", { "x = 1" })
    assert.equal(1, attached)
  end)

  it("completes :Replent's subcommands and languages", function()
    assert.same({ "buffer" }, vim.fn.getcompletion("Replent b", "cmdline"))
    assert.same({ "start" }, vim.fn.getcompletion("Replent st", "cmdline"))
    assert.same({ "julia" }, vim.fn.getcompletion("Replent start j", "cmdline"))
  end)

  it("sends a range with :Replent send", function()
    local repl = require("replent.repl")
    local send, got = repl.send, nil
    repl.send = function(lang, text)
      got = { lang, text }
      return true
    end
    h.buffer("r", { "a", "b", "c" })
    vim.cmd("2,3Replent send")
    repl.send = send
    assert.same({ "r", "b\nc" }, got)
  end)

  it("reports an unknown subcommand", function()
    local messages = h.notifications(function()
      vim.cmd("Replent nope")
    end)
    assert.truthy(messages[1]:find("unknown subcommand nope", 1, true))
  end)
end)
