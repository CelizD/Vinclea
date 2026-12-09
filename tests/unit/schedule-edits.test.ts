import { describe, expect, it } from "vitest";
import { applyEdits, EditError, type Placement } from "../../apps/api/src/scheduling/edits";

const base: Placement[] = [
  { requirementId: "r1", occurrence: 0, blockIds: ["b1", "b2"], spaceId: "s1", locked: false },
  { requirementId: "r1", occurrence: 1, blockIds: ["b3", "b4"], spaceId: "s1", locked: true },
];

describe("F08 manual edits (proposal only; the validator and the database decide)", () => {
  it("places, moves, removes and locks without mutating the input", () => {
    const snapshot = JSON.stringify(base);
    const next = applyEdits(base, [
      { op: "move", requirementId: "r1", occurrence: 0, blockIds: ["b5", "b6"], spaceId: "s2" },
      { op: "place", requirementId: "r2", occurrence: 0, blockIds: ["b1", "b2"], spaceId: "s1" },
      { op: "lock", requirementId: "r1", occurrence: 1, locked: false },
      { op: "remove", requirementId: "r1", occurrence: 1 },
    ]);
    expect(JSON.stringify(base)).toBe(snapshot);
    expect(next).toHaveLength(2);
    expect(next.find((item) => item.requirementId === "r1")).toMatchObject({ blockIds: ["b5", "b6"], spaceId: "s2", locked: false });
    expect(next.find((item) => item.requirementId === "r2")).toMatchObject({ occurrence: 0, locked: false });
  });

  it("refuses a locked assignment, a duplicate placement and an unknown one", () => {
    const outcome = (edits: Parameters<typeof applyEdits>[1]) => { try { applyEdits(base, edits); return "ok"; } catch (error) { return error instanceof EditError ? error.outcome : "crash"; } };
    expect(outcome([{ op: "move", requirementId: "r1", occurrence: 1, blockIds: ["b5"], spaceId: "s1" }])).toBe("conflict");
    expect(outcome([{ op: "remove", requirementId: "r1", occurrence: 1 }])).toBe("conflict");
    expect(outcome([{ op: "place", requirementId: "r1", occurrence: 0, blockIds: ["b5"], spaceId: "s1" }])).toBe("conflict");
    expect(outcome([{ op: "remove", requirementId: "r9", occurrence: 0 }])).toBe("not_found");
    expect(outcome([{ op: "move", requirementId: "r9", occurrence: 0, blockIds: ["b5"], spaceId: "s1" }])).toBe("not_found");
    expect(outcome([{ op: "lock", requirementId: "r9", occurrence: 0, locked: true }])).toBe("not_found");
    expect(outcome([{ op: "lock", requirementId: "r1", occurrence: 0, locked: true }, { op: "remove", requirementId: "r1", occurrence: 0 }])).toBe("conflict");
  });
});
