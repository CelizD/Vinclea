import {describe,it,expect} from "vitest";
import {overlaps} from "../../packages/domain/src/index";
describe("intervals",()=>{
it("allows adjacent blocks",()=>expect(overlaps({start:0,end:50},{start:50,end:100})).toBe(false));
it("detects overlaps",()=>expect(overlaps({start:0,end:50},{start:25,end:75})).toBe(true));
it("rejects invalid intervals",()=>expect(()=>overlaps({start:50,end:0},{start:0,end:50})).toThrow());
});
