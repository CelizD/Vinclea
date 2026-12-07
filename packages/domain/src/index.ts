export function overlaps(a:{start:number;end:number},b:{start:number;end:number}):boolean {
  for(const x of [a,b]) if(!Number.isInteger(x.start)||!Number.isInteger(x.end)||x.start<0||x.end>1440||x.start>=x.end) throw new Error("Invalid interval");
  return a.start<b.end && b.start<a.end;
}
