--[[
header_footer_test.lua — tests of header-footer.lua.

Covered:
  - parts:
    - one part is left, two are left and right, three are left, center, and right;
    - more than three give a warning, and the rest goes into the right part.
  - Typst: a labeled metadata element as the last block, with " and \ escaped.
  - HTML:
    - @page margin boxes with page counters for {page} and {pages};
    - the header before the title and the footer after the text, as escaped HTML;
    - on screen, no parts with a page number, and nothing when every part has one;
    - with header-footer-paged, only the margin boxes.
  - LaTeX:
    - a page style that replaces plain, as include-before, with special characters escaped;
    - \thepage{} for {page}, and the page of a label at the end of the document for {pages};
    - a missing header or footer stays as plain has it.
  - DOCX and ODT: the parts as JSON in the file of header-footer-file, and the document unchanged.
  - other writers, and DOCX without header-footer-file: nothing, with a warning.
  - no header or footer: the document stays as it is.

Usage:
  pandoc lua tests/lua/header_footer_test.lua
]]

package.path = pandoc.path.directory(arg[0]) .. "/?.lua;" .. package.path
local t = require("testing")

--- Returns the document from the YAML metadata, with the filter applied for the format, and what
--- the filter wrote to stderr.
local function header_footer(yaml, format)
  local io_capture, stderr = t.capture_stderr()
  local doc = t.apply("header-footer.lua", t.read("---\n" .. yaml .. "\n---\n\nText\n"), format,
    { io = io_capture })
  return doc, stderr()
end

--- Returns the document with metadata of plain strings, as the directives give, with the filter
--- applied for the format. YAML metadata is read as Markdown, which turns quotes into curly ones.
local function from_strings(fields, format)
  local meta = {}
  for name, text in pairs(fields) do
    meta[name] = pandoc.MetaString(text)
  end
  return t.apply("header-footer.lua", pandoc.Pandoc({ pandoc.Para("Text") }, meta), format)
end

--- Returns the raw text of a metadata field that holds one raw block, or nil.
local function raw_meta(doc, name)
  local value = doc.meta[name]
  return value and value[1] and value[1].text
end

t.test("one, two, and three parts go left, left and right, and left, center, and right", function()
  local cases = {
    ["footer: 'A'"] = '"A", "", ""',
    ["footer: 'A | B'"] = '"A", "", "B"',
    ["footer: 'A | B | C'"] = '"A", "B", "C"',
    ["footer: '| B |'"] = '"", "B", ""',
  }
  for yaml, parts in pairs(cases) do
    local doc = header_footer(yaml, "typst")
    t.eq(t.blocks(doc),
      "Para Text | RawBlock typst #metadata((footer: (" .. parts .. "),)) <mdrender-header-footer>",
      yaml)
  end
end)

