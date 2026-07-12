vim.bo.shiftwidth = 2
vim.bo.tabstop = 2

-- Prose is stored one-paragraph-per-line (prettier --prose-wrap never),
-- so display wrapping is the window's job.
vim.wo[0][0].wrap = true
vim.wo[0][0].linebreak = true
vim.wo[0][0].breakindent = true
