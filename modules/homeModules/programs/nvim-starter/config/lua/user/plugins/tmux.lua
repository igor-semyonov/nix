-- Ctrl-h/j/k/l move between nvim splits and tmux panes seamlessly.
return {
	{
		"igor-semyonov/vim-tmux-navigator",
		cmd = {
			"TmuxNavigateLeft",
			"TmuxNavigateDown",
			"TmuxNavigateUp",
			"TmuxNavigateRight",
		},
		keys = {
			{ "<c-h>", "<cmd>TmuxNavigateLeft<cr>", desc = "Go left" },
			{ "<c-j>", "<cmd>TmuxNavigateDown<cr>", desc = "Go down" },
			{ "<c-k>", "<cmd>TmuxNavigateUp<cr>", desc = "Go up" },
			{ "<c-l>", "<cmd>TmuxNavigateRight<cr>", desc = "Go right" },
		},
	},
}
