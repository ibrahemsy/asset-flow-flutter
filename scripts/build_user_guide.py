#!/usr/bin/env python3
"""Create a polished Arabic right-to-left Word version of the Asset Flow user guide."""
from pathlib import Path
import re
from docx import Document
from docx.shared import Cm, Pt, RGBColor
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.enum.table import WD_TABLE_ALIGNMENT, WD_CELL_VERTICAL_ALIGNMENT
from docx.oxml import OxmlElement
from docx.oxml.ns import qn

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "USER_GUIDE_AR.md"
OUT = ROOT / "build" / "Asset_Flow_User_Guide_AR.docx"
FONT = "Noto Naskh Arabic"
NAVY, TEAL, GOLD = "17324D", "087E8B", "C89B3C"
PALE, PALE2, MID, WHITE = "EAF1F6", "F6F8FA", "526477", "FFFFFF"

def rtl(p, align=WD_ALIGN_PARAGRAPH.RIGHT):
    p.alignment = align
    pp = p._p.get_or_add_pPr()
    b = pp.find(qn("w:bidi"))
    if b is None:
        b = OxmlElement("w:bidi")
        pp.append(b)
    b.set(qn("w:val"), "1")

def font(run, size=10.8, bold=None, color=None, italic=None):
    run.font.name = FONT
    rp = run._element.get_or_add_rPr()
    rf = rp.rFonts
    if rf is None:
        rf = OxmlElement("w:rFonts")
        rp.insert(0, rf)
    for k in ("ascii", "hAnsi", "cs", "eastAsia"):
        rf.set(qn("w:" + k), FONT)
    rr = rp.find(qn("w:rtl"))
    if rr is None:
        rr = OxmlElement("w:rtl")
        rp.append(rr)
    rr.set(qn("w:val"), "1")
    run.font.size = Pt(size)
    if bold is not None:
        run.bold = bold
    if italic is not None:
        run.italic = italic
    if color:
        run.font.color.rgb = RGBColor.from_string(color)

def inline(p, text, size=10.8, color=None):
    tick = chr(96)
    pattern = re.compile(r"(\*\*.*?\*\*|\*[^*]+\*|" + re.escape(tick) + r"[^" + re.escape(tick) + r"]+" + re.escape(tick) + r")")
    pos = 0
    for m in pattern.finditer(text):
        if m.start() > pos:
            font(p.add_run(text[pos:m.start()]), size, color=color)
        token = m.group(0)
        if token.startswith("**"):
            font(p.add_run(token[2:-2]), size, bold=True, color=NAVY)
        elif token.startswith(tick):
            font(p.add_run(token[1:-1]), size - 0.5, color=TEAL)
        else:
            font(p.add_run(token[1:-1]), size, italic=True, color=color)
        pos = m.end()
    if pos < len(text):
        font(p.add_run(text[pos:]), size, color=color)

def shading(cell, fill):
    pr = cell._tc.get_or_add_tcPr()
    sh = OxmlElement("w:shd")
    sh.set(qn("w:fill"), fill)
    pr.append(sh)

def cell_margins(cell):
    pr = cell._tc.get_or_add_tcPr()
    mar = OxmlElement("w:tcMar")
    for side, value in (("top", 90), ("start", 100), ("bottom", 90), ("end", 100)):
        node = OxmlElement("w:" + side)
        node.set(qn("w:w"), str(value))
        node.set(qn("w:type"), "dxa")
        mar.append(node)
    pr.append(mar)

def heading(doc, text, level):
    p = doc.add_paragraph()
    rtl(p)
    p.paragraph_format.keep_with_next = True
    p.paragraph_format.space_before = Pt(14 if level == 1 else 9)
    p.paragraph_format.space_after = Pt(5)
    size = {1: 17, 2: 13.5, 3: 11.5}[level]
    color = {1: NAVY, 2: TEAL, 3: MID}[level]
    font(p.add_run(text.strip()), size, bold=True, color=color)
    if level == 1:
        pb = OxmlElement("w:pBdr")
        edge = OxmlElement("w:bottom")
        edge.set(qn("w:val"), "single")
        edge.set(qn("w:sz"), "10")
        edge.set(qn("w:space"), "4")
        edge.set(qn("w:color"), TEAL)
        pb.append(edge)
        p._p.get_or_add_pPr().append(pb)
    return p

