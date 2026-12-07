#!/usr/bin/env bats

# mdrender.bats — end-to-end tests of mdrender, with HTML output.
#
# mdrender reads its filters from pandoc's user data directory. The tests install this repository
# with install.sh --symlink into a temporary home and data directory, so they test the filters in
# this repository, not the installed ones.
#
# Covered:
#   - options: --help, --version, an unknown option, --output with several
#     inputs, and the error when the filters aren't installed;
#   - headings and title:
#     - one level-1 heading becomes the title, also after HTML comments;
#     - several level-1 headings give a warning and no shift;
#     - with a YAML title, no shift and no warning, also for the table of contents;
#     - a heading in a fenced code block isn't counted;
#     - --no-shift;
#   - table of contents:
#     - [[_TOC_]] without the title, and [TOC] with --no-shift;
#     - an outdated <!-- TOC --> list, updated in the output only, with a warning;
#     - a PDF with Typst, which fails on a link to the title;
#     - DOCX and ODT, filled in by LibreOffice when it's installed, and a warning when it's missing
#       or fails;
#     - a PDF with LibreOffice, with page numbers;
#   - DOCX table column widths from the content;
#   - DOCX and ODT styles:
#     - from pandoc's reference document: Cambria or Caladea, the headings of the PDF, centered
#       tables, and no Word compatibility mode;
#     - none of those from an own reference document;
#     - a line under an ODT table's header row;
#   - code: a background and a border for code blocks, and a background for inline code:
#     - in HTML, and in a PDF with Typst;
#     - in HTML, without padding where the parts of inline code split in a table meet;
#     - in a PDF with LaTeX, code blocks only, also with only a plain block;
#     - in DOCX and ODT, but not with an own reference document;
#   - --style pandoc, which leaves the mdrender style out and keeps the fixes, and an unknown style;
#   - highlighting with kate in the mdrender style, overridden with --syntax-highlighting after --,
#     and DOCX token styles without kate's white background;
#   - the highlighting colors of a dark style on a dark HTML page, also with the system theme;
#   - language: from a lang directive, YAML metadata, --lang, and --gb;
#   - header and footer from directives:
#     - in HTML, once on screen and as margin boxes for printing;
#     - on every page of a PDF with Typst, with page numbers and escaped quotes, and on every page
#       of a PDF with WeasyPrint, LaTeX, and LibreOffice;
#     - in a DOCX, as header and footer parts with page fields;
#     - in an ODT, on the master page, where a header alone keeps the footer's page number;
#   - links: --link-ext rewrites relative .md links;
#   - input and output: stdin to stdout, and a file next to the input.
#
# Usage:
#   bats tests/mdrender.bats

bats_require_minimum_version 1.5.0

setup_file() {
  export HOME="${BATS_FILE_TMPDIR}/home"
  export XDG_DATA_HOME="${BATS_FILE_TMPDIR}/data"
  mkdir -p "${HOME}" "${BATS_FILE_TMPDIR}/root"
  "${BATS_TEST_DIRNAME}/../install.sh" --symlink --target "${BATS_FILE_TMPDIR}/root" >/dev/null
}

setup() {
  MDRENDER="${BATS_TEST_DIRNAME}/../bin/mdrender"
  cd "${BATS_TEST_TMPDIR}"
}

# Prints a member of a zip file, such as word/document.xml of a DOCX.
zip_member() {
  python3 -c 'import sys, zipfile; sys.stdout.write(zipfile.ZipFile(sys.argv[1]).read(sys.argv[2]).decode())' "$1" "$2"
}

# A document with a table of contents, and a heading on a second page.
readonly TOC_DOC=$'# Title\n\n[TOC]\n\n## Part\n\n<!-- newpage -->\n\n## Last\n'

# Writes the text to doc.md, and renders it to HTML on stdout, with the given extra options. The
# output and status end up in Bats' $output, $stderr, and
# $status.
render() {
  local text="$1"
  shift
  printf '%s' "${text}" > doc.md
  run --separate-stderr "${MDRENDER}" "$@" --output - doc.md
}

@test "--help shows the help" {
  run --separate-stderr "${MDRENDER}" --help
  [[ "${status}" -eq 0 ]]
  [[ "${lines[0]}" == "mdrender — render Markdown to HTML, DOCX, ODT, or PDF, including diagrams" ]]
  [[ -z "${stderr}" ]]
}

@test "--version shows the version" {
  run --separate-stderr "${MDRENDER}" --version
  [[ "${status}" -eq 0 ]]
  [[ "${output}" =~ ^mdrender\ [0-9]+\.[0-9]+(_[0-9]+)?$ ]]
}

