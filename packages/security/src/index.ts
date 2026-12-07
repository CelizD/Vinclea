export function requirePermission(granted:readonly string[],permission:string):void {
  if(!granted.includes(permission)) throw new Error("Forbidden");
}
