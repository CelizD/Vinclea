export function requiredEnv(env:Record<string,string|undefined>,key:string):string {const value=env[key];if(!value?.trim())throw new Error("Missing configuration: "+key);return value;}
