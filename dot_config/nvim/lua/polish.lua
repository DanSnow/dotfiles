-- if true then return end -- WARN: REMOVE THIS LINE TO ACTIVATE THIS FILE

-- This will run last in the setup process and is a good place to configure
-- things like custom filetypes. This just pure lua so anything that doesn't
-- fit in the normal config locations above can go here

-- Set up custom filetypes
-- vim.filetype.add {
--   extension = {
--     foo = "fooscript",
--   },
--   filename = {
--     ["Foofile"] = "fooscript",
--   },
--   pattern = {
--     ["~/%.config/foo/.*"] = "fooscript",
--   },
-- }

vim.filetype.add {
  filename = {
    ["Caddyfile"] = "caddyfile",
  },
}

-- https://github.com/nvim-treesitter/nvim-treesitter?tab=readme-ov-file#adding-custom-languages
vim.api.nvim_create_autocmd("User", {
  pattern = "TSUpdate",
  callback = function()
    require("nvim-treesitter.parsers").caddyfile = {
      install_info = {
        url = "https://github.com/caddyserver/tree-sitter-caddyfile.git",
        branch = "master",
        queries = "queries", -- also install the highlight queries shipped in the repo
      },
    }
  end,
})

vim.treesitter.language.register("caddyfile", { "caddyfile" })
