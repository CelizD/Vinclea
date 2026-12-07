import { authenticateToken, type IntrospectionConfig } from "./introspection";
export type IdentityRecord = { userId: string; status: "ACTIVE" | "SUSPENDED" | "INVITED" };
export type IdentityLookup = (issuer: string, subject: string) => Promise<IdentityRecord | null>;
export async function resolveIdentity(token: string, config: IntrospectionConfig, lookup: IdentityLookup, request: typeof fetch = fetch) {
  const identity = await authenticateToken(token, config, request);
  if (!identity) return null;
  try {
    const user = await lookup(identity.issuer, identity.subject);
    if (!user || user.status !== "ACTIVE" || !user.userId) return null;
    if (identity.expiresAt <= Math.floor(Date.now()/1000)) return null;
    return { userId: user.userId, expiresAt: identity.expiresAt };
  } catch { return null; }
}
