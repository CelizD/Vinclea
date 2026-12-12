/**
 * Hardening (candidate): per-request Content-Security-Policy. Scripts run only with this request's nonce ('strict-dynamic' lets the
 * nonced bootstrap load the rest); there is no 'unsafe-inline' for scripts. Style ELEMENTS (<style>, stylesheets) are limited to
 * 'self' and this request's nonce. A nonce cannot cover style ATTRIBUTES (React and Tailwind emit them), so only those keep
 * 'unsafe-inline' through style-src-attr (CSP level 3: Chrome 75+, Firefox 105+, Safari 15.4+); an older browser that ignores
 * style-src-attr would block style attributes (degraded look, never a script hole). Residual: an injected style attribute can
 * restyle but not run code; documented in the F12 OWASP table.
 */
export function buildCsp(nonce: string, development = false): string {
  return [
    "default-src 'self'",
    `script-src 'self' 'nonce-${nonce}' 'strict-dynamic'${development ? " 'unsafe-eval'" : ""}`,
    `style-src 'self' 'nonce-${nonce}'`,
    "style-src-attr 'unsafe-inline'",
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