@test "an unknown option shows the usage, and fails" {
  run --separate-stderr "${MDRENDER}" --bogus doc.md
  [[ "${status}" -eq 1 ]]
  [[ "${stderr_lines[0]}" == "mdrender: unknown option: --bogus" ]]
  [[ "${stderr}" == *"Usage:"* ]]
}

@test "--output can't be used with several inputs" {
  printf '# A\n' > a.md
  printf '# B\n' > b.md
  run --separate-stderr "${MDRENDER}" --output out.html a.md b.md
  [[ "${status}" -eq 1 ]]
  [[ "${stderr}" == "mdrender: --output can only be used with a single input" ]]
}

@test "without installed filters, the error says to run install.sh" {
  XDG_DATA_HOME="${BATS_TEST_TMPDIR}/empty" render "# Title\n"
  [[ "${status}" -eq 1 ]]
  [[ "${stderr}" == *"not found in ${BATS_TEST_TMPDIR}/empty/pandoc/filters (run install.sh"* ]]
}

@test "a single level-1 heading becomes the title, and the other headings move up" {
  render $'# Title\n\nText\n\n## Part\n\n### Detail\n'
  [[ "${status}" -eq 0 ]]
  [[ "${output}" == *"<title>Title</title>"* ]]
  [[ "${output}" == *'<h1 class="title">Title</h1>'* ]]
  [[ "${output}" == *'<h1 id="part">Part</h1>'* ]]
  [[ "${output}" == *'<h2 id="detail">Detail</h2>'* ]]
  [[ -z "${stderr}" ]]
}

@test "HTML comments before the title keep it the title" {
  render $'<!-- lang: en-US -->\n<!-- Generated by a script. -->\n\n# Title\n\nText\n'
  [[ "${status}" -eq 0 ]]
  [[ "${output}" == *"<title>Title</title>"* ]]
  [[ "${output}" == *'<h1 class="title">Title</h1>'* ]]
  [[ "${output}" != *"<p>Title</p>"* ]]
}

@test "several level-1 headings give a warning, and no shift" {
  render $'# One\n\n# Two\n'
  [[ "${status}" -eq 0 ]]
  [[ "${stderr}" == "mdrender: doc: 2 level-1 headings found, not shifting heading levels" ]]
  [[ "${output}" == *'<h1 id="one">One</h1>'* ]]
  [[ "${output}" == *'<h1 id="two">Two</h1>'* ]]
  [[ "${output}" == *"<title>doc</title>"* ]]
}

@test "with a YAML title, the headings keep their levels, without a warning" {
  render $'---\ntitle: From YAML\n---\n\n# Part\n\n## Detail\n'
  [[ "${status}" -eq 0 ]]
  [[ "${output}" == *"<title>From YAML</title>"* ]]
  [[ "${output}" == *'<h1 id="part">Part</h1>'* ]]
  [[ "${output}" == *'<h2 id="detail">Detail</h2>'* ]]
  [[ -z "${stderr}" ]]
  render $'---\ntitle: From YAML\n---\n\n# One\n\n# Two\n'
  [[ "${output}" == *'<h1 id="two">Two</h1>'* ]]
  [[ -z "${stderr}" ]]
}

@test "with a YAML title, the table of contents lists the level-1 headings" {
  render $'---\ntitle: From YAML\n---\n\n[TOC]\n\n# Part\n'
  [[ "${status}" -eq 0 ]]
  [[ "${output}" == *'<a href="#part" id="toc-part">Part</a>'* ]]
}

@test "a level-1 heading in a fenced code block isn't counted" {
  render $'# Title\n\n```sh\n# a comment\n```\n'
  [[ "${status}" -eq 0 ]]
  [[ "${output}" == *'<h1 class="title">Title</h1>'* ]]
  [[ -z "${stderr}" ]]
}

@test "--no-shift keeps the heading levels, and the file name as page title" {
  render $'# Title\n\n## Part\n' --no-shift
  [[ "${status}" -eq 0 ]]
  [[ "${output}" == *'<h1 id="title">Title</h1>'* ]]
  [[ "${output}" == *'<h2 id="part">Part</h2>'* ]]
  [[ "${output}" == *"<title>doc</title>"* ]]
}

