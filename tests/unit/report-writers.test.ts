import { describe, expect, it } from "vitest";
import { reportToCsv } from "../../apps/api/src/reports/csv";
import { crc32, reportToXlsx, templateToXlsx } from "../../apps/api/src/reports/xlsx";
import { reportToPdf } from "../../apps/api/src/reports/pdf";
import { neutralize, occupancyReport, scheduleReport, type Report } from "../../apps/api/src/reports/table";

const report = (rows: string[][]): Report => ({ title: "Horario publicado", subtitle: ["Versión: Oficial"], columns: ["Día", "Materia"], rows, footer: ["Sesiones: " + rows.length] });

/** Reads a stored ZIP back (central directory) and checks every CRC. */
function unzip(zip: Buffer): Record<string, string> {
  const end = zip.lastIndexOf(Buffer.from([0x50, 0x4b, 0x05, 0x06]));
  expect(end).toBeGreaterThan(0);
  const count = zip.readUInt16LE(end + 10);
  let at = zip.readUInt32LE(end + 16);
  const out: Record<string, string> = {};
  for (let i = 0; i < count; i++) {
    expect(zip.readUInt32LE(at)).toBe(0x02014b50);
    const crc = zip.readUInt32LE(at + 16), size = zip.readUInt32LE(at + 20), nameLength = zip.readUInt16LE(at + 28), local = zip.readUInt32LE(at + 42);
    const name = zip.subarray(at + 46, at + 46 + nameLength).toString("utf8");
    const start = local + 30 + zip.readUInt16LE(local + 26) + zip.readUInt16LE(local + 28);
    const data = zip.subarray(start, start + size);
    expect(crc32(data)).toBe(crc);
    out[name] = data.toString("utf8");
    at += 46 + nameLength;
  }
  return out;
}

describe("spreadsheet formula neutralization", () => {
  it("quotes cells that start like a formula and leaves the rest alone", () => {
    for (const bad of ["=1+1", "+1", "-1", "@SUM(A1)", "\tx", "\rx"]) expect(neutralize(bad)).toBe("'" + bad);
    for (const ok of ["Matemáticas", "07:00", "A=B", " =x", ""]) expect(neutralize(ok)).toBe(ok);
  });
});

describe("CSV report", () => {
  it("has a BOM, CRLF, quoting and neutralized formulas", () => {
    const text = reportToCsv(report([["Lunes", '=cmd|" /C calc"!A0'], ["Martes", "Álgebra, \"básica\""]])).toString("utf8");
    expect(text.charCodeAt(0)).toBe(0xfeff);
    expect(text).toContain("\r\nDía,Materia\r\n");
    expect(text).toContain(`Lunes,"'=cmd|"" /C calc""!A0"\r\n`);
    expect(text).toContain('Martes,"Álgebra, ""básica"""\r\n');
    expect(text).toContain("Sesiones: 2");
  });
});

describe("XLSX report", () => {
  it("is a valid package with escaped text, neutralized formulas and no formulas", () => {
    const files = unzip(reportToXlsx(report([["Lunes", "=HYPERLINK(\"http://x\")"], ["Martes", "Ana & <Luis>\u0001"]])));
    expect(Object.keys(files).sort()).toEqual(["[Content_Types].xml", "_rels/.rels", "xl/_rels/workbook.xml.rels", "xl/styles.xml", "xl/workbook.xml", "xl/worksheets/sheet1.xml"]);
    const sheet = files["xl/worksheets/sheet1.xml"];
    expect(sheet).toContain("'=HYPERLINK(&quot;http://x&quot;)");
    expect(sheet).toContain("Ana &amp; &lt;Luis&gt;");
    expect(sheet).not.toContain("<f>");
    expect(sheet).not.toContain("\u0001");
    expect(files["xl/workbook.xml"]).toContain('name="Horario publicado"');
  });
});

describe("import template workbook", () => {
  it("puts the header in row 1 and the example right below, with no title rows", () => {
    const sheet = unzip(templateToXlsx("Materias", [["codigo", "nombre"], ["MAT", "Matemáticas"]]))["xl/worksheets/sheet1.xml"];
    expect(sheet).toContain('<row r="1"><c r="A1" t="inlineStr" s="1"><is><t xml:space="preserve">codigo</t></is></c><c r="B1" t="inlineStr" s="1">');
    expect(sheet).toContain('<row r="2"><c r="A2" t="inlineStr"><is><t xml:space="preserve">MAT</t></is></c>');
    expect(sheet).not.toContain('<row r="3">');
  });
});

describe("PDF report", () => {
  const text = (buffer: Buffer) => buffer.toString("latin1");
  it("has a consistent cross-reference table, escapes text and keeps accents", () => {
    const pdf = reportToPdf(report([["Lunes", "Matemáticas (álgebra) \\ ñ"]]));
    const body = text(pdf);
    expect(body.startsWith("%PDF-1.4")).toBe(true);
    expect(body.trimEnd().endsWith("%%EOF")).toBe(true);
    const startxref = Number(/startxref\n(\d+)\n/.exec(body)![1]);
    expect(body.slice(startxref, startxref + 4)).toBe("xref");
    const entries = [...body.slice(startxref).matchAll(/(\d{10}) 00000 n /g)].map((m) => Number(m[1]));
    entries.forEach((offset, i) => expect(body.slice(offset, offset + `${i + 1} 0 obj`.length)).toBe(`${i + 1} 0 obj`));
    expect(body).toContain("Matem\xe1ticas \\(\xe1lgebra\\) \\\\ \xf1");
    expect(body).not.toMatch(/\/(JS|JavaScript|OpenAction|Launch|URI|EmbeddedFile)\b/);
  });
  it("paginates long reports and replaces characters outside Latin-1", () => {
    const rows = Array.from({ length: 120 }, (_, i) => ["Lunes", `Fila ${i} \u4e2d`]);
    const body = text(reportToPdf(report(rows)));
    expect(Number(/\/Count (\d+)/.exec(body)![1])).toBeGreaterThan(2);
    expect(body).toContain("Fila 119 ?");
    expect(body).not.toContain("\u4e2d");
  });
});

describe("report tables", () => {
  it("states version and filters and counts sessions", () => {
    const table = scheduleReport({ name: "Oficial", publishedAt: "2027-01-01T11:00:00Z", assignments: [{ weekday: 1, start: 420, end: 470, subject: "Mate", teacher: "Ana", space: "A1", groups: ["1A", "1B"] }] }, ["Grupo: 1A"]);
    expect(table.subtitle).toEqual(["Versión: Oficial (publicada 2027-01-01)", "Filtros: Grupo: 1A"]);
    expect(table.rows).toEqual([["Lunes", "07:00", "07:50", "Mate", "1A, 1B", "Ana", "A1"]]);
    expect(table.footer).toEqual(["Sesiones: 1"]);
  });
  it("reconciles space occupancy with the version's assignments", () => {
    const table = occupancyReport({ versionName: "Oficial", publishedAt: "2027-01-01T00:00:00Z", assignmentsInVersion: 3, totalSessions: 3, totalMinutes: 150, spacesWithoutUse: 1,
      spaces: [{ code: "A1", name: "Aula 1", kind: "CLASSROOM", capacity: 30, buildingCode: "B1", buildingName: "Uno", floorLevel: 1, sessions: 3, minutes: 150 }] });
    expect(table.rows[0]).toEqual(["B1 Uno", "1", "A1", "Aula 1", "CLASSROOM", "30", "3", "2.50"]);
    expect(table.footer[0]).toBe("Total de sesiones: 3 de 3 asignaciones de la versión");
  });
});
