-- Leader key: must be set before plugins load so their mappings use it.
vim.g.mapleader = " "
vim.g.maplocalleader = ","

-- Options. See `:help option-list` for everything you can set.
vim.opt.number = true -- show line numbers
vim.opt.relativenumber = false -- plain (absolute) numbers
vim.opt.mouse = "a" -- mouse works in every mode
vim.opt.clipboard = "unnamedplus" -- yank/paste use the system clipboard
vim.opt.ignorecase = true -- case-insensitive search...
vim.opt.smartcase = true -- ...unless the search has a capital letter
vim.opt.expandtab = true -- Tab inserts spaces
vim.opt.shiftwidth = 4 -- indent width
vim.opt.tabstop = 4
vim.opt.termguicolors = true
vim.opt.signcolumn = "yes"
vim.opt.scrolloff = 5 -- keep a few lines visible above/below the cursor

-- Briefly highlight whatever was just yanked (copied).
vim.api.nvim_create_autocmd("TextYankPost", {
	desc = "Highlight on yank",
	callback = function()
		vim.hl.on_yank({ timeout = 200 })
	end,
})

-- Plugin manager: lazy.nvim. Downloads itself the first time nvim starts.
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
	local out = vim.fn.system({
		"git",
		"clone",
		"--filter=blob:none",
		"--branch=stable",
		"https://github.com/folke/lazy.nvim.git",
		lazypath,
	})
	if vim.v.shell_error ~= 0 then
		error("Failed to clone lazy.nvim:\n" .. out)
	end
end
vim.opt.rtp:prepend(lazypath)

-- Every file in lua/user/plugins/ returns a list of plugins. Add a new file
-- there to add a plugin, then run :Lazy to see it installed.
require("lazy").setup({
	spec = {
		{ import = "user.plugins" },
	},
	checker = { enabled = false },
})
