local ls = require("luasnip")
local s = ls.snippet
local i = ls.insert_node
local fmt = require("luasnip.extras.fmt").fmt

return {
  s("link", fmt("[{}]({})", { i(1, "text"), i(2, "url") })),

  s("img", fmt("![{}]({})", { i(1, "alt"), i(2, "url") })),

  s("fence", fmt([[
```{}
{}
```]], { i(1, "lang"), i(0) })),
}
