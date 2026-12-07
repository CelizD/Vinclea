import { describe, expect, it, vi } from "vitest";
import { resolveIdentity } from "../../apps/api/src/auth/resolve-identity";
const config = { endpoint:"https://id.example.invalid/introspect",issuer:"https://id.example.invalid",audience:"api",clientId:"test",clientSecret:"test" };
const request = (active=true) => vi.fn(async()=>Response.json({active,iss:config.issuer,sub:"external-id",aud:"api",exp:Math.floor(Date.now()/1000)+60}));
describe("identity resolution",()=>{
  it("maps issuer and subject to an active internal account",async()=>{
    const lookup=vi.fn(async()=>({userId:"internal-id",status:"ACTIVE" as const}));
    expect(await resolveIdentity("token",config,lookup,request())).toMatchObject({userId:"internal-id"});
    expect(lookup).toHaveBeenCalledWith(config.issuer,"external-id");
  });
  it.each(["SUSPENDED","INVITED"] as const)("rejects %s",async status=>{
    expect(await resolveIdentity("token",config,async()=>({userId:"internal-id",status}),request())).toBeNull();
  });
  it("rejects unlinked identity",async()=>{expect(await resolveIdentity("token",config,async()=>null,request())).toBeNull();});
  it("does not query accounts for invalid tokens",async()=>{const lookup=vi.fn(async()=>null);expect(await resolveIdentity("token",config,lookup,request(false))).toBeNull();expect(lookup).not.toHaveBeenCalled();});
  it("fails closed on lookup errors",async()=>{expect(await resolveIdentity("token",config,async()=>{throw Error("offline");},request())).toBeNull();});
});