@test "[[_TOC_]] becomes a table of contents without the title" {
  render $'# Title\n\n[[_TOC_]]\n\n## Part\n\n### Detail\n'
  [[ "${status}" -eq 0 ]]
  [[ "${output}" == *'<a href="#part" id="toc-part">Part</a>'* ]]
  [[ "${output}" == *'<a href="#detail" id="toc-detail">Detail</a>'* ]]
  [[ "${output}" != *'href="#title"'* ]]
  [[ "${output}" != *"_TOC_"* ]]
  [[ -z "${stderr}" ]]
}

@test "with --no-shift, [TOC] lists the level-1 heading too" {
  render $'# Title\n\n[TOC]\n\n## Part\n' --no-shift
  [[ "${status}" -eq 0 ]]
  [[ "${output}" == *'<a href="#title" id="toc-title">Title</a>'* ]]
  [[ "${output}" == *'<a href="#part" id="toc-part">Part</a>'* ]]
}

@test "an outdated <!-- TOC --> list is updated in the output only, with a warning" {
  local text=$'# Title\n\n<!-- TOC -->\n* [Title](#title)\n  * [Old](#old)\n<!-- TOC -->\n\n## Part\n'
  render "${text}"
  [[ "${status}" -eq 0 ]]
  [[ "${output}" == *'<a href="#part" id="toc-part">Part</a>'* ]]
  [[ "${output}" != *'#old'* ]]
  [[ "${stderr}" == "[toc.lua] WARNING: doc.md: the table of contents between the <!-- TOC --> lines is out of date, the output uses an updated one" ]]
  printf '%s' "${text}" | cmp - doc.md
}

@test "a table of contents in a PDF with Typst has no link to the title" {
  command -v typst >/dev/null || skip "typst is not installed"
  printf '# Title\n\n[[_TOC_]]\n\n## Part\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format pdf --pdf-engine typst --output doc.pdf doc.md
  [[ "${status}" -eq 0 ]]
  [[ -s doc.pdf ]]
}

@test "a DOCX table of contents is filled in by LibreOffice" {
  command -v soffice >/dev/null || skip "LibreOffice is not installed"
  printf '%s' "${TOC_DOC}" > doc.md
  run --separate-stderr "${MDRENDER}" --format docx doc.md
  [[ "${status}" -eq 0 ]]
  [[ "${stderr}" == "mdrender: wrote doc.docx" ]]
  local document
  document="$(zip_member doc.docx word/document.xml)"
  [[ "${document}" =~ \<w:instrText[^\>]*\>\ ?TOC\  ]]
  [[ "${document}" == *'w:anchor="_part"'* ]]
  [[ "${document}" == *'<w:t>Last</w:t><w:tab/><w:t>2</w:t>'* ]]
  [[ "${document}" == *'w:dirty="true"'* ]]
  [[ "${document}" != *"__RefHeading"* ]]
}

@test "an ODT table of contents is filled in by LibreOffice" {
  command -v soffice >/dev/null || skip "LibreOffice is not installed"
  printf '%s' "${TOC_DOC}" > doc.md
  run --separate-stderr "${MDRENDER}" --format odt doc.md
  [[ "${status}" -eq 0 ]]
  local content
  content="$(zip_member doc.odt content.xml)"
  [[ "${content}" == *'xlink:href="#last"'* ]]
  [[ "${content}" == *'>Last</text:a><text:tab/>'* ]]
  [[ "${content}" != *"__RefHeading"* ]]
}

@test "when LibreOffice fails, the DOCX keeps an empty table of contents, with a warning" {
  mkdir fake
  printf '#!/bin/sh\nexit 0\n' > fake/soffice
  chmod +x fake/soffice
  printf '%s' "${TOC_DOC}" > doc.md
  PATH="${PWD}/fake:${PATH}" run --separate-stderr "${MDRENDER}" --format docx doc.md
  [[ "${status}" -eq 0 ]]
  [[ "${stderr}" == *"mdrender: doc: LibreOffice could not fill in the table of contents: Word fills it in when it updates the fields"* ]]
  [[ "$(zip_member doc.docx word/document.xml)" == *'w:fldCharType="separate"/></w:r></w:p><w:p><w:r><w:fldChar w:fldCharType="end"/>'* ]]
}

@test "without LibreOffice, the ODT keeps an empty table of contents, with a warning" {
  # A PATH with pandoc, python3, and the system tools, but without LibreOffice.
  local dir dirs=("$(dirname "$(command -v pandoc)")" "$(dirname "$(command -v python3)")" /usr/bin /bin)
  for dir in "${dirs[@]}"; do
    [[ -x "${dir}/soffice" ]] && skip "soffice is in ${dir}, next to tools mdrender needs"
  done
  printf '%s' "${TOC_DOC}" > doc.md
  PATH="$(IFS=:; echo "${dirs[*]}")" run --separate-stderr "${MDRENDER}" --format odt doc.md
  [[ "${status}" -eq 0 ]]
  [[ "${stderr}" == *"mdrender: doc: LibreOffice not found, so the table of contents is empty: it stays empty until it is updated in LibreOffice"* ]]
  [[ "$(zip_member doc.odt content.xml)" == *"<text:index-body/>"* ]]
}

