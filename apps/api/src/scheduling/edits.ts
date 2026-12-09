/**
 * Pure application of manual edits (RF-06.02) to the placements of a draft. This is only the proposal: the independent validator
 * decides whether it is acceptable and the database re-checks the revision, locks and overlaps before saving.
 */
import type { ScheduleEdit } from "../structure/input";

export interface Placement { requirementId: string; occurrence: number; blockIds: string[]; spaceId: string; locked: boolean }
export type EditFailure = "invalid" | "conflict" | "not_found";
export class EditError extends Error { constructor(readonly outcome: EditFailure) { super(outcome); } }

const keyOf = (item: { requirementId: string; occurrence: number }) => `${item.requirementId}#${item.occurrence}`;

export function applyEdits(current: Placement[], edits: ScheduleEdit[]): Placement[] {
  const map = new Map(current.map((item) => [keyOf(item), { ...item, blockIds: [...item.blockIds] }]));
  for (const edit of edits) {
    const key = keyOf(edit);
    const existing = map.get(key);
    switch (edit.op) {
      case "place":
        if (existing) throw new EditError("conflict");
        map.set(key, { requirementId: edit.requirementId, occurrence: edit.occurrence, blockIds: [...edit.blockIds], spaceId: edit.spaceId, locked: false });
        break;
      case "move":
        if (!existing) throw new EditError("not_found");
        if (existing.locked) throw new EditError("conflict");
        map.set(key, { ...existing, blockIds: [...edit.blockIds], spaceId: edit.spaceId });
        break;
      case "remove":
        if (!existing) throw new EditError("not_found");
        if (existing.locked) throw new EditError("conflict");
        map.delete(key);
        break;
      case "lock":
        if (!existing) throw new EditError("not_found");
        existing.locked = edit.locked;
        break;
    }
  }
  return [...map.values()];
}
