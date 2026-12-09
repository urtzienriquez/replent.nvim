local julia = require("replent.julia")
local h = require("tests.helpers")

describe("julia", function()
  local channels, select

  before_each(function()
    channels, select = julia.channels, vim.ui.select
    package.loaded["fzf-lua"] = false -- (vim.ui.select, here)
  end)

  after_each(function()
    julia.channels, vim.ui.select = channels, select
    package.loaded["fzf-lua"] = nil
    h.reset()
  end)

  it("reads the channels in juliaup's status", function()
    local status = table.concat({
      " Default  Channel  Version                 Update",
      "-----------------------------------------------------------",
      "       *  1.11     1.11.9+0.x64.linux.gnu",
      "          release  1.13.3+0.x64.linux.gnu  Update to 1.13.4 available",
      "",
    }, "\n")
    assert.same({ "1.11", "release" }, julia.parse_channels(status))
    assert.same({}, julia.parse_channels(""))
  end)

  it("starts Julia as configured with fewer than two channels", function()
    julia.channels = function()
      return { "release" }
    end
    local got
    julia.choose_command("julia --project", function(c)
      got = c
    end)
    assert.equal("julia --project", got)
  end)

  it("asks for the channel with several, and puts it after the program", function()
    julia.channels = function()
      return { "1.11", "release" }
    end
    vim.ui.select = function(items, _, on_choice)
      on_choice(items[2])
    end
    local got
    julia.choose_command("julia --project", function(c)
      got = c
    end)
    assert.equal("julia +release --project", got)
  end)
end)
