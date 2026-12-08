import { newSessionSecret, sessionDigest, sessionCookie, clearSessionCookie, SESSION_MAX_SECONDS } from "./session-policy";
export interface SessionStore {
  create(digest: string, userId: string, createdAt: Date, expiresAt: Date, mfaVerified: boolean, verifiedEmail?: string | null): Promise<boolean>;
  find(digest:string):Promise<{userId:string;expiresAt:Date}|null>;
  revoke(digest:string):Promise<void>;
}
export function createSessionService(store:SessionStore) {
  return {
    async issue(identity: { userId: string; expiresAt: number; mfaVerified: boolean; verifiedEmail?: string | null }) {
      const now=Math.floor(Date.now()/1000);
      const expiry=Math.min(identity.expiresAt,now+SESSION_MAX_SECONDS);
      const secret=newSessionSecret();
      const cookie=sessionCookie(secret,expiry,now);
      const created = await store.create(
        sessionDigest(secret), identity.userId, new Date(now * 1000), new Date(expiry * 1000), identity.mfaVerified, identity.verifiedEmail,
      );
      return created ? cookie : null;
    },
    async validate(secret:string) {
      try {
        const session=await store.find(sessionDigest(secret));
        return session && session.expiresAt.getTime()>Date.now() ? session : null;
      } catch { return null; }
    },
    async logout(secret:string) {
      await store.revoke(sessionDigest(secret));
      return clearSessionCookie();
    }
  };
}
