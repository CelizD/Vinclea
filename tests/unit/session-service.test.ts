import { describe,it,expect,vi } from "vitest";
import { createSessionService } from "../../apps/api/src/auth/session-service";
import { newSessionSecret,sessionDigest } from "../../apps/api/src/auth/session-policy";
describe("session service",()=>{
 const setup=()=>{const store={create:vi.fn(async()=>true),find:vi.fn(async()=>({userId:"user",expiresAt:new Date(Date.now()+60000)})),revoke:vi.fn(async()=>{})};return {store,service:createSessionService(store)};};
 it("persists the session digest, never the cookie secret",async()=>{const {store,service}=setup();const cookie=await service.issue({userId:"user",mfaVerified:true,expiresAt:Math.floor(Date.now()/1000)+60});const secret=cookie.split(";")[0].split("=")[1];expect(store.create).toHaveBeenCalledWith(sessionDigest(secret),"user",expect.any(Date),expect.any(Date),true,undefined);});
 it("passes verified email from trusted identity to the session store",async()=>{const {store,service}=setup();const email="invited@example.invalid";const cookie=await service.issue({userId:"user",mfaVerified:true,expiresAt:Math.floor(Date.now()/1000)+60,verifiedEmail:email});const secret=cookie.split(";")[0].split("=")[1];expect(store.create).toHaveBeenCalledWith(sessionDigest(secret),"user",expect.any(Date),expect.any(Date),true,email);});
 it("validates by digest",async()=>{const {store,service}=setup();const secret=newSessionSecret();expect(await service.validate(secret)).toMatchObject({userId:"user"});expect(store.find).toHaveBeenCalledWith(sessionDigest(secret));});
 it("rejects malformed secrets",async()=>{const {store,service}=setup();expect(await service.validate("bad")).toBeNull();expect(store.find).not.toHaveBeenCalled();});
 it("rejects expired sessions",async()=>{const {store,service}=setup();store.find.mockResolvedValueOnce({userId:"user",expiresAt:new Date(0)});expect(await service.validate(newSessionSecret())).toBeNull();});
 it("revokes before clearing cookie",async()=>{const {store,service}=setup();const secret=newSessionSecret();expect(await service.logout(secret)).toContain("Max-Age=0");expect(store.revoke).toHaveBeenCalledWith(sessionDigest(secret));});
 it("denies issuance when storage refuses",async()=>{const {store,service}=setup();store.create.mockResolvedValueOnce(false);await expect(service.issue({userId:"user",mfaVerified:true,expiresAt:Math.floor(Date.now()/1000)+60})).resolves.toBeNull();});
});
