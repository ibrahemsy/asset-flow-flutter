#!/usr/bin/env python3
"""Build the Arabic local Asset Flow guide as a formatted RTL DOCX."""
from pathlib import Path
import re
from docx import Document
from docx.shared import Cm, Pt, RGBColor
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.enum.table import WD_TABLE_ALIGNMENT, WD_CELL_VERTICAL_ALIGNMENT
from docx.oxml import OxmlElement
from docx.oxml.ns import qn

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "docs" / "LOCAL_ONLY_USER_GUIDE_AR.md"
OUT = ROOT / "build" / "Asset_Flow_Local_User_Guide_AR.docx"
FONT = "Noto Naskh Arabic"
NAVY, TEAL, GOLD = "17324D", "087E8B", "C89B3C"
PALE, PALE2, MID, WHITE = "EAF1F6", "F6F8FA", "526477", "FFFFFF"

def rtl(p, centered=False):
    p.alignment = WD_ALIGN_PARAGRAPH.CENTER if centered else WD_ALIGN_PARAGRAPH.RIGHT
    pp = p._p.get_or_add_pPr()
    node = pp.find(qn("w:bidi"))
    if node is None:
        node = OxmlElement("w:bidi")
        pp.append(node)
    node.set(qn("w:val"), "1")

def set_font(run, size=10.0, bold=None, color=None, italic=None):
    run.font.name = FONT
    rp = run._element.get_or_add_rPr()
    rf = rp.rFonts
    if rf is None:
        rf = OxmlElement("w:rFonts")
        rp.insert(0, rf)
    for key in ("ascii", "hAnsi", "cs", "eastAsia"):
        rf.set(qn("w:" + key), FONT)
    flag = rp.find(qn("w:rtl"))
    if flag is None:
        flag = OxmlElement("w:rtl")
        rp.append(flag)
    flag.set(qn("w:val"), "1")
    run.font.size = Pt(size)
    if bold is not None: run.bold = bold
    if italic is not None: run.italic = italic
    if color: run.font.color.rgb = RGBColor.from_string(color)

def inline(p, value, size=10.0, color=None):
    tick = chr(96)
    pattern = re.compile(r"(\*\*.*?\*\*|" + re.escape(tick) + r"[^" + re.escape(tick) + r"]+" + re.escape(tick) + r"|\*[^*]+\*)")
    pos = 0
    for m in pattern.finditer(value):
        if m.start() > pos: set_font(p.add_run(value[pos:m.start()]), size, color=color)
        token = m.group(0)
        if token.startswith("**"): set_font(p.add_run(token[2:-2]), size, bold=True, color=NAVY)
        elif token.startswith(tick): set_font(p.add_run(token[1:-1]), size - 0.3, color=TEAL)
        else: set_font(p.add_run(token[1:-1]), size, italic=True, color=color)
        pos = m.end()
    if pos < len(value): set_font(p.add_run(value[pos:]), size, color=color)

def shade(cell, fill):
    sh = OxmlElement("w:shd")
    sh.set(qn("w:fill"), fill)
    cell._tc.get_or_add_tcPr().append(sh)

def margins(cell):
    mar = OxmlElement("w:tcMar")
    for side, val in (("top", 80), ("start", 95), ("bottom", 80), ("end", 95)):
        el = OxmlElement("w:" + side)
        el.set(qn("w:w"), str(val))
        el.set(qn("w:type"), "dxa")
        mar.append(el)
    cell._tc.get_or_add_tcPr().append(mar)

def add_heading(doc, title, level):
    p = doc.add_paragraph()
    rtl(p)
    p.paragraph_format.keep_with_next = True
    p.paragraph_format.space_before = Pt(13 if level == 1 else 8)
    p.paragraph_format.space_after = Pt(5)
    size = {1: 15.5, 2: 12.2, 3: 10.8}[level]
    color = {1: NAVY, 2: TEAL, 3: MID}[level]
    set_font(p.add_run(title), size, bold=True, color=color)
    if level == 1:
        border = OxmlElement("w:pBdr")
        edge = OxmlElement("w:bottom")
        edge.set(qn("w:val"), "single")
        edge.set(qn("w:sz"), "9")
        edge.set(qn("w:space"), "3")
        edge.set(qn("w:color"), TEAL)
        border.append(edge)
        p._p.get_or_add_pPr().append(border)

