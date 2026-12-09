-- Bootstraps replent and plenary.nvim for headless test runs (see README: Running tests).

vim.opt.rtp:prepend(".")
vim.opt.rtp:append(vim.fn.expand("~/.local/share/nvim/site/pack/test/start/plenary.nvim"))
vim.cmd("filetype plugin on")
vim.cmd("runtime plugin/plenary.vim")
vim.cmd("runtime plugin/replent.lua")
vim.o.columns, vim.o.lines = 200, 50
