import process from "node:process";
import { URL } from "node:url";

const apiOrigin = new URL(process.env.API_URL ?? "http://127.0.0.1:3001");
if (!["http:", "https:"].includes(apiOrigin.protocol) ||
    apiOrigin.username || apiOrigin.password || apiOrigin.href !== apiOrigin.origin + "/") {
  throw new Error("API_URL must be an HTTP(S) origin");
}

// F12: browser hardening. The Content-Security-Policy is per request (nonce) and set in middleware.ts; everything else is static here:
// no framing, no plugins, no foreign origins, same-origin API only.
const common = [
  { key: "X-Frame-Options", value: "DENY" },
  { key: "X-Content-Type-Options", value: "nosniff" },
  { key: "Permissions-Policy", value: "camera=(), microphone=(), geolocation=(), payment=(), usb=()" },
  { key: "Cross-Origin-Opener-Policy", value: "same-origin" },
];

export default {
  poweredByHeader: false,
  async headers() {
    return [
      { source: "/:path*", headers: [...common, { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" }] },
      // The portal URL carries a secret: it must never travel in a Referer header.
      { source: "/portal/:path*", headers: [...common, { key: "Referrer-Policy", value: "no-referrer" }, { key: "Cache-Control", value: "no-store" }, { key: "X-Robots-Tag", value: "noindex, nofollow" }] },
    ];
  },
  async rewrites() {
    return [{ source: "/api/v1/:path*", destination: apiOrigin.origin + "/api/v1/:path*" }];
  },
};
