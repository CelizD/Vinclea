export interface ObjectStorage { put(key:string,data:Uint8Array):Promise<void>; }
