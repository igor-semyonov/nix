-- which-key: press <Space> (the leader) and wait to see available keys.
return {
	{
		"folke/which-key.nvim",
		event = "VeryLazy",
		opts = {},
		keys = {
			{
				"<leader>?",
				function()
					require("which-key").show({ global = false })
				end,
				desc = "Keymaps for this buffer",
			},
		},
	},
}
