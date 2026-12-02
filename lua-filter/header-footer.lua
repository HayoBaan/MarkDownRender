--[[
header-footer.lua — Pandoc Lua filter for a page header and footer.

The text comes from the metadata fields header and footer. YAML metadata can set them, and so can
the header and footer directives that directives.lua reads:

  <!-- header: Left | Center | Right -->
  <!-- footer: Version 1.0 | | {page}/{pages} -->

A | splits the text into parts:
  - one part:    left
  - two parts:   left and right
  - three parts: left, center, and right
More than three parts give a warning, and the rest goes into the right part, | included. Each part
is plain text, so Markdown in it shows as typed. {page} is the page number, and {pages} the number
of pages.

What each writer gets:
  - Typst: a metadata element labeled <mdrender-header-footer>, as the last block. It holds the
    parts, as (header: (left, center, right), footer: (...)). A page rule that mdrender includes in
    the header reads it, and fills in the page numbers. A set page rule in the body would start a
    new page, so the rule itself can't come from this filter. The element goes last because
    --shift-heading-level-by=-1 makes the first heading the title only when it's the first block.
  - HTML: CSS @page margin boxes, which put the parts on every printed page, in browsers that
    support them and in WeasyPrint. In a browser, the header also shows once above the title, and
    the footer once below the text, without the parts that hold a page number. They come with the
    style sheet, as the metadata fields include-before and include-after. A script hides them when
    printing in a browser that has margin boxes, which it detects by its CSSMarginRule interface.
    With the metadata field header-footer-paged set, for WeasyPrint, the filter leaves them out.
  - LaTeX: a page style, which replaces plain and so also applies to the title page. {pages} is
    the page of a label that the filter adds at the end of the document.
  - DOCX and ODT: with the metadata field header-footer-file set, the filter writes the parts to
    that file as JSON. mdrender then adds them to the document, as these writers have no header or
    footer of their own.
  - Other writers: nothing, with a warning.

Usage:
  pandoc -L directives.lua -L header-footer.lua input.md -o output.html
]]

--- The label of the Typst metadata element, which mdrender's Typst page rule queries.
local TYPST_LABEL = "mdrender-header-footer"

--- The names of the three parts, in order.
local SIDES = { "left", "center", "right" }

--- The CSS margin box of each part, per header or footer.
local MARGIN_BOXES = {
  header = { left = "@top-left", center = "@top-center", right = "@top-right" },
  footer = { left = "@bottom-left", center = "@bottom-center", right = "@bottom-right" },
}