def table_block(doc, lines):
    rows = []
    for line in lines:
        cells = [x.strip() for x in line.strip().strip("|").split("|")]
        if cells and all(re.fullmatch(r":?-{3,}:?", x.replace(" ", "")) for x in cells):
            continue
        rows.append(cells)
    if not rows:
        return
    n = max(len(x) for x in rows)
    t = doc.add_table(rows=0, cols=n)
    t.alignment = WD_TABLE_ALIGNMENT.CENTER
    t.autofit = True
    bidi = OxmlElement("w:bidiVisual")
    bidi.set(qn("w:val"), "1")
    t._tbl.tblPr.append(bidi)
    borders = OxmlElement("w:tblBorders")
    for edge in ("top", "left", "bottom", "right", "insideH", "insideV"):
        e = OxmlElement("w:" + edge)
        e.set(qn("w:val"), "single")
        e.set(qn("w:sz"), "4")
        e.set(qn("w:color"), "D6E0E8")
        borders.append(e)
    t._tbl.tblPr.append(borders)
    for ri, row in enumerate(rows):
        cells = t.add_row().cells
        for ci in range(n):
            c = cells[ci]
            c.vertical_alignment = WD_CELL_VERTICAL_ALIGNMENT.CENTER
            cell_margins(c)
            if ri == 0:
                shading(c, NAVY)
            else:
                shading(c, PALE if ri % 2 == 0 else PALE2)
            p = c.paragraphs[0]
            rtl(p)
            p.paragraph_format.space_after = Pt(0)
            inline(p, row[ci] if ci < len(row) else "", 8.2 if n >= 5 else 9.0, WHITE if ri == 0 else None)
            if ri == 0:
                for rr in p.runs:
                    rr.bold = True
    doc.add_paragraph().paragraph_format.space_after = Pt(2)

def body(doc, text, kind="normal"):
    p = doc.add_paragraph()
    rtl(p)
    p.paragraph_format.space_after = Pt(4)
    p.paragraph_format.line_spacing = 1.12
    if kind == "bullet":
        p.paragraph_format.right_indent = Cm(0.35)
        inline(p, "•  " + text, 10.4)
    elif kind == "quote":
        p.paragraph_format.right_indent = Cm(0.4)
        p.paragraph_format.left_indent = Cm(0.4)
        p.paragraph_format.space_before = Pt(4)
        p.paragraph_format.space_after = Pt(8)
        sh = OxmlElement("w:shd")
        sh.set(qn("w:fill"), "EEF5F7")
        p._p.get_or_add_pPr().append(sh)
        inline(p, text, 10.1, MID)
    else:
        inline(p, text, 10.6)
    return p

def page_field(p):
    r = p.add_run()
    font(r, 8.5, color=MID)
    begin = OxmlElement("w:fldChar")
    begin.set(qn("w:fldCharType"), "begin")
    instr = OxmlElement("w:instrText")
    instr.set(qn("xml:space"), "preserve")
    instr.text = " PAGE "
    end = OxmlElement("w:fldChar")
    end.set(qn("w:fldCharType"), "end")
    r._r.extend([begin, instr, end])

def setup(doc):
    sec = doc.sections[0]
    sec.page_width, sec.page_height = Cm(21), Cm(29.7)
    sec.top_margin, sec.bottom_margin = Cm(1.9), Cm(1.8)
    sec.left_margin, sec.right_margin = Cm(1.8), Cm(1.8)
    sec.header_distance, sec.footer_distance = Cm(0.8), Cm(0.8)
    sec.different_first_page_header_footer = True
    normal = doc.styles["Normal"]
    normal.font.name = FONT
    normal.font.size = Pt(10.6)
    normal.font.color.rgb = RGBColor.from_string("253746")
    normal.paragraph_format.space_after = Pt(4)
    for name in ("Title", "Subtitle", "Heading 1", "Heading 2", "Heading 3"):
        st = doc.styles[name]
        st.font.name = FONT
        st._element.rPr.rFonts.set(qn("w:cs"), FONT)
    hp = sec.header.paragraphs[0]
    rtl(hp)
    font(hp.add_run("Asset Flow  |  دليل إدارة الأصول والعهدة"), 8.5, color=MID)
    fp = sec.footer.paragraphs[0]
    rtl(fp, WD_ALIGN_PARAGRAPH.CENTER)
    font(fp.add_run("دليل المستخدم التشغيلي  •  صفحة "), 8.5, color=MID)
    page_field(fp)