@test "a PDF with LibreOffice has a table of contents with page numbers" {
  command -v soffice >/dev/null || skip "LibreOffice is not installed"
  command -v pdftotext >/dev/null || skip "pdftotext is not installed"
  printf '%s' "${TOC_DOC}" > doc.md
  run --separate-stderr "${MDRENDER}" --format pdf --pdf-engine libreoffice --output doc.pdf doc.md
  [[ "${status}" -eq 0 ]]
  [[ "$(pdftotext -layout doc.pdf - | head -3)" =~ Last\ ?\.+\ ?2 ]]
}

@test "DOCX table columns get their widths from the content" {
  printf '| Datum | Auteur | Betreft |\n|---|---|---|\n| 2026-11-13 | Hayo Baan | %s |\n' \
    "A description that makes this row longer than pandoc's line limit of seventy-two characters" > doc.md
  run --separate-stderr "${MDRENDER}" --format docx doc.md
  [[ "${status}" -eq 0 ]]
  local document widths
  document="$(zip_member doc.docx word/document.xml)"
  [[ "${document}" != *'<w:tblW w:type="auto"'* ]]
  widths=($(grep -o 'w:gridCol w:w="[0-9]*"' <<< "${document}" | grep -o '[0-9]*'))
  [[ ${#widths[@]} -eq 3 ]]
  # Short date and name columns, and the rest for the description.
  (( widths[2] > 2 * widths[0] && widths[2] > 2 * widths[1] ))
}

@test "DOCX and ODT get the font and headings of the PDF and centered tables, but not with an own reference document" {
  printf '| A | B |\n|---|---|\n| 1 | 2 |\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format docx doc.md
  [[ "${status}" -eq 0 ]]
  [[ "$(zip_member doc.docx word/theme/theme1.xml)" =~ \<a:minorFont\>[[:space:]]*\<a:latin\ typeface=\"Cambria\" ]]
  # Pandoc writes the reference document's styles again, so the spacing in the tag can differ.
  [[ "$(zip_member doc.docx word/styles.xml)" =~ \<w:tblPr\>[[:space:]]*\<w:jc\ w:val=\"center\" ]]
  # No compatibility mode in Word.
  [[ "$(zip_member doc.docx word/settings.xml)" =~ w:name=\"compatibilityMode\"[^\>]*w:val=\"15\" ]]
  # Headings as in the PDF: black, bold, not italic, and 17, 14, then 12 pt.
  python3 -c '
import re, sys, zipfile
styles = zipfile.ZipFile("doc.docx").read("word/styles.xml").decode()
headings = re.findall(r"<w:style\b[^>]*w:styleId=\"Heading([1-9])\".*?</w:style>", styles, re.S)
texts = re.findall(r"<w:style\b[^>]*w:styleId=\"Heading[1-9]\".*?</w:style>", styles, re.S)
sizes = {"1": "34", "2": "28"}
ok = len(texts) == 9 and all(
    "<w:color" not in text and re.search(r"<w:b ?/>", text) and not re.search(r"<w:i ?/>", text)
    and re.search(r"<w:sz w:val=\"%s\"" % sizes.get(level, "24"), text)
    for level, text in zip(headings, texts))
sys.exit(0 if ok else 1)'
  run --separate-stderr "${MDRENDER}" --format odt doc.md
  [[ "$(zip_member doc.odt styles.xml)" == *'<style:font-face style:name="Caladea"'* ]]
  # Paragraph properties first, as the schema wants, and level 2 at 14 pt, bold, not italic.
  python3 -c '
import re, sys, zipfile
styles = zipfile.ZipFile("doc.odt").read("styles.xml").decode()
style = re.search(r"<style:style style:name=\"Heading_20_2\".*?</style:style>", styles, re.S).group(0)
elements = re.findall(r"<style:(paragraph|text)-properties", style)
text = re.search(r"<style:text-properties[^>]*>", style).group(0)
ok = elements == ["paragraph", "text"] and all(
    part in text for part in ("fo:font-size=\"14pt\"", "fo:font-weight=\"bold\"", "fo:font-style=\"normal\""))
sys.exit(0 if ok else 1)'

  pandoc -o own.docx --print-default-data-file reference.docx
  run --separate-stderr "${MDRENDER}" --format docx --paper a5 --reference-doc own.docx doc.md
  [[ "${status}" -eq 0 ]]
  [[ "$(zip_member doc.docx word/theme/theme1.xml)" != *'typeface="Cambria"'* ]]
  [[ "$(zip_member doc.docx word/styles.xml)" == *'w:val="0F4761"'* ]]
  [[ ! "$(zip_member doc.docx word/styles.xml)" =~ \<w:tblPr\>[[:space:]]*\<w:jc\ w:val=\"center\" ]]
}

@test "an ODT table gets a line under its header row" {
  printf '| A | B |\n|---|---|\n| 1 | 2 |\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format odt doc.md
  [[ "${status}" -eq 0 ]]
  [[ "$(zip_member doc.odt content.xml)" =~ TableHeaderRowCell\"[^\>]*\>[[:space:]]*\<style:table-cell-properties[^\>]*fo:border-bottom=\"0.5pt\ solid ]]
}

@test "a lang directive sets the HTML language" {
  render $'<!-- lang: nl -->\n\n# Titel\n'
  [[ "${status}" -eq 0 ]]
  [[ "${output}" == *'lang="nl"'* ]]
}

@test "YAML metadata wins over a lang directive" {
  render $'---\nlang: de\n---\n\n<!-- lang: nl -->\n\n# Titel\n'
  [[ "${output}" == *'lang="de"'* ]]
}

@test "--lang and --gb win over the document" {
  render $'---\nlang: de\n---\n\n# Title\n' --lang fr
  [[ "${output}" == *'lang="fr"'* ]]
  render $'<!-- lang: nl -->\n\n# Title\n' --gb
  [[ "${output}" == *'lang="en-GB"'* ]]
}

@test "header and footer directives show once in HTML, and on every printed page" {
  render $'<!-- header: Draft -->\n<!-- footer: Version 1 | | {page}/{pages} -->\n\n# Title\n\nText\n'
  [[ "${status}" -eq 0 ]]
  [[ "${output}" == *'@top-left { content: "Draft";'* ]]
  [[ "${output}" == *'@bottom-right { content: counter(page) "/" counter(pages);'* ]]
  [[ "${output}" == *'<header class="mdrender-header-footer"><span class="left">Draft</span>'* ]]
  [[ "${output}" == *'<footer class="mdrender-header-footer"><span class="left">Version 1</span>'* ]]
}

# The first heading stays the title: the footer's metadata element must not come before it.
@test "a PDF with Typst has the footer on every page, with page numbers, and keeps its title" {
  command -v typst >/dev/null || skip "typst is not installed"
  command -v pdftotext >/dev/null || skip "pdftotext is not installed"
  command -v pdfinfo >/dev/null || skip "pdfinfo is not installed"
  printf '<!-- footer: Say "hi" | | {page}/{pages} -->\n\n# Title\n\nOne\n\n<!-- newpage -->\n\nTwo\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format pdf --pdf-engine typst --output doc.pdf doc.md
  [[ "${status}" -eq 0 ]]
  run pdftotext -layout doc.pdf -
  [[ "${output}" =~ Say\ \"hi\"\ +1/2 ]]
  [[ "${output}" =~ Say\ \"hi\"\ +2/2 ]]
  run pdfinfo doc.pdf
  [[ "${output}" =~ Title:\ +Title ]]
}

@test "a PDF with WeasyPrint has the footer on every page, and not once more" {
  command -v weasyprint >/dev/null || skip "weasyprint is not installed"
  command -v pdftotext >/dev/null || skip "pdftotext is not installed"
  printf '<!-- footer: Version 1 -->\n\n# Title\n\nOne\n\n<!-- newpage -->\n\nTwo\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format pdf --pdf-engine weasyprint --output doc.pdf doc.md
  [[ "${status}" -eq 0 ]]
  [[ "$(pdftotext doc.pdf - | grep -c 'Version 1')" -eq 2 ]]
}

@test "a PDF with LaTeX has the header and footer on every page, and keeps its title" {
  command -v pdftotext >/dev/null || skip "pdftotext is not installed"
  command -v pdfinfo >/dev/null || skip "pdfinfo is not installed"
  printf '<!-- header: 50%% & more -->\n<!-- footer: Version 1 | | {page} of {pages} -->\n\n# Title\n\nOne\n\n<!-- newpage -->\n\nTwo\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format pdf --pdf-engine latex --output doc.pdf doc.md
  [[ "${status}" -eq 0 ]]
  run pdftotext -layout doc.pdf -
  [[ "${output}" =~ 50%\ \&\ more.*One.*Version\ 1\ +1\ of\ 2.*50%\ \&\ more.*Two.*Version\ 1\ +2\ of\ 2 ]]
  run pdfinfo doc.pdf
  [[ "${output}" =~ Title:\ +Title ]]
}

@test "a DOCX gets the header and footer as parts, with page fields" {
  printf '<!-- header: A & B -->\n<!-- footer: Version 1 | | {page}/{pages} -->\n\n# Title\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format docx --output doc.docx doc.md
  [[ "${status}" -eq 0 ]]
  [[ "${stderr}" != *"header-footer.lua"* ]]
  run zip_member doc.docx word/mdrender-header.xml
  [[ "${output}" == *'<w:t xml:space="preserve">A &amp; B</w:t>'* ]]
  run zip_member doc.docx word/mdrender-footer.xml
  [[ "${output}" == *'<w:t xml:space="preserve">Version 1</w:t>'* ]]
  [[ "${output}" == *'<w:instrText xml:space="preserve"> PAGE </w:instrText>'* ]]
  [[ "${output}" == *'<w:instrText xml:space="preserve"> NUMPAGES </w:instrText>'* ]]
  run zip_member doc.docx word/document.xml
  [[ "${output}" == *'<w:headerReference w:type="default" r:id="rIdMdrenderHeader"/>'* ]]
  [[ "${output}" == *'<w:footerReference w:type="default" r:id="rIdMdrenderFooter"/>'* ]]
  run zip_member doc.docx word/_rels/document.xml.rels
  [[ "${output}" == *'Id="rIdMdrenderFooter" Target="mdrender-footer.xml"'* ]]
  run zip_member doc.docx '[Content_Types].xml'
  [[ "${output}" == *'PartName="/word/mdrender-footer.xml"'* ]]
}

@test "an ODT gets the footer on its master page, and a header alone keeps the page number" {
  printf '<!-- footer: Version 1 | | {page}/{pages} -->\n\n# Title\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format odt --output doc.odt doc.md
  [[ "${status}" -eq 0 ]]
  run zip_member doc.odt styles.xml
  [[ "${output}" == *'Version 1<text:tab/><text:tab/><text:page-number text:select-page="current">1</text:page-number>/<text:page-count>1</text:page-count></text:p></style:footer>'* ]]
  printf '<!-- header: Draft -->\n\n# Title\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format odt --output doc.odt doc.md
  [[ "${status}" -eq 0 ]]
  run zip_member doc.odt styles.xml
  [[ "${output}" == *'<style:header><text:p text:style-name="MdrenderHeaderFooter'*'">Draft<text:tab/><text:tab/></text:p></style:header>'* ]]
  [[ "${output}" == *'<style:header-style><style:header-footer-properties fo:min-height="0.4in"'* ]]
  [[ "${output}" =~ \<style:footer\>.*\<text:page-number ]]
}

@test "a PDF with LibreOffice has the footer on every page" {
  command -v soffice >/dev/null || skip "LibreOffice is not installed"
  command -v pdftotext >/dev/null || skip "pdftotext is not installed"
  printf '<!-- footer: Version 1 | | {page}/{pages} -->\n\n# Title\n\nOne\n\n<!-- newpage -->\n\nTwo\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format pdf --pdf-engine libreoffice --output doc.pdf doc.md
  [[ "${status}" -eq 0 ]]
  run pdftotext -layout doc.pdf -
  [[ "${output}" =~ Version\ 1\ +1/2 ]]
  [[ "${output}" =~ Version\ 1\ +2/2 ]]
}

@test "HTML code blocks get a background and a border, and inline code a background" {
  render $'# Title\n\nSome `code`.\n\n```zsh\nls\n```\n'
  [[ "${status}" -eq 0 ]]
  # pre.sourceCode wins over pandoc's transparent .sourceCode, for a highlighted block
  [[ "${output}" == *'pre, pre.sourceCode {'* ]]
  [[ "${output}" == *':not(pre) > code {'* ]]
}

@test "HTML inline code split in a table has no padding where its parts meet" {
  render $'| Name |\n| ---- |\n| `foo-bar` |\n'
  [[ "${status}" -eq 0 ]]
  [[ "${output}" == *'<code class="break-after">foo-</code><wbr><code>bar</code>'* ]]
  [[ "${output}" == *':not(pre) > code.break-after {'* ]]
  [[ "${output}" == *'wbr + code {'* ]]
}

@test "a PDF with Typst has its code styled, for highlighted and plain blocks, and inline code" {
  command -v typst >/dev/null || skip "typst is not installed"
  printf '# Title\n\nSome `code`.\n\n```zsh\nls\n```\n\n```\nplain\n```\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format pdf --pdf-engine typst --output doc.pdf doc.md \
    -- --verbose
  [[ "${status}" -eq 0 ]]
  [[ -s doc.pdf ]]
  [[ "${stderr}" == *'style.typ'* ]]
}

@test "a PDF with LaTeX has its code blocks styled, also with only a plain block" {
  command -v xelatex >/dev/null || command -v lualatex >/dev/null || command -v tectonic >/dev/null \
    || command -v pdflatex >/dev/null || skip "LaTeX is not installed"
  printf '# Title\n\nSome `code`.\n\n```zsh\nls\n```\n\n```\nplain\n```\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format pdf --pdf-engine latex --output doc.pdf doc.md \
    -- --verbose
  [[ "${status}" -eq 0 ]]
  [[ -s doc.pdf ]]
  [[ "${stderr}" == *'code.tex'* ]]
  # Without a highlighted block, pandoc defines no Shaded environment, which must not fail.
  printf '# Title\n\n```\nplain\n```\n' > plain.md
  run --separate-stderr "${MDRENDER}" --format pdf --pdf-engine latex --output plain.pdf plain.md
  [[ "${status}" -eq 0 ]]
  [[ -s plain.pdf ]]
}

@test "DOCX and ODT code gets the background, and code blocks the border, but not with an own reference document" {
  printf '# Title\n\nSome `code`.\n\n```zsh\nls\n```\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format docx doc.md
  [[ "${status}" -eq 0 ]]
  python3 -c '
import re, sys, zipfile
styles = zipfile.ZipFile("doc.docx").read("word/styles.xml").decode()
block = re.search(r"<w:style\b[^>]*w:styleId=\"SourceCode\".*?</w:style>", styles, re.S).group(0)
inline = re.search(r"<w:style\b[^>]*w:styleId=\"VerbatimChar\".*?</w:style>", styles, re.S).group(0)
shading = r"<w:shd\b[^>]*w:fill=\"F6F6F6\""
ok = (re.search(shading, block) and re.search(r"<w:left\b[^>]*w:color=\"DDDDDD\"", block)
      and re.search(shading, inline))
sys.exit(0 if ok else 1)'
  run --separate-stderr "${MDRENDER}" --format odt doc.md
  [[ "${status}" -eq 0 ]]
  python3 -c '
import re, sys, zipfile
styles = zipfile.ZipFile("doc.odt").read("styles.xml").decode()
block = re.search(r"<style:style style:name=\"Preformatted_20_Text\".*?</style:style>", styles, re.S).group(0)
inline = re.search(r"<style:style style:name=\"Source_20_Text\".*?</style:style>", styles, re.S).group(0)
ok = ("fo:background-color=\"#f6f6f6\"" in block and "fo:border=\"0.5pt solid #dddddd\"" in block
      and "style:contextual-spacing=\"true\"" in block and "fo:background-color=\"#f6f6f6\"" in inline)
sys.exit(0 if ok else 1)'

  pandoc -o own.docx --print-default-data-file reference.docx
  run --separate-stderr "${MDRENDER}" --format docx --reference-doc own.docx doc.md
  [[ "${status}" -eq 0 ]]
  [[ "$(zip_member doc.docx word/styles.xml)" != *'F6F6F6'* ]]
}

@test "--style pandoc leaves out the mdrender style, but keeps the fixes" {
  local text=$'# Title\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\nSome `code`.\n\n```zsh\nls\n```\n'
  render "${text}" --style pandoc
  [[ "${status}" -eq 0 ]]
  [[ "${output}" != *'pre, pre.sourceCode {'* ]]

  printf '%s' "${text}" > doc.md
  run --separate-stderr "${MDRENDER}" --style pandoc --format docx doc.md
  [[ "${status}" -eq 0 ]]
  [[ "$(zip_member doc.docx word/styles.xml)" != *'F6F6F6'* ]]
  [[ "$(zip_member doc.docx word/theme/theme1.xml)" != *'typeface="Cambria"'* ]]
  # Word's compatibility setting is a fix, so it stays.
  [[ "$(zip_member doc.docx word/settings.xml)" =~ w:name=\"compatibilityMode\"[^\>]*w:val=\"15\" ]]

  run --separate-stderr "${MDRENDER}" --style pandoc --format odt doc.md
  [[ "${status}" -eq 0 ]]
  [[ "$(zip_member doc.odt styles.xml)" != *'Caladea'* ]]
  [[ "$(zip_member doc.odt styles.xml)" != *'#f6f6f6'* ]]
  # The page break style is a fix, so it stays.
  [[ "$(zip_member doc.odt styles.xml)" == *'style:name="Pagebreak"'* ]]

  if command -v typst >/dev/null; then
    run --separate-stderr "${MDRENDER}" --style pandoc --format pdf --pdf-engine typst \
      --output doc.pdf doc.md -- --verbose
    [[ "${status}" -eq 0 ]]
    [[ "${stderr}" != *'style.typ'* && "${stderr}" == *'tables.typ'* ]]
  fi
}

@test "the mdrender style highlights code with kate, which --syntax-highlighting after -- overrides" {
  local text=$'# Title\n\n```zsh\nsudo ls\n```\n'
  render "${text}"
  [[ "${status}" -eq 0 ]]
  # Kate's function color, and its white background taken away from the block
  [[ "${output}" == *'code span.fu { color: #644a9b'* ]]
  [[ "${output}" == *$'div.sourceCode {'*'background-color: transparent'* ]]
  render "${text}" --style pandoc
  [[ "${output}" != *'#644a9b'* ]]
  # Zenburn's normal text color
  render "${text}" -- --syntax-highlighting=zenburn
  [[ "${output}" == *'#dcdccc'* && "${output}" != *'#644a9b'* ]]
}

@test "DOCX token styles don't get the white background of kate, but an alert keeps its own" {
  printf '# Title\n\n```zsh\nsudo ls\n```\n' > doc.md
  run --separate-stderr "${MDRENDER}" --format docx doc.md
  [[ "${status}" -eq 0 ]]
  python3 -c '
import re, sys, zipfile
styles = zipfile.ZipFile("doc.docx").read("word/styles.xml").decode()
tokens = dict(re.findall(r"<w:style\b[^>]*w:styleId=\"(\w+Tok)\"[^>]*>(.*?)</w:style>", styles, re.S))
white = [name for name, text in tokens.items() if re.search(r"w:fill=\"ffffff\"", text, re.I)]
ok = "NormalTok" in tokens and not white and "w:shd" in tokens.get("AlertTok", "")
sys.exit(0 if ok else 1)'
}

@test "a dark HTML page gets the highlighting colors of a dark style, from pandoc" {
  local text=$'# Title\n\n```zsh\nls\n```\n'
  render "${text}" --dark
  [[ "${status}" -eq 0 ]]
  # Breeze Dark's normal text color, on screen only, so printing stays light
  [[ "${output}" =~ @media\ screen\ \{[[:space:]]*code\ span\ \{\ color:\ \#cfcfc2 ]]
  render "${text}" --theme system
  [[ "${output}" =~ prefers-color-scheme:\ dark\)\ \{[[:space:]]*code\ span\ \{\ color:\ \#cfcfc2 ]]
  render "${text}" --dark --style pandoc
  [[ "${output}" == *'#cfcfc2'* ]]
  render "${text}"
  [[ "${output}" != *'#cfcfc2'* ]]
}

@test "an unknown style fails" {
  render $'# Title\n' --style fancy
  [[ "${status}" -eq 1 ]]
  [[ "${stderr}" == "mdrender: unsupported style fancy (use mdrender or pandoc)" ]]
}

@test "--link-ext rewrites relative .md links, and leaves web links alone" {
  local text=$'# Title\n\n[other](other.md#part) and [web](https://example.com/page.md)\n'
  render "${text}" --link-ext
  [[ "${output}" == *'href="other.html#part"'* ]]
  [[ "${output}" == *'href="https://example.com/page.md"'* ]]
  render "${text}"
  [[ "${output}" == *'href="other.md#part"'* ]]
}

@test "input from stdin goes to stdout" {
  run --separate-stderr bash -c "printf '# Title\n' | '${MDRENDER}'"
  [[ "${status}" -eq 0 ]]
  [[ "${output}" == *"<title>Title</title>"* ]]
  [[ -z "${stderr}" ]]
}

@test "a file is written next to its input, and reported" {
  mkdir notes
  printf '# Title\n' > notes/plan.md
  run --separate-stderr "${MDRENDER}" notes/plan.md
  [[ "${status}" -eq 0 ]]
  [[ "${stderr}" == "mdrender: wrote notes/plan.html" ]]
  grep -q "<title>Title</title>" notes/plan.html
}
