import { describe, expect, it } from "vitest";
import { ImportFileError, MAX_IMPORT_BYTES, MAX_IMPORT_ROWS, importTemplateRows, parseImportCsv } from "../../apps/api/src/imports/csv";

const fails = (input: unknown, code: string, row?: number | null) => {
  try { parseImportCsv(input); } catch (error) {
    expect(error).toBeInstanceOf(ImportFileError);
    expect((error as ImportFileError).code).toBe(code);
    if (row !== undefined) expect((error as ImportFileError).row).toBe(row);
    return;
  }
  throw new Error("expected a refusal");
};

describe("import CSV reader", () => {
  it("reads rows with their file line, quotes, accents, BOM, CRLF and blank lines", () => {
    const text = "﻿Código,Nombre\r\nMAT,Matemáticas\r\n\r\n\"E,S\",\"Español \"\"básico\"\"\"\r\nHIS,\"Historia\nuniversal\"\r\nFIS,Física";
    expect(parseImportCsv(text)).toEqual([
      { line: 2, code: "MAT", name: "Matemáticas" },
      { line: 4, code: "E,S", name: 'Español "básico"' },
      { line: 5, code: "HIS", name: "Historia\nuniversal" },
      { line: 7, code: "FIS", name: "Física" },
    ]);
  });

  it("accepts a header in any case or accent and a trailing newline", () => {
    expect(parseImportCsv(" CODIGO , Nombre \nA,B\n")).toEqual([{ line: 2, code: "A", name: "B" }]);
  });

  it("keeps formulas and markup as plain text", () => {
    expect(parseImportCsv('codigo,nombre\n=1+1,"<script>alert(1)</script>"')).toEqual([{ line: 2, code: "=1+1", name: "<script>alert(1)</script>" }]);
  });

  it("refuses what is not a catalog file", () => {
    fails(undefined, "empty"); fails("", "empty"); fails("codigo,nombre\n", "empty"); fails("\n\n", "empty");
    fails("code,name\nA,B", "bad_header", 1); fails("codigo\nA", "bad_header", 1); fails("codigo,nombre,extra\nA,B,C", "bad_header", 1);
    fails("codigo,nombre\nA,B,C", "column_count", 2); fails("codigo,nombre\nA", "column_count", 2);
    fails("codigo,nombre\nA,B\nX,Y,Z", "column_count", 3);
    fails("codigo,nombre\n\"A,B", "malformed_quote", 2); fails('codigo,nombre\nA"x,B', "malformed_quote", 2); fails('codigo,nombre\n"A"x,B', "malformed_quote", 2);
    fails("codigo,nombre\nA,B\u0000", "bad_encoding"); fails("codigo,nombre\nA,B�", "bad_encoding");
  });

  it("enforces the size and row limits", () => {
    fails("codigo,nombre\n" + "A,".padEnd(MAX_IMPORT_BYTES, "x"), "too_large");
    const rows = (n: number) => "codigo,nombre\n" + Array.from({ length: n }, (_, i) => `C${i},N`).join("\n");
    expect(parseImportCsv(rows(MAX_IMPORT_ROWS))).toHaveLength(MAX_IMPORT_ROWS);
    fails(rows(MAX_IMPORT_ROWS + 1), "too_many_rows");
  });

  it("offers a template per catalog that the reader itself accepts", () => {
    for (const kind of ["subject", "teacher"] as const) {
      const text = importTemplateRows(kind).map((cells) => cells.join(",")).join("\n");
      expect(parseImportCsv(text)).toHaveLength(1);
    }
  });
});
