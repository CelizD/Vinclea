/**
 * F09: reads an untrusted CSV (RFC 4180, UTF-8) into catalog rows. It never evaluates or interprets content: every cell
 * is text. Limits are fixed here and the database validates the values again. Failures carry the file line (RF-08.02).
 */
export const MAX_IMPORT_BYTES = 512 * 1024;
export const MAX_IMPORT_ROWS = 1000;
export const IMPORT_HEADER = ["codigo", "nombre"] as const;

export type ImportFileErrorCode = "too_large" | "empty" | "bad_encoding" | "bad_header" | "too_many_rows" | "malformed_quote" | "column_count";
export class ImportFileError extends Error {
  constructor(readonly code: ImportFileErrorCode, readonly row: number | null = null) { super(code); }
}
export type ImportRow = { line: number; code: string; name: string };

const fold = (value: string) => value.normalize("NFD").replace(/[̀-ͯ]/g, "").trim().toLowerCase();

/** Splits into records with the physical line where each one starts. */
function records(text: string): Array<{ line: number; cells: string[] }> {
  const out: Array<{ line: number; cells: string[] }> = [];
  let cells: string[] = [], cell = "", quoted = false, afterQuote = false, line = 1, start = 1, touched = false;
  const flush = () => {
    cells.push(cell);
    if (touched || cells.length > 1 || cells[0] !== "") out.push({ line: start, cells });
    cells = []; cell = ""; touched = false; afterQuote = false;
  };
  for (let i = 0; i < text.length; i++) {
    const ch = text[i];
    if (quoted) {
      if (ch === '"') {
        if (text[i + 1] === '"') { cell += '"'; i++; } else { quoted = false; afterQuote = true; }
      } else { if (ch === "\n") line++; cell += ch; }
      continue;
    }
    if (ch === '"') {
      if (cell !== "" || afterQuote) throw new ImportFileError("malformed_quote", line);
      quoted = true; touched = true; continue;
    }
    if (afterQuote && ch !== "," && ch !== "\n" && ch !== "\r") throw new ImportFileError("malformed_quote", line);
    if (ch === ",") { cells.push(cell); cell = ""; afterQuote = false; touched = true; continue; }
    if (ch === "\n" || ch === "\r") {
      if (ch === "\r" && text[i + 1] === "\n") i++;
      flush(); line++; start = line; continue;
    }
    cell += ch;
  }
  if (quoted) throw new ImportFileError("malformed_quote", start);
  if (cell !== "" || cells.length > 0 || touched) flush();
  return out;
}

export function parseImportCsv(input: unknown): ImportRow[] {
  if (typeof input !== "string") throw new ImportFileError("empty");
  if (Buffer.byteLength(input, "utf8") > MAX_IMPORT_BYTES) throw new ImportFileError("too_large");
  // A U+FFFD means the bytes were not valid UTF-8 when the browser decoded them; NUL never belongs in a text file.
  if (input.includes("�") || input.includes("\u0000")) throw new ImportFileError("bad_encoding");
  const all = records(input.charCodeAt(0) === 0xfeff ? input.slice(1) : input);
  if (all.length === 0) throw new ImportFileError("empty");
  const header = all[0].cells.map(fold);
  if (header.length !== IMPORT_HEADER.length || header.some((value, index) => value !== IMPORT_HEADER[index])) throw new ImportFileError("bad_header", all[0].line);
  const data = all.slice(1);
  if (data.length === 0) throw new ImportFileError("empty");
  if (data.length > MAX_IMPORT_ROWS) throw new ImportFileError("too_many_rows");
  return data.map((record) => {
    if (record.cells.length !== IMPORT_HEADER.length) throw new ImportFileError("column_count", record.line);
    return { line: record.line, code: record.cells[0], name: record.cells[1] };
  });
}

/** Template for a catalog: the documented header plus one example row (RF-08.01). */
export function importTemplateRows(kind: "subject" | "teacher"): string[][] {
  return [[...IMPORT_HEADER], kind === "subject" ? ["MAT", "Matemáticas"] : ["D001", "Nombre del docente"]];
}
