--[[
code_breaks_test.lua — tests of code-breaks.lua.

Covered, as the output of the writer after the filter ran:
  - HTML: inline code in a table splits after each separator, with a <wbr> between the parts. Each
    part but the last has the class break-after, which the mdrender style uses to join the parts.
    The identifier stays on the first part only. Code outside tables, and code without a separator,
    stays whole.
  - Typst: a zero-width space between the parts, and no class, which Typst would read as a language.
  - LaTeX: \allowbreak in code outside tables too, and after a slash in normal text, but not in a
    heading.
  - other formats, such as DOCX, are left alone.

Usage:
  pandoc lua tests/lua/code_breaks_test.lua
]]

package.path = pandoc.path.directory(arg[0]) .. "/?.lua;" .. package.path
local t = require("testing")

--- Returns the Markdown with the filter applied for the format, written in that format without line
--- wrapping.
local function render(markdown, format)
  local doc = t.apply("code-breaks.lua", t.read(markdown), format)
  return pandoc.write(doc, format, { wrap_text = "none" })
end

--- Fails the current test when the text doesn't contain the expected part.
local function contains(text, part, what)
  if not text:find(part, 1, true) then
    error(string.format("%s: expected %q in %q", what, part, text), 2)
  end
end

--- Returns a one-cell table with the cell text.
local function table_with(cell)
  return "| Name |\n| ---- |\n| " .. cell .. " |\n"
end

t.test("HTML code in a table splits into parts, all but the last with the class break-after", function()
  local html = render(table_with("`foo-bar/baz`"), "html")
  contains(html, '<code class="break-after">foo-</code><wbr><code class="break-after">bar/</code>'
    .. "<wbr><code>baz</code>", "the parts")
end)

t.test("HTML code keeps its identifier and classes on the first part only", function()
  local html = render(table_with("`a.b`{#id .x}"), "html")
  contains(html, '<code id="id" class="x break-after">a.</code><wbr><code class="x">b</code>',
    "the parts")
end)

t.test("HTML code outside a table, or without a separator, stays whole", function()
  t.eq(render("Some `foo-bar`.\n", "html"), "<p>Some <code>foo-bar</code>.</p>", "a paragraph")
  contains(render(table_with("`foobar`"), "html"), "<td><code>foobar</code></td>", "the cell")
end)

t.test("HTML code with a separator at the end only stays whole", function()
  contains(render(table_with("`foo/`"), "html"), "<td><code>foo/</code></td>", "the cell")
end)

t.test("Typst code in a table gets a zero-width space between the parts, and no class", function()
  local typst = render(table_with("`foo-bar`"), "typst")
  contains(typst, "`foo-`\u{200B}`bar`", "the parts")
end)

t.test("LaTeX code breaks everywhere but in headings, and normal text after a slash", function()
  local latex = render("# A `x.y`\n\nSome `a.b` and c/d.\n", "latex")
  contains(latex, "\\texttt{x.y}", "the heading")
  contains(latex, "\\texttt{a.}\\allowbreak{}\\texttt{b}", "the code")
  contains(latex, "c/\\allowbreak{}d", "the text")
end)

t.test("DOCX is left alone", function()
  local doc = t.apply("code-breaks.lua", t.read(table_with("`foo-bar`")), "docx")
  t.eq(pandoc.utils.stringify(doc), "Namefoo-bar", "the text")
  local codes = 0
  doc:walk({
    Code = function()
      codes = codes + 1
    end,
  })
  t.eq(codes, 1, "the number of code elements")
end)

t.done()
