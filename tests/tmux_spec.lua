-- The tmux strategy, on a tmux server of its own (its socket in a temporary directory): only with
-- REPLENT_TEST_TMUX=1 and tmux installed.

local h = require("tests.helpers")

local function tmux(socket, ...)
  return vim.system({ "tmux", "-S", socket, ... }, { text = true }):wait()
end

local enabled = vim.env.REPLENT_TEST_TMUX == "1" and vim.fn.executable("tmux") == 1

describe("tmux strategy", function()
  if not enabled then
    pending("(set REPLENT_TEST_TMUX=1)")
    return
  end

  local socket, env

  before_each(function()
    socket = vim.fn.tempname()
    tmux(socket, "new-session", "-d", "-s", "t", "-x", "200", "-y", "50", "sleep 600")
    env = { TMUX = vim.env.TMUX, TMUX_PANE = vim.env.TMUX_PANE }
    vim.env.TMUX = socket .. ",1,0"
    vim.env.TMUX_PANE = vim.trim(tmux(socket, "display-message", "-p", "-t", "t", "#{pane_id}").stdout)
  end)

  after_each(function()
    h.reset()
    tmux(socket, "kill-server")
    vim.env.TMUX, vim.env.TMUX_PANE = env.TMUX, env.TMUX_PANE
  end)

  local function panes()
    return vim.split(vim.trim(tmux(socket, "list-panes", "-a", "-F", "#{pane_id}").stdout), "\n")
  end

  it("starts the REPL in a pane beside Neovim's and sends code to it only", function()
    local record = vim.fn.tempname()
    require("replent").setup({ strategy = "tmux", languages = { r = { command = h.recorder(record) } } })
    local repl = require("replent.repl")
    repl.start("r")
    assert.equal(2, #panes())
    vim.wait(300)
    assert.is_true(repl.send("r", "x <- 1\ny <- 2"))
    assert.equal("x <- 1\ry <- 2\r", h.recorded(record))
  end)

  it("sends nothing once the pane is gone, even to a pane made after it", function()
    require("replent").setup({ strategy = "tmux", languages = { r = { command = "cat" } } })
    local repl = require("replent.repl")
    repl.start("r")
    local pane = panes()[2]
    tmux(socket, "kill-pane", "-t", pane)
    tmux(socket, "split-window", "-d", "-t", vim.env.TMUX_PANE, "cat")
    h.notifications(function()
      assert.is_false(repl.send("r", "STRAY"))
    end)
    vim.wait(200)
    for _, id in ipairs(panes()) do
      assert.is_nil(tmux(socket, "capture-pane", "-p", "-t", id).stdout:find("STRAY"))
    end
    assert.equal("", tmux(socket, "list-buffers").stdout)
  end)

  it("kills the pane on close", function()
    require("replent").setup({ strategy = "tmux", languages = { r = { command = "cat" } } })
    local repl = require("replent.repl")
    repl.start("r")
    repl.close("r")
    assert.equal(1, #panes())
  end)
end)