--- The style of the header and footer: small and gray, in print and on screen.
local CSS = [[
.mdrender-header-footer {
  display: flex;
  gap: 1em;
  font-size: 0.8em;
  color: light-dark(#6a6a6a, #9a9a9a);
}
.mdrender-header-footer > span { flex: 1; }
.mdrender-header-footer > .center { text-align: center; }
.mdrender-header-footer > .right { text-align: right; }
header.mdrender-header-footer { margin-bottom: 2em; }
footer.mdrender-header-footer { margin-top: 2em; }
@media print {
  html.mdrender-page-margins .mdrender-header-footer { display: none; }
}]]

--- The LaTeX replacements of the characters that LaTeX treats as special.
local LATEX_ESCAPES = {
  ["\\"] = "\\textbackslash{}", ["{"] = "\\{", ["}"] = "\\}", ["$"] = "\\$", ["&"] = "\\&",
  ["#"] = "\\#", ["_"] = "\\_", ["%"] = "\\%", ["~"] = "\\textasciitilde{}",
  ["^"] = "\\textasciicircum{}",
}

--- The label at the end of a LaTeX document, whose page is the number of pages.
local LATEX_LAST_PAGE = "mdrender-last-page"

--- The script that marks a browser with CSS margin boxes, whose printed pages show the parts.
local SCRIPT = '<script>if ("CSSMarginRule" in window)'
  .. ' document.documentElement.classList.add("mdrender-page-margins");</script>'

--- Returns the name of the input, for a warning.
local function input_name()
  local files = PANDOC_STATE and PANDOC_STATE.input_files or {}
  return files[1] or "stdin"
end

--- Writes a warning to stderr.
local function warn(message)
  io.stderr:write("[header-footer.lua] WARNING: " .. input_name() .. ": " .. message .. "\n")
end

--- Returns the text without the whitespace at its start and end.
local function trim(text)
  return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Returns the parts of a header or footer text as a table with left, center, and right. Parts
--- that are left out are empty strings.
local function split_parts(name, text)
  local parts = {}
  for part in (text .. "|"):gmatch("(.-)|") do
    parts[#parts + 1] = trim(part)
  end
  if #parts > 3 then
    warn("the " .. name .. " has more than three parts, the rest goes into the right part")
    parts = { parts[1], parts[2], table.concat(parts, " | ", 3) }
  end
  if #parts == 1 then
    return { left = parts[1], center = "", right = "" }
  elseif #parts == 2 then
    return { left = parts[1], center = "", right = parts[2] }
  end
  return { left = parts[1], center = parts[2], right = parts[3] }
end

--- Returns the text of a metadata field, or nil when it is missing or empty.
local function meta_text(value)
  if value == nil then
    return nil
  end
  local text = trim(pandoc.utils.stringify(value))
  return text ~= "" and text or nil
end

--- Returns the text as a quoted Typst or CSS string. Both escape \ and " with a backslash.
local function quoted(text)
  return '"' .. text:gsub("\\", "\\\\"):gsub('"', '\\"') .. '"'
end

--- Returns the Typst metadata element with the parts of the header and footer.
local function typst_metadata(header_footer)
  local fields = {}
  for _, name in ipairs({ "header", "footer" }) do
    local parts = header_footer[name]
    if parts then
      local values = {}
      for _, side in ipairs(SIDES) do
        values[#values + 1] = quoted(parts[side])
      end
      fields[#fields + 1] = name .. ": (" .. table.concat(values, ", ") .. ")"
    end
  end
  return pandoc.RawBlock("typst",
    "#metadata((" .. table.concat(fields, ", ") .. ",)) <" .. TYPST_LABEL .. ">")
end

--- Returns the pieces of a part as a list. The text between the page numbers goes through the
--- function text. Each {page} or {pages} goes through the function placeholder, as "page" or "pages".
local function map_pieces(part, text, placeholder)
  local values = {}
  local rest = part
  while true do
    local start, finish, name = rest:find("{(pages?)}")
    if not start then
      break
    end
    if start > 1 then
      values[#values + 1] = text(rest:sub(1, start - 1))
    end
    values[#values + 1] = placeholder(name)
    rest = rest:sub(finish + 1)
  end
  if rest ~= "" then
    values[#values + 1] = text(rest)
  end
  return values
end

--- Returns the CSS content value of a part: its text as strings, with {page} and {pages} as page
--- counters.
local function css_content(part)
  local values = map_pieces(part, quoted, function(name)
    return "counter(" .. name .. ")"
  end)
  return table.concat(values, " ")
end

--- Returns the CSS @page rule with a margin box for each part of the header and footer.
local function page_css(header_footer)
  local boxes = {}
  for _, name in ipairs({ "header", "footer" }) do
    local parts = header_footer[name]
    for _, side in ipairs(parts and SIDES or {}) do
      if parts[side] ~= "" then
        boxes[#boxes + 1] = "  " .. MARGIN_BOXES[name][side] .. " { content: "
          .. css_content(parts[side]) .. "; font-size: 0.8em; color: #6a6a6a; }"
      end
    end
  end
  return "@page {\n" .. table.concat(boxes, "\n") .. "\n}"
end

--- Returns the text as LaTeX, with its special characters escaped.
local function latex_escaped(text)
  return (text:gsub("[\\{}$&#_%%~^]", LATEX_ESCAPES))
end

--- Returns a part as LaTeX, with {page} as the page counter and {pages} as the page of the label at
--- the end of the document. The empty group after \thepage keeps the space that follows it.
local function latex_part(part)
  local values = map_pieces(part, latex_escaped, function(name)
    return name == "page" and "\\thepage{}" or "\\pageref*{" .. LATEX_LAST_PAGE .. "}"
  end)
  return table.concat(values)
end

--- Returns the LaTeX line of a header or footer. The left and right parts take no width, so the
--- center part stays in the middle of the page.
local function latex_line(parts)
  return "{\\small\\color[HTML]{6A6A6A}\\makebox[0pt][l]{" .. latex_part(parts.left) .. "}\\hfill "
    .. latex_part(parts.center) .. "\\hfill\\makebox[0pt][r]{" .. latex_part(parts.right) .. "}}"
end

--- Adds the LaTeX page style of the header and footer to the metadata of the document, and the
--- label of the last page to its end. The page style starts from plain, so a missing header or
--- footer stays as plain has it, and replaces plain, which \maketitle gives the first page.
local function add_latex(doc, header_footer)
  local style = { "\\makeatletter", "\\let\\mdrender@plain\\ps@plain", "\\def\\ps@mdrender{%",
    "  \\mdrender@plain" }
  for _, name in ipairs({ "header", "footer" }) do
    local parts = header_footer[name]
    if parts then
      local place = name == "header" and "head" or "foot"
      style[#style + 1] = "  \\def\\@odd" .. place .. "{" .. latex_line(parts) .. "}%"
      style[#style + 1] = "  \\let\\@even" .. place .. "\\@odd" .. place .. "%"
    end
  end
  style[#style + 1] = "}"
  style[#style + 1] = "\\let\\ps@plain\\ps@mdrender"
  style[#style + 1] = "\\makeatother"
  style[#style + 1] = "\\pagestyle{mdrender}"
  doc.meta["include-before"] =
    pandoc.MetaBlocks({ pandoc.RawBlock("latex", table.concat(style, "\n")) })
  doc.blocks:insert(pandoc.RawBlock("latex", "\\label{" .. LATEX_LAST_PAGE .. "}"))
end

--- Returns the HTML element for the header or footer on screen, or nil when no part is left. A
--- part with a page number is left out, as a web page has no pages.
local function screen_element(name, parts)
  local spans = {}
  local any = false
  for _, side in ipairs(SIDES) do
    local text = parts[side]
    if text:find("{pages?}") then
      text = ""
    end
    any = any or text ~= ""
    local escaped = text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
    spans[#spans + 1] = '<span class="' .. side .. '">' .. escaped .. "</span>"
  end
  if not any then
    return nil
  end
  return "<" .. name .. ' class="mdrender-header-footer">' .. table.concat(spans) .. "</" .. name
    .. ">"
end

--- Adds the HTML of the header and footer to the metadata of the document.
local function add_html(doc, header_footer)
  local paged = doc.meta["header-footer-paged"] == true
    or meta_text(doc.meta["header-footer-paged"]) == "true"
  local before = { "<style>\n" .. page_css(header_footer) }
  local header, footer
  if not paged then
    before[1] = before[1] .. "\n" .. CSS
    header = header_footer.header and screen_element("header", header_footer.header)
    footer = header_footer.footer and screen_element("footer", header_footer.footer)
  end
  before[1] = before[1] .. "\n</style>"
  if header or footer then
    before[#before + 1] = SCRIPT
  end
  before[#before + 1] = header
  doc.meta["include-before"] =
    pandoc.MetaBlocks({ pandoc.RawBlock("html", table.concat(before, "\n")) })
  if footer then
    doc.meta["include-after"] = pandoc.MetaBlocks({ pandoc.RawBlock("html", footer) })
  end
end

--- Writes the parts of the header and footer to a file, as JSON, for mdrender to add them to a
--- DOCX or ODT. Pandoc's writers for those have no header or footer of their own.
local function write_parts(path, header_footer)
  local file = assert(io.open(path, "w"))
  file:write(pandoc.json.encode(header_footer))
  file:close()
end

function Pandoc(doc)
  local header_footer = {}
  local any = false
  for _, name in ipairs({ "header", "footer" }) do
    local text = meta_text(doc.meta[name])
    if text then
      header_footer[name] = split_parts(name, text)
      any = true
    end
  end
  if not any then
    return nil
  end
  if FORMAT == "typst" then
    doc.blocks:insert(typst_metadata(header_footer))
  elseif FORMAT == "latex" then
    add_latex(doc, header_footer)
  elseif FORMAT:match("^html") then
    add_html(doc, header_footer)
  elseif (FORMAT == "docx" or FORMAT == "odt") and meta_text(doc.meta["header-footer-file"]) then
    write_parts(meta_text(doc.meta["header-footer-file"]), header_footer)
  else
    warn("a header or footer isn't supported for " .. FORMAT .. " output, so it is left out")
  end
  return doc
end
