from fpdf import FPDF
from datetime import datetime

class ReportPDF(FPDF):
    def header(self):
        self.set_font("Helvetica", "B", 16)
        self.set_text_color(26, 82, 118)
        self.cell(0, 10, "Nuovi Lotti - Prezzi di Vendita", new_x="LMARGIN", new_y="NEXT", align="C")
        self.set_font("Helvetica", "", 9)
        self.set_text_color(100, 100, 100)
        self.cell(0, 6, f"Report generato il {datetime.now():%d/%m/%Y} alle {datetime.now():%H:%M}", new_x="LMARGIN", new_y="NEXT", align="C")
        self.line(10, self.get_y() + 2, 200, self.get_y() + 2)
        self.ln(6)

    def footer(self):
        self.set_y(-15)
        self.set_font("Helvetica", "I", 8)
        self.set_text_color(150, 150, 150)
        self.cell(0, 10, f"Pagina {self.page_no()}/{{nb}}", align="C")

# ── Data ──────────────────────────────────────────────────────────
# (item, lot, prezzo_vecchio, prezzo_nuovo, date, doc, cliente, motivo)
rows = [
    ("SER10VUOT030CA",   "V2037425", 10.80, 10.80, "25-05-2026",
     "MVS26007464", "BENESSERE NATURALE DI PARISI D.SSA CARMELA", "Nuovo lotto"),
    ("SERCICAT10G01",    "A0216526", 13.90, 13.90, "25-05-2026",
     "MVS26007482", "ERBORISTERIA ANTICHI RIMEDI DI MARTIN MARINA", "Nuovo lotto"),
    ("SERCISTPLUS90G01", "V1119326", 28.90, 28.90, "25-05-2026",
     "MVS26007473", "ERB. ERBA DEL CIELO DI STELLINA MARASTONI", "Nuovo lotto"),
    ("SERIFIENGREME60T", "V0121526", 15.90, 15.90, "25-05-2026",
     "MVS26007468", "L'IRIDE ERBORISTERIA DI FURLAN VANNI", "Nuovo lotto"),
]

# Column definitions (key, label, width) — total = 190
columns = [
    ("item",          "Articolo",     24),
    ("lot",           "Lotto",        18),
    ("prezzo_vecchio","Pr. vecchio",  20),
    ("prezzo_nuovo",  "Pr. nuovo",    20),
    ("date",          "Vendita",      18),
    ("doc",           "Documento",    22),
    ("cliente",       "Cliente",      44),
    ("motivo",        "Motivo",       24),
]

def get_col_widths():
    return [c[2] for c in columns]

# ── Build PDF ─────────────────────────────────────────────────────
pdf = ReportPDF()
pdf.alias_nb_pages()
pdf.set_auto_page_break(auto=True, margin=20)
pdf.add_page()

line_h = 4.5
table_width = sum(get_col_widths())
x_start = pdf.l_margin

# ── Table header ──────────────────────────────────────────────────
pdf.set_font("Helvetica", "B", 8)
pdf.set_fill_color(46, 134, 193)
pdf.set_text_color(255, 255, 255)
x = x_start
for _, label, w in columns:
    pdf.cell(w, 8, label, border=1, align="C", fill=True)
    x += w
pdf.ln()

# ── Table rows ────────────────────────────────────────────────────
col_widths = get_col_widths()
# Widths for cell() text areas (col_width - 2 for padding)
cell_text_w = [max(1, w - 2) for w in col_widths]

for i, (item, lot, old_price, new_price, date, doc, cliente, motivo) in enumerate(rows):
    pdf.set_font("Helvetica", "", 7.5)

    # Calculate how many lines the cliente name needs
    cliente_width = col_widths[6]  # 44mm
    cliente_lines = pdf.multi_cell(cliente_width - 2, line_h, cliente, dry_run=True, output="LINES")
    num_cliente_lines = len(cliente_lines)
    row_h = max(7, num_cliente_lines * line_h + 1)

    y_start = pdf.get_y()

    # Page break
    if y_start + row_h > pdf.h - 25:
        pdf.add_page()
        # Re-draw header
        pdf.set_font("Helvetica", "B", 8)
        pdf.set_fill_color(46, 134, 193)
        pdf.set_text_color(255, 255, 255)
        x = x_start
        for _, label, w in columns:
            pdf.cell(w, 8, label, border=1, align="C", fill=True)
            x += w
        pdf.ln()
        y_start = pdf.get_y()

    # ── Row background ──
    fill_color = (234, 244, 251) if i % 2 == 0 else (255, 255, 255)
    pdf.set_fill_color(*fill_color)
    pdf.rect(x_start, y_start, table_width, row_h, "F")

    # ── Cell borders ──
    pdf.set_draw_color(180, 180, 180)
    x = x_start
    for _, _, w in columns:
        pdf.rect(x, y_start, w, row_h)
        x += w

    # ── Cell content ──
    x = x_start

    # Articolo
    pdf.set_text_color(0, 0, 0)
    pdf.set_font("Helvetica", "", 7.5)
    pdf.set_xy(x + 1, y_start + (row_h - 7) / 2)
    pdf.cell(cell_text_w[0], 7, item, align="C")
    x += col_widths[0]

    # Lotto
    pdf.set_xy(x + 1, y_start + (row_h - 7) / 2)
    pdf.cell(cell_text_w[1], 7, lot, align="C")
    x += col_widths[1]

    # Prezzo vecchio
    pdf.set_xy(x + 1, y_start + (row_h - 7) / 2)
    pdf.cell(cell_text_w[2], 7, f"{old_price:.2f} EUR", align="C")
    x += col_widths[2]

    # Prezzo nuovo (bold, green)
    pdf.set_text_color(0, 128, 0)
    pdf.set_font("Helvetica", "B", 7.5)
    pdf.set_xy(x + 1, y_start + (row_h - 7) / 2)
    pdf.cell(cell_text_w[3], 7, f"{new_price:.2f} EUR", align="C")
    pdf.set_text_color(0, 0, 0)
    pdf.set_font("Helvetica", "", 7.5)
    x += col_widths[3]

    # Date
    pdf.set_xy(x + 1, y_start + (row_h - 7) / 2)
    pdf.cell(cell_text_w[4], 7, date, align="C")
    x += col_widths[4]

    # Documento
    pdf.set_xy(x + 1, y_start + (row_h - 7) / 2)
    pdf.cell(cell_text_w[5], 7, doc, align="C")
    x += col_widths[5]

    # Cliente (multi-line, centered vertically)
    cliente_y = y_start + (row_h - num_cliente_lines * line_h) / 2
    pdf.set_xy(x + 1, cliente_y)
    pdf.multi_cell(cell_text_w[6], line_h, cliente, align="L", border=0)
    x += col_widths[6]

    # Motivo
    pdf.set_xy(x + 1, y_start + (row_h - 7) / 2)
    pdf.cell(cell_text_w[7], 7, motivo, align="C")
    # x += col_widths[7]  -- not needed, last column

    # Position cursor for next row
    pdf.set_y(y_start + row_h)
    pdf.set_x(x_start)

# ── Summary line ──────────────────────────────────────────────────
pdf.ln(6)
pdf.set_font("Helvetica", "I", 9)
pdf.set_text_color(80, 80, 80)
pdf.cell(0, 6, f"Totale: {len(rows)} nuovi lotti rilevati.", new_x="LMARGIN", new_y="NEXT")

# ── Output ─────────────────────────────────────────────────────────
output_path = r"C:\Sviluppo\automazione-prezzi\report_nuovi_lotti.pdf"
pdf.output(output_path)
print(f"PDF salvato: {output_path}")
