import { describe, expect, it, vi } from "vitest";
import { authenticateToken } from "../../apps/api/src/auth/introspection";
const config = { endpoint:"https://identity.example.invalid/introspect", issuer:"https://identity.example.invalid", audience:"vinclea-api", clientId:"test", clientSecret:"test" };
const valid = () => ({active:true,iss:config.issuer,sub:"subject",aud:config.audience,exp:Math.floor(Date.now()/1000)+60});
const mock = (data:unknown) => vi.fn(async () => Response.json(data));
describe("token introspection",()=>{
  it("accepts verified active identity",async()=>{expect(await authenticateToken("opaque",config,mock(valid()))).toMatchObject({subject:"subject",issuer:config.issuer});});
  it.each([{active:false},{exp:1},{aud:"other"},{iss:"other"},{sub:""},{nbf:9999999999},{exp:undefined}])("rejects invalid claims %j",async patch=>{expect(await authenticateToken("opaque",config,mock({...valid(),...patch}))).toBeNull();});
  it("fails closed when provider unavailable",async()=>{expect(await authenticateToken("opaque",config,vi.fn(async()=>{throw Error("offline");}))).toBeNull();});
  it("rejects insecure endpoint before network access",async()=>{const request=mock(valid());expect(await authenticateToken("opaque",{...config,endpoint:"http://identity.example.invalid"},request)).toBeNull();expect(request).not.toHaveBeenCalled();});
});
