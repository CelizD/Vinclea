import { clean, type Report } from "./table";

/** Minimal PDF 1.4: A4 landscape, standard Helvetica (WinAnsi), a header per page and a table that paginates. No scripts, no links, no embedded files. */
const W = 842, H = 595, MARGIN = 36, FONT = 8.5, LEAD = 13;

/** Characters outside Latin-1 become "?" so the byte stream is always valid; accents survive. */
function encode(value: string): string {
  let out = "";
  for (const ch of clean(value).replace(/\n/g, " ")) {
    const code = ch.codePointAt(0)!;
    out += ch === "(" || ch === ")" || ch === "\\" ? "\\" + ch : code < 256 ? ch : "?";
  }
  return out;
}

export function reportToPdf(report: Report): Buffer {
  const usable = W - 2 * MARGIN;
  const cols = report.columns.length;
  const weights = report.columns.map((name) => (/Materia|Nombre|Edificio|Grupos|Docente/.test(name) ? 2 : 1));
  const total = weights.reduce((a, b) => a + b, 0);
  const widths = weights.map((w) => (usable * w) / total);
  const fit = (text: string, width: number) => {
    const max = Math.max(1, Math.floor((width - 6) / (FONT * 0.52)));
    const plain = clean(text).replace(/\n/g, " ");
    return plain.length > max ? plain.slice(0, Math.max(1, max - 3)) + "..." : plain;
  };
  const pages: string[] = [];
  let content = "", y = 0;
  const text = (x: number, yy: number, size: number, value: string, bold = false) => `BT /${bold ? "F2" : "F1"} ${size} Tf ${x.toFixed(1)} ${yy.toFixed(1)} Td (${encode(value)}) Tj ET\n`;
  const header = () => {
    content = text(MARGIN, H - MARGIN, 14, report.title, true);
    y = H - MARGIN - 18;
    for (const line of report.subtitle) { content += text(MARGIN, y, 9, line); y -= 12; }
    y -= 6;
    let x = MARGIN;
    report.columns.forEach((name, i) => { content += text(x + 3, y, FONT, fit(name, widths[i]), true); x += widths[i]; });
    content += `${MARGIN} ${y - 3} m ${W - MARGIN} ${y - 3} l S\n`;
    y -= LEAD + 2;
  };
  const closePage = (n: number) => { pages.push(content + text(W - MARGIN - 60, MARGIN - 14, 8, `Página ${n}`)); };
  header();
  for (const row of report.rows) {
    if (y < MARGIN + LEAD) { closePage(pages.length + 1); header(); }
    let x = MARGIN;
    for (let i = 0; i < cols; i++) { content += text(x + 3, y, FONT, fit(row[i] ?? "", widths[i])); x += widths[i]; }
    y -= LEAD;
  }
  y -= 6;
  for (const line of report.footer) {
    if (y < MARGIN + LEAD) { closePage(pages.length + 1); header(); }
    content += text(MARGIN, y, 9, line, true); y -= 12;
  }
  closePage(pages.length + 1);

  // Objects: 1 catalog, 2 pages, 3 Helvetica, 4 Helvetica-Bold, then (page, content) pairs.
  const objects: string[] = [];
  const kids = pages.map((_, i) => `${5 + i * 2} 0 R`).join(" ");
  objects.push("<< /Type /Catalog /Pages 2 0 R >>", `<< /Type /Pages /Kids [${kids}] /Count ${pages.length} >>`,
    "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>");
  pages.forEach((stream, i) => {
    objects.push(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${W} ${H}] /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents ${6 + i * 2} 0 R >>`);
    objects.push(`<< /Length ${Buffer.byteLength(stream, "latin1")} >>\nstream\n${stream}endstream`);
  });
  let out = "%PDF-1.4\n";
  const offsets: number[] = [];
  objects.forEach((body, i) => { offsets.push(Buffer.byteLength(out, "latin1")); out += `${i + 1} 0 obj\n${body}\nendobj\n`; });
  const xref = Buffer.byteLength(out, "latin1");
  out += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n` + offsets.map((o) => `${String(o).padStart(10, "0")} 00000 n \n`).join("");
  out += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
  return Buffer.from(out, "latin1");
}
