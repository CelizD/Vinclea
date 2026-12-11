import { describe, expect, it } from "vitest";
import { runStartingAt } from "../../apps/web/app/configuracion/versiones/week-calendar";

const blocks = [
  { id: "a", shiftId: "s", weekday: 1, start: 420, end: 470 }, { id: "b", shiftId: "s", weekday: 1, start: 470, end: 520 },
  { id: "c", shiftId: "s", weekday: 1, start: 540, end: 590 }, { id: "d", shiftId: "t", weekday: 1, start: 590, end: 640 },
  { id: "e", shiftId: "s", weekday: 2, start: 420, end: 470 },
];

describe("calendar drop target", () => {
  it("returns the consecutive blocks a session of that size would take", () => {
    expect(runStartingAt(blocks, blocks[0], 1)).toEqual(["a"]);
    expect(runStartingAt(blocks, blocks[0], 2)).toEqual(["a", "b"]);
  });
  it("refuses a drop where the session does not fit: gap, other shift, other day or end of the day", () => {
    expect(runStartingAt(blocks, blocks[1], 2)).toBeNull(); // gap between b and c
    expect(runStartingAt(blocks, blocks[2], 2)).toBeNull(); // next block belongs to another shift
    expect(runStartingAt(blocks, blocks[4], 2)).toBeNull(); // nothing follows on that day
  });
});
