import { clean, neutralize, type Report } from "./table";

const quote = (cell: string) => (/[",\r\n]/.test(cell) ? `"${cell.replace(/"/g, '""')}"` : cell);

/** UTF-8 with BOM so spreadsheets open accents correctly; CRLF per RFC 4180. */
export function reportToCsv(report: Report): Buffer {
  const lines = [[report.title], ...report.subtitle.map((line) => [line]), [], report.columns, ...report.rows, [], ...report.footer.map((line) => [line])]
    .map((cells) => cells.map((cell) => quote(neutralize(clean(cell)))).join(","));
  return Buffer.from("﻿" + lines.join("\r\n") + "\r\n", "utf8");
}