def cover_and_toc(doc, lines):
    p = doc.add_paragraph()
    rtl(p, WD_ALIGN_PARAGRAPH.CENTER)
    p.paragraph_format.space_before = Pt(86)
    font(p.add_run("دليل المستخدم التشغيلي"), 27, bold=True, color=NAVY)
    p = doc.add_paragraph()
    rtl(p, WD_ALIGN_PARAGRAPH.CENTER)
    p.paragraph_format.space_before = Pt(8)
    font(p.add_run("نظام إدارة الأصول والعهدة"), 20, bold=True, color=TEAL)
    p = doc.add_paragraph()
    rtl(p, WD_ALIGN_PARAGRAPH.CENTER)
    font(p.add_run("Asset Flow"), 14, bold=True, color=GOLD)
    p = doc.add_paragraph()
    rtl(p, WD_ALIGN_PARAGRAPH.CENTER)
    p.paragraph_format.space_before = Pt(42)
    font(p.add_run("دليل تفصيلي للإجراءات اليومية وإدارة الأجهزة والعهدة والحركات والصيانة والتقارير"), 11.5, color=MID)
    p = doc.add_paragraph()
    rtl(p, WD_ALIGN_PARAGRAPH.CENTER)
    p.paragraph_format.space_before = Pt(56)
    font(p.add_run("الجهة: دائرة الاتصالات — وزارة الطوارئ وإدارة الكوارث"), 11, bold=True, color=NAVY)
    p = doc.add_paragraph()
    rtl(p, WD_ALIGN_PARAGRAPH.CENTER)
    font(p.add_run("الفئة المستهدفة: رئيس الدائرة، الفنيون، وموظفو الجرد وإدارة العهدة"), 10, color=MID)
    p = doc.add_paragraph()
    rtl(p, WD_ALIGN_PARAGRAPH.CENTER)
    p.paragraph_format.space_before = Pt(76)
    font(p.add_run("نسخة تشغيلية موسّعة"), 11, bold=True, color=TEAL)
    doc.add_page_break()

    heading(doc, "دليل المحتويات", 1)
    titles = []
    found = set()
    for line in lines:
        if line.startswith("# "):
            title = line[2:].strip()
            if (re.match(r"^\\d+\\.\\s", title) or title.startswith(("الفصل ", "القسم ", "الملحق "))) and title not in found:
                found.add(title)
                titles.append(title)

    toc = doc.add_table(rows=0, cols=2)
    toc.alignment = WD_TABLE_ALIGNMENT.CENTER
    toc.autofit = True
    bidi = OxmlElement("w:bidiVisual")
    bidi.set(qn("w:val"), "1")
    toc._tbl.tblPr.append(bidi)
    borders = OxmlElement("w:tblBorders")
    for edge in ("top", "left", "bottom", "right", "insideH", "insideV"):
        node = OxmlElement("w:" + edge)
        node.set(qn("w:val"), "nil")
        borders.append(node)
    toc._tbl.tblPr.append(borders)
    for i in range(0, len(titles), 2):
        cells = toc.add_row().cells
        for col in range(2):
            title = titles[i + col] if i + col < len(titles) else ""
            cell = cells[col]
            cell_margins(cell)
            p = cell.paragraphs[0]
            rtl(p)
            p.paragraph_format.space_after = Pt(0)
            p.paragraph_format.space_before = Pt(0)
            p.paragraph_format.line_spacing = 1.0
            inline(p, ("◦  " + title) if title else "", 8.6, NAVY)
    doc.add_page_break()

def main():
    lines = SOURCE.read_text(encoding="utf-8").splitlines()
    doc = Document()
    setup(doc)
    cover_and_toc(doc, lines)
    body_lines = []
    for line in lines:
        s = line.strip()
        if s.startswith("# دليل الاستخدام التشغيلي التفصيلي") or s.startswith("## نظام إدارة الأصول والعهدة"):
            continue
        if s.startswith("**الجهة:**") or s.startswith("**الفئة المستهدفة:**") or s == "---":
            continue
        body_lines.append(line)

    i = 0
    while i < len(body_lines):
        s = body_lines[i].strip()
        if not s:
            i += 1
            continue
        if s.startswith("|"):
            block = []
            while i < len(body_lines) and body_lines[i].strip().startswith("|"):
                block.append(body_lines[i].strip())
                i += 1
            table_block(doc, block)
            continue
        if s.startswith("### "):
            heading(doc, s[4:], 3); i += 1; continue
        if s.startswith("## "):
            heading(doc, s[3:], 2); i += 1; continue
        if s.startswith("# "):
            heading(doc, s[2:], 1); i += 1; continue
        if s.startswith("> "):
            body(doc, s[2:], "quote"); i += 1; continue
        if s.startswith("- [ ] ") or s.startswith("- [x] "):
            body(doc, ("☐  " if "[ ]" in s[:7] else "☑  ") + s[6:], "bullet"); i += 1; continue
        if s.startswith(("- ", "* ", "+ ")):
            body(doc, s[2:], "bullet"); i += 1; continue
        if re.match(r"^\d+\.\s+", s):
            body(doc, s, "normal"); i += 1; continue
        if s in ("---", "***", "___"):
            i += 1
            continue
        parts = [s]
        i += 1
        while i < len(body_lines):
            nxt = body_lines[i].strip()
            if (not nxt or nxt.startswith(("#", "|", ">", "- ", "* ", "+ ")) or
                re.match(r"^\d+\.\s+", nxt) or nxt in ("---", "***", "___")):
                break
            parts.append(nxt)
            i += 1
        body(doc, " ".join(parts))

    OUT.parent.mkdir(parents=True, exist_ok=True)
    doc.core_properties.title = "دليل المستخدم التشغيلي - Asset Flow"
    doc.core_properties.subject = "شرح تفصيلي لنظام إدارة الأصول والعهدة"
    doc.core_properties.author = "دائرة الاتصالات - وزارة الطوارئ وإدارة الكوارث"
    doc.save(OUT)
    print(f"Created {OUT} ({OUT.stat().st_size} bytes)")

if __name__ == "__main__":
    main()