def add_table(doc, source):
    parsed = []
    for line in source:
        cells = [x.strip() for x in line.strip().strip("|").split("|")]
        if cells and all(re.fullmatch(r":?-{3,}:?", x.replace(" ", "")) for x in cells): continue
        parsed.append(cells)
    if not parsed: return
    count = max(map(len, parsed))
    table = doc.add_table(rows=0, cols=count)
    table.alignment = WD_TABLE_ALIGNMENT.CENTER
    table.autofit = True
    bidi = OxmlElement("w:bidiVisual")
    bidi.set(qn("w:val"), "1")
    table._tbl.tblPr.append(bidi)
    borders = OxmlElement("w:tblBorders")
    for side in ("top","left","bottom","right","insideH","insideV"):
        edge = OxmlElement("w:" + side)
        edge.set(qn("w:val"), "single")
        edge.set(qn("w:sz"), "4")
        edge.set(qn("w:color"), "D6E0E8")
        borders.append(edge)
    table._tbl.tblPr.append(borders)
    for ri, row in enumerate(parsed):
        cells = table.add_row().cells
        for ci, cell in enumerate(cells):
            cell.vertical_alignment = WD_CELL_VERTICAL_ALIGNMENT.CENTER
            margins(cell)
            shade(cell, NAVY if ri == 0 else (PALE if ri % 2 == 0 else PALE2))
            p = cell.paragraphs[0]
            rtl(p)
            p.paragraph_format.space_after = Pt(0)
            inline(p, row[ci] if ci < len(row) else "", 8.0 if count >= 6 else 8.7, WHITE if ri == 0 else None)
            if ri == 0:
                for run in p.runs: run.bold = True
    doc.add_paragraph().paragraph_format.space_after = Pt(1)

def body(doc, value, kind="normal"):
    p = doc.add_paragraph()
    rtl(p)
    p.paragraph_format.space_after = Pt(4)
    p.paragraph_format.line_spacing = 1.08
    if kind == "bullet":
        p.paragraph_format.right_indent = Cm(0.3)
        p.paragraph_format.first_line_indent = Cm(-0.18)
        inline(p, "•  " + value, 9.7)
    elif kind == "quote":
        p.paragraph_format.right_indent = Cm(0.35)
        p.paragraph_format.left_indent = Cm(0.35)
        p.paragraph_format.space_before = Pt(3)
        p.paragraph_format.space_after = Pt(7)
        sh = OxmlElement("w:shd")
        sh.set(qn("w:fill"), "EEF5F7")
        p._p.get_or_add_pPr().append(sh)
        inline(p, value, 9.4, MID)
    else:
        inline(p, value, 9.9)
    return p

def page_number(p):
    run = p.add_run()
    set_font(run, 8.2, color=MID)
    begin = OxmlElement("w:fldChar"); begin.set(qn("w:fldCharType"), "begin")
    instr = OxmlElement("w:instrText"); instr.set(qn("xml:space"), "preserve"); instr.text = " PAGE "
    end = OxmlElement("w:fldChar"); end.set(qn("w:fldCharType"), "end")
    run._r.extend([begin, instr, end])

def configure(doc):
    sec = doc.sections[0]
    sec.page_width, sec.page_height = Cm(21), Cm(29.7)
    sec.top_margin, sec.bottom_margin = Cm(1.8), Cm(1.7)
    sec.left_margin, sec.right_margin = Cm(1.7), Cm(1.7)
    sec.header_distance, sec.footer_distance = Cm(0.75), Cm(0.75)
    sec.different_first_page_header_footer = True
    normal = doc.styles["Normal"]
    normal.font.name = FONT
    normal.font.size = Pt(9.9)
    normal.font.color.rgb = RGBColor.from_string("263746")
    for name in ("Title","Subtitle","Heading 1","Heading 2","Heading 3"):
        style = doc.styles[name]
        style.font.name = FONT
        if style._element.rPr is not None and style._element.rPr.rFonts is not None:
            style._element.rPr.rFonts.set(qn("w:cs"), FONT)
    h = sec.header.paragraphs[0]
    rtl(h)
    set_font(h.add_run("Asset Flow  |  دليل التشغيل المحلي لإدارة الأصول والعهدة"), 8.1, color=MID)
    f = sec.footer.paragraphs[0]
    rtl(f, centered=True)
    set_font(f.add_run("مرشح Windows المحلي  •  صفحة "), 8.1, color=MID)
    page_number(f)

