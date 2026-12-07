/** Apply to every cookie-authenticated mutation, including login and logout. */
export function allowsBrowserMutation(origin: string | undefined, trustedOrigin: string, fetchSite?: string): boolean {
  try {
    const trusted = new URL(trustedOrigin);
    if (trusted.protocol !== "https:" || trusted.origin !== trustedOrigin) return false;
    if (fetchSite !== undefined && fetchSite !== "same-origin") return false;
    return origin === trusted.origin;
  } catch { return false; }
}