t.test("more than three parts give a warning, and the rest goes into the right part", function()
  local doc, stderr = header_footer("header: 'A | B | C | D'", "typst")
  t.eq(doc.blocks[#doc.blocks].text,
    '#metadata((header: ("A", "B", "C | D"),)) <mdrender-header-footer>', "the metadata")
  t.eq(stderr, "[header-footer.lua] WARNING: stdin: the header has more than three parts,"
    .. " the rest goes into the right part\n", "the warning")
end)

t.test("Typst gets both, with quotes and backslashes escaped", function()
  local doc = from_strings({ header = 'Say "hi" \\ bye', footer = "{page}" }, "typst")
  t.eq(doc.blocks[#doc.blocks].text,
    '#metadata((header: ("Say \\"hi\\" \\\\ bye", "", ""), footer: ("{page}", "", ""),))'
      .. " <mdrender-header-footer>",
    "the metadata")
end)

t.test("HTML gets margin boxes with page counters", function()
  local doc = header_footer("footer: 'Version 1 | | Page {page} of {pages}'", "html")
  local before = raw_meta(doc, "include-before")
  t.eq(before:find('@bottom-left { content: "Version 1";', 1, true) ~= nil, true, "the left box")
  t.eq(before:find('@bottom-right { content: "Page " counter(page) " of " counter(pages);', 1, true)
    ~= nil, true, "the right box")
  t.eq(before:find("@bottom-center", 1, true), nil, "no box for an empty part")
end)

t.test("HTML shows the header before the title and the footer after the text, once", function()
  local doc = from_strings({ header = "A & <B> | {page}", footer = "Version 1" }, "html")
  local before = raw_meta(doc, "include-before")
  local header = '<header class="mdrender-header-footer">'
    .. '<span class="left">A &amp; &lt;B&gt;</span><span class="center"></span>'
    .. '<span class="right"></span></header>'
  t.eq(before:find(header, 1, true) ~= nil, true, "the header, without the page number")
  t.eq(before:find('"CSSMarginRule" in window', 1, true) ~= nil, true, "the script")
  t.eq(raw_meta(doc, "include-after"), '<footer class="mdrender-header-footer"><span class="left">'
    .. 'Version 1</span><span class="center"></span><span class="right"></span></footer>',
    "the footer")
end)

t.test("HTML shows no footer on screen when every part has a page number", function()
  local doc = header_footer("footer: '{page}/{pages}'", "html")
  t.eq(raw_meta(doc, "include-after"), nil, "the footer")
  t.eq(raw_meta(doc, "include-before"):find("CSSMarginRule", 1, true), nil, "the script")
end)

t.test("with header-footer-paged, HTML only gets the margin boxes", function()
  local doc = header_footer("footer: 'Version 1'\nheader-footer-paged: true", "html")
  local before = raw_meta(doc, "include-before")
  t.eq(before:find("@bottom-left", 1, true) ~= nil, true, "the margin box")
  t.eq(before:find("<header", 1, true), nil, "no header element")
  t.eq(before:find("CSSMarginRule", 1, true), nil, "no script")
  t.eq(raw_meta(doc, "include-after"), nil, "no footer element")
end)

t.test("LaTeX gets a page style for the header and footer, with special characters escaped",
  function()
    local doc = from_strings({ header = "50% & $5 | a_b {x} | \\ ~ ^ #",
      footer = "{page} of {pages}" }, "latex")
    t.eq(raw_meta(doc, "include-before"), table.concat({
      "\\makeatletter",
      "\\let\\mdrender@plain\\ps@plain",
      "\\def\\ps@mdrender{%",
      "  \\mdrender@plain",
      "  \\def\\@oddhead{{\\small\\color[HTML]{6A6A6A}\\makebox[0pt][l]{50\\% \\& \\$5}\\hfill "
        .. "a\\_b \\{x\\}\\hfill\\makebox[0pt][r]{\\textbackslash{} \\textasciitilde{} "
        .. "\\textasciicircum{} \\#}}}%",
      "  \\let\\@evenhead\\@oddhead%",
      "  \\def\\@oddfoot{{\\small\\color[HTML]{6A6A6A}\\makebox[0pt][l]{\\thepage{} of "
        .. "\\pageref*{mdrender-last-page}}\\hfill \\hfill\\makebox[0pt][r]{}}}%",
      "  \\let\\@evenfoot\\@oddfoot%",
      "}",
      "\\let\\ps@plain\\ps@mdrender",
      "\\makeatother",
      "\\pagestyle{mdrender}",
    }, "\n"), "the page style")
    t.eq(t.blocks(doc), "Para Text | RawBlock latex \\label{mdrender-last-page}",
      "the label at the end")
  end)

--- Without a footer, the page style leaves the footer of plain, which has the page number.
t.test("LaTeX keeps the footer of plain without a footer", function()
  local doc = from_strings({ header = "Draft" }, "latex")
  local style = raw_meta(doc, "include-before")
  t.eq(style:find("@oddhead", 1, true) ~= nil, true, "the header")
  t.eq(style:find("@oddfoot", 1, true), nil, "no footer")
end)

t.test("DOCX and ODT get the parts as JSON in the file of header-footer-file", function()
  for _, format in ipairs({ "docx", "odt" }) do
    local path = os.tmpname()
    local doc = from_strings({ header = 'A "q" | B', ["header-footer-file"] = path }, format)
    local file = assert(io.open(path))
    local parts = pandoc.json.decode(file:read("a"), false)
    file:close()
    os.remove(path)
    t.eq(parts.header.left .. "|" .. parts.header.center .. "|" .. parts.header.right,
      'A "q"||B', format .. ": the header")
    t.eq(parts.footer, nil, format .. ": no footer")
    t.eq(t.blocks(doc), "Para Text", format .. ": the blocks")
  end
end)

t.test("other writers, and DOCX without header-footer-file, get nothing, with a warning", function()
  for _, format in ipairs({ "docx", "rtf" }) do
    local doc, stderr = header_footer("footer: 'Version 1'", format)
    t.eq(t.blocks(doc), "Para Text", format .. ": the blocks")
    t.eq(doc.meta["include-before"], nil, format .. ": no include-before")
    t.eq(stderr, "[header-footer.lua] WARNING: stdin: a header or footer isn't supported for "
      .. format .. " output, so it is left out\n", format .. ": the warning")
  end
end)

t.test("without a header or footer, the document stays as it is", function()
  local doc, stderr = header_footer("title: T", "typst")
  t.eq(t.blocks(doc), "Para Text", "the blocks")
  t.eq(stderr, "", "no warning")
end)

t.done()
