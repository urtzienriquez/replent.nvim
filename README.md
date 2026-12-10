# replent.nvim

[![Tests](https://github.com/urtzienriquez/replent.nvim/actions/workflows/test.yml/badge.svg)](https://github.com/urtzienriquez/replent.nvim/actions/workflows/test.yml)

> Send code from Neovim to an **R, Python, Julia or MATLAB** REPL, in a Neovim terminal or a tmux
> pane.

Contributions are very welcome! See [Contributing](#contributing).

---

## Features

- **Whole statements, found with tree-sitter.** Sending from a line sends the top-level statement(s)
  it's part of (a function definition, a loop, a pipeline over several lines, `x <- 1; y <- 2`;
  in Julia, with its docstring), and the cursor moves on to the next code. Blank lines and comments
  (block comments too) are skipped; after the last statement, pressing again sends nothing.
- **Literate documents**: R Markdown, Quarto, Rnoweb and jnoweb. On a chunk's header, the whole
  chunk is sent and the cursor goes to the next chunk; inside a chunk, statement by statement
  (never past the chunk); on the text around chunks, the cursor moves to the next chunk. Each chunk
  goes to the REPL of its language (a Quarto file can mix R and Python), without the chunk's
  indentation (a chunk in a list item).
- **Code goes to its REPL and nowhere else.** Each language has one REPL, the one replent started:
  a terminal job, or a tmux pane (by its id and process id), checked to still run right before
  every send. If it's gone, nothing is sent, and you're told.
- **Pasted as each REPL needs it.** Bracketed paste for Python and Julia (blank lines inside a
  function, no auto-indentation), once the REPL shows its prompt; the Enter presses that run it;
  control characters removed. Python code without the indentation its lines share (code selected
  inside a function). R code that its console can't take as typed (tabs, lines over 4000 bytes) is
  sourced from a file; MATLAB's tabs are typed as spaces.
- **The REPL's directory**: set to the file's folder (`setwd()`, `os.chdir()`, `cd()`).
- **Julia channels**: with several juliaup channels installed, you pick the one to start.
- **No keymaps are set.** You map what you want, in `on_attach`. Nothing loads until it's used.

---

## Requirements

| Requirement | Notes |
|---|---|
| Neovim ≥ 0.11 | |
| Tree-sitter parsers of your languages | `r`, `python`, `julia`, `matlab` (e.g. from nvim-treesitter). Without one, code is sent line by line |
| tmux | Only for the `tmux` strategy |
| [juliaup](https://github.com/JuliaLang/juliaup) | Optional: to pick a Julia channel |
| [fzf-lua](https://github.com/ibhagwan/fzf-lua) | Optional: the channel picker (else `vim.ui.select`) |

---

## Installation

```lua
vim.pack.add({ "https://github.com/urtzienriquez/replent.nvim" })
```

or with lazy.nvim: `{ "urtzienriquez/replent.nvim" }`.

## Setup

`setup()` is optional: without it, replent works through `:Replent` and its Lua API. To map keys
in the buffers replent handles, give it an `on_attach`:

```lua
local replent = require("replent")

replent.setup({
  on_attach = function(buf, lang)
    local function map(mode, lhs, rhs, desc)
      vim.keymap.set(mode, lhs, rhs, { buffer = buf, desc = desc })
    end
    map("n", "<CR>", replent.send_block, "Send the code at the cursor")
    map("x", "<CR>", replent.send_selection, "Send the selection")
    map("n", "<leader>ro", replent.start, "Start the REPL")
    map("n", "<leader>rq", replent.close, "Close the REPL")
    map("n", "<leader>rb", replent.send_buffer, "Send the buffer")
    map("n", "<leader>rd", replent.cd, "REPL to the file's folder")
    map("n", "]]", replent.next_chunk, "Next chunk")
    map("n", "[[", replent.prev_chunk, "Previous chunk")
  end,
})
```

`on_attach` runs for each buffer of one of `filetypes` whose code is in a language replent supports
(a Quarto file only if it has a chunk in one). `lang` is that language: `"r"`, `"python"`,
`"julia"` or `"matlab"`.

### Options

These are the defaults:

```lua
require("replent").setup({
  strategy = "terminal", -- or "tmux": REPLs in tmux panes beside Neovim's
  filetypes = { "r", "python", "julia", "matlab", "rmd", "quarto", "rnoweb", "jnoweb" },
  on_attach = nil, -- function(buf, lang)
  languages = {
    -- per language: the command that starts its REPL, and whether code is pasted bracketed:
    -- r = { command = "R --no-save --quiet", bracketed_paste = false },
    -- python = { command = "ipython --no-confirm-exit --no-banner --quiet", bracketed_paste = true },
    -- julia = { command = "julia", bracketed_paste = true },
    -- matlab = { command = "matlab -nodesktop -nosplash", bracketed_paste = false },
  },
  terminal = {
    width = 0.5, -- a vertical split this wide (columns, or a fraction of the window: 0.5, as wide as the code), if the window has room (0: always horizontal)
    min_editor_width = 80, -- the room left to the code for a vertical split
    height = 15, -- else a horizontal split this high (0: half the window)
    position = "right", -- "right" | "left" (vertical), "below" | "above" (horizontal)
    listed = true, -- the REPL's buffer shows in :ls
    options = { winfixheight = true }, -- the REPL window's options
  },
  tmux = {
    position = "right", -- the side of Neovim's pane where the REPL's opens
    size = nil, -- its size (`split-window -l`): 80, "40%"...
  },
})
```

Python's own REPL (`python3`) takes bracketed paste from version 3.13; with an older one, set
`languages.python.bracketed_paste = false` (a blank line inside a function then ends it).

---

## Commands

| Command | |
|---|---|
| `:Replent start [lang]` | Start the REPL of the code at the cursor (or of `lang`), or show it if it's hidden |
| `:Replent close [lang]` | Stop it |
| `:Replent send` | Send the code at the cursor (as `send_block()`); with a range, those lines |
| `:Replent buffer` | Send the buffer |
| `:Replent cd` | Set the REPL's directory to the file's folder |

## Lua API

```lua
local replent = require("replent")

replent.setup(opts)
replent.start(lang?)         -- start the REPL (of the language at the cursor), or show it
replent.close(lang?)         -- stop it
replent.is_running(lang?)    -- → boolean
replent.send_block()         -- the code at the cursor, then on to the next (see Features)
replent.send_selection()     -- the visual selection: characters, lines (in a document, their code) or a block
replent.send_lines(first, last)
replent.send_buffer()        -- the buffer (R: sourced; a document: its chunks' code)
replent.send(text, lang?)    -- any text (a string or a list of lines) → boolean: sent
replent.cd()                 -- the REPL's directory: the file's folder
replent.next_chunk()         -- to the next / previous chunk's first line (outside documents: the
replent.prev_chunk()         -- filetype's own ]] / [[, see below)
replent.julia_instantiate()  -- Pkg.activate(".") and Pkg.instantiate()
```

Everything acts on the current buffer, for the language of the code at the cursor. See
`:help replent` for the details.

`next_chunk()` goes to the first chunk below the cursor; `prev_chunk()`, from inside a chunk (its
header, code or closing line), to the chunk before it, and from the text between chunks, to the
chunk above. Both take a count. Outside documents (a `.py` or `.R` file), they do what `]]` and
`[[` do there: the ftplugin's mapping (Python's, to the next `def` or `class`), kept by replent
before `on_attach` maps these keys, else Vim's own motion. So mapping them in `on_attach`, for
every buffer, is fine.

### The REPL window (terminal strategy)

The REPL opens in a split beside the code (started from a floating window, beside the window
under it), and the cursor stays in the code.
Closing its window (`:close`) doesn't stop it: `start()` shows it again, scrolled to the newest output. When the REPL
quits on its own (`q()` in R), its window closes; when it fails, the window stays, with the error.
When a session brings Neovim's terminals back (`:mksession` with `terminal` in `'sessionoptions'`,
as rextty's saved sessions do), replent takes the terminal running the language's REPL command as
that REPL: code goes to it, and `start()` doesn't open a second one.

---

## Contributing

Bug reports, suggestions and code are all welcome. Adding a language is mostly a few lines in
`lua/replent/languages.lua`: its command, comment prefix, how to change directory, and how code
must be pasted into it.

### Running tests

Tests use [plenary.nvim](https://github.com/nvim-lua/plenary.nvim), and the tree-sitter parsers
for R, Python and Julia if they're installed (their tests are skipped otherwise):

```sh
git clone --depth 1 https://github.com/nvim-lua/plenary.nvim \
  ~/.local/share/nvim/site/pack/test/start/plenary.nvim

nvim --headless -u tests/minimal_init.lua \
  -c "lua require('plenary.test_harness').test_directory('tests/', { minimal_init = 'tests/minimal_init.lua', sequential = true })" \
  -c "qa!"
```

The REPLs in the tests are stand-ins that record what they receive, byte for byte. The tmux tests
run on a tmux server of their own (never yours), with `REPLENT_TEST_TMUX=1`.

CI runs the suite on every push and pull request, with stable and nightly Neovim (see
`.github/workflows/test.yml`).

---

## Similar projects

- **[R.nvim](https://github.com/R-nvim/R.nvim)** — the biggest inspiration for replent, and the best
  example of language-specific REPL integration in Neovim: an R communication layer, completion
  from your R session, an object browser, help pages, and deep R Markdown and Quarto support.
- **[matlab.nvim](https://github.com/idossha/matlab.nvim)** — another inspiration: simple, yet
  powerful, for MATLAB in Neovim, through tmux.
- **[iron.nvim](https://github.com/Vigemus/iron.nvim)** — a full-featured REPL manager: many
  languages and transports, several REPLs at once, and its own send motions.
- **[molten-nvim](https://github.com/benlubas/molten-nvim)** — Jupyter kernels, with the output
  inline in the buffer instead of a terminal.
- **[yarepl.nvim](https://github.com/milanglacier/yarepl.nvim)** — another lightweight REPL plugin,
  with parallel sessions and a flexible layout.
- **[vim-slime](https://github.com/jpalardy/vim-slime)** — sends text to a terminal or tmux pane
  (replent was built on it until it got a transport of its own).

---

## License

GNU General Public License v3.0 — see [LICENSE](LICENSE).
