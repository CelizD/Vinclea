export type AuthIdentity = { issuer: string; subject: string; expiresAt: number };
export type IntrospectionConfig = { endpoint: string; issuer: string; audience: string; clientId: string; clientSecret: string };
export async function authenticateToken(token: string, config: IntrospectionConfig, request: typeof fetch = fetch): Promise<AuthIdentity | null> {
  if (!token || token.length > 8192 || /\s/.test(token)) return null;
  try {
    const endpoint = new URL(config.endpoint);
    if (endpoint.protocol !== "https:" || endpoint.username || endpoint.password || !config.issuer || !config.audience || !config.clientId || !config.clientSecret) return null;
    const encode = (s: string) => new URLSearchParams({v:s}).toString().slice(2);
    const credentials = Buffer.from(encode(config.clientId) + ":" + encode(config.clientSecret)).toString("base64");
    const response = await request(endpoint, {
      method: "POST", redirect: "error", cache: "no-store",
      headers: { authorization: "Basic " + credentials, "content-type": "application/x-www-form-urlencoded", accept: "application/json" },
      body: new URLSearchParams({ token, token_type_hint: "access_token" }),
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) return null;
    const data = await response.json();
    if (!data || data.active !== true || data.iss !== config.issuer || typeof data.sub !== "string" || !data.sub.trim()) return null;
    if (!(data.aud === config.audience || (Array.isArray(data.aud) && data.aud.includes(config.audience)))) return null;
    const now = Math.floor(Date.now()/1000);
    if (!Number.isSafeInteger(data.exp) || data.exp <= now || (data.nbf !== undefined && (!Number.isSafeInteger(data.nbf) || data.nbf > now))) return null;
    return { issuer: data.iss, subject: data.sub, expiresAt: data.exp };
  } catch { return null; }
}
