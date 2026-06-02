local ls = require("luasnip")
local s = ls.snippet
local i = ls.insert_node
local fmt = require("luasnip.extras.fmt").fmt
local rep = require("luasnip.extras").rep

return {
  s("iferr", fmt([[
if err != nil {{
	return {}
}}
]], { i(1, "err") })),

  s("func", fmt([[
func {}({}) {} {{
	{}
}}]], { i(1, "name"), i(2), i(3), i(0) })),

  s("fn", fmt([[
func({}) {} {{
	{}
}}]], { i(1), i(2), i(0) })),

  s("forr", fmt([[
for {}, {} := range {} {{
	{}
}}]], { i(1, "k"), i(2, "v"), i(3, "items"), i(0) })),

  s("fori", fmt([[
for {} := 0; {} < {}; {}++ {{
	{}
}}]], { i(1, "i"), rep(1), i(2, "n"), rep(1), i(0) })),

  s("struct", fmt([[
type {} struct {{
	{}
}}]], { i(1, "Name"), i(0) })),

  s("interface", fmt([[
type {} interface {{
	{}
}}]], { i(1, "Name"), i(0) })),

  s("pkg", fmt("package {}", { i(1, "main") })),

  s("main", fmt([[
package main

func main() {{
	{}
}}]], { i(0) })),

  s("tt", fmt([[
tests := []struct {{
	name string
	{}
}}{{
	{}
}}
for _, tt := range tests {{
	t.Run(tt.name, func(t *testing.T) {{
		{}
	}})
}}]], { i(1, "// fields"), i(2, "// cases"), i(0) })),

  s("bench", fmt([[
func Benchmark{}(b *testing.B) {{
	for b.Loop() {{
		{}
	}}
}}]], { i(1, "Name"), i(0) })),

  s("errf", fmt([[fmt.Errorf("{}: %w", {})]], { i(1, "msg"), i(2, "err") })),

  s("gor", fmt([[
go func() {{
	{}
}}()]], { i(0) })),

  s("sw", fmt([[
switch {} {{
case {}:
	{}
default:
	{}
}}]], { i(1), i(2, "value"), i(3), i(0) })),
}
