/**
 * Hardening (candidate): per-request Content-Security-Policy. Scripts run only with this request's nonce ('strict-dynamic' lets the
 * nonced bootstrap load the rest); there is no 'unsafe-inline' for scripts. Styles keep 'unsafe-inline' because React and Tailwind
 * emit style attributes, which a nonce cannot cover; that residual allowance is documented in the F12 OWASP table.
 */
export function buildCsp(nonce: string, development = false): string {
  return [
    "default-src 'self'",
    `script-src 'self' 'nonce-${nonce}' 'strict-dynamic'${development ? " 'unsafe-eval'" : ""}`,
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data:", "font-src 'self' data:", "connect-src 'self'", "object-src 'none'", "base-uri 'self'", "form-action 'self'", "frame-ancestors 'none'",
  ].join("; ");
}

/** 128 random bits, base64: unpredictable per request. */
export function newNonce(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary);
}