def cover(doc, lines):
    p = doc.add_paragraph()
    rtl(p, centered=True)
    p.paragraph_format.space_before = Pt(78)
    set_font(p.add_run("دليل استخدام Asset Flow"), 26, bold=True, color=NAVY)
    p = doc.add_paragraph()
    rtl(p, centered=True)
    p.paragraph_format.space_before = Pt(8)
    set_font(p.add_run("إدارة الأصول والعهدة — الإصدار المحلي"), 18, bold=True, color=TEAL)
    p = doc.add_paragraph()
    rtl(p, centered=True)
    set_font(p.add_run("Windows x64  |  SQLite محلية مشفّرة"), 12, bold=True, color=GOLD)
    p = doc.add_paragraph()
    rtl(p, centered=True)
    p.paragraph_format.space_before = Pt(32)
    set_font(p.add_run("الأصول والعهدة والمخزون والصيانة والشبكات والتقارير والنسخ الاحتياطي"), 11, color=MID)
    p = doc.add_paragraph()
    rtl(p, centered=True)
    p.paragraph_format.space_before = Pt(40)
    set_font(p.add_run("الفرع المرجعي: feature/asset-flow-ui-release-acceptance"), 9.5, color=NAVY)
    p = doc.add_paragraph()
    rtl(p, centered=True)
    set_font(p.add_run("التشغيل المحلي لا يتطلب اتصالاً بالإنترنت؛ خادم .NET اختياري."), 10, color=MID)
    p = doc.add_paragraph()
    rtl(p, centered=True)
    p.paragraph_format.space_before = Pt(55)
    set_font(p.add_run("مرشح مراجعة وقبول — لا يعني اكتمال القبول الميداني"), 9.5, bold=True, color=TEAL)
    doc.add_page_break()

    add_heading(doc, "فهرس المحتويات", 1)
    titles = [re.sub(r"^##\s+", "", line.strip()) for line in lines if re.match(r"^##\s+\d+\.", line.strip())]
    table = doc.add_table(rows=0, cols=2)
    table.alignment = WD_TABLE_ALIGNMENT.CENTER
    bidi = OxmlElement("w:bidiVisual"); bidi.set(qn("w:val"), "1"); table._tbl.tblPr.append(bidi)
    for i in range(0, len(titles), 2):
        cells = table.add_row().cells
        for j in range(2):
            margins(cells[j])
            p = cells[j].paragraphs[0]
            rtl(p)
            p.paragraph_format.space_after = Pt(1)
            title = titles[i+j] if i+j < len(titles) else ""
            inline(p, ("•  " + title) if title else "", 8.5, NAVY)
    doc.add_page_break()

def main():
    if not SOURCE.exists(): raise SystemExit(f"Missing source: {SOURCE}")
    lines = SOURCE.read_text(encoding="utf-8").splitlines()
    doc = Document()
    configure(doc)
    cover(doc, lines)
    i = 0
    while i < len(lines):
        s = lines[i].strip()
        if not s or s == "---":
            i += 1; continue
        if s.startswith("|"):
            block = []
            while i < len(lines) and lines[i].strip().startswith("|"):
                block.append(lines[i].strip()); i += 1
            add_table(doc, block); continue
        if s.startswith("### "):
            add_heading(doc, s[4:], 3); i += 1; continue
        if s.startswith("## "):
            add_heading(doc, s[3:], 1); i += 1; continue
        if s.startswith("# دليل استخدام Asset Flow"):
            i += 1; continue
        if s.startswith("# "):
            add_heading(doc, s[2:], 1); i += 1; continue
        if s.startswith("> "):
            body(doc, s[2:], "quote"); i += 1; continue
        if s.startswith("- [ ] ") or s.startswith("- [x] "):
            body(doc, ("☐  " if "[ ]" in s[:7] else "☑  ") + s[6:], "bullet"); i += 1; continue
        if s.startswith(("- ", "* ", "+ ")):
            body(doc, s[2:], "bullet"); i += 1; continue
        if re.match(r"^\d+\.\s+", s):
            body(doc, s, "normal"); i += 1; continue
        parts = [s]; i += 1
        while i < len(lines):
            nxt = lines[i].strip()
            if not nxt or nxt == "---" or nxt.startswith(("#","|",">","- ","* ","+ ")) or re.match(r"^\d+\.\s+", nxt):
                break
            parts.append(nxt); i += 1
        body(doc, " ".join(parts))
    OUT.parent.mkdir(parents=True, exist_ok=True)
    doc.core_properties.title = "دليل استخدام Asset Flow — الإصدار المحلي"
    doc.core_properties.subject = "دليل مطابق لواجهات مرشح Asset Flow المحلي"
    doc.core_properties.author = "Asset Flow"
    doc.save(OUT)
    print(f"Created {OUT} ({OUT.stat().st_size} bytes)")

if __name__ == "__main__":
    main()
