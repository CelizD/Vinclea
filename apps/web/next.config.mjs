import process from "node:process";
import { URL } from "node:url";

const apiOrigin = new URL(process.env.API_URL ?? "http://127.0.0.1:3001");
if (!["http:", "https:"].includes(apiOrigin.protocol) ||
    apiOrigin.username || apiOrigin.password || apiOrigin.href !== apiOrigin.origin + "/") {
  throw new Error("API_URL must be an HTTP(S) origin");
}

export default {
  async rewrites() {
    return [{ source: "/api/v1/:path*", destination: apiOrigin.origin + "/api/v1/:path*" }];
  },
};
