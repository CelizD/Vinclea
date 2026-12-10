import type { Metadata } from "next";
import { PortalView } from "./portal-view";

// A private link: never indexed and never leaked through the Referer header.
export const metadata: Metadata = { title: "Horario", robots: { index: false, follow: false }, referrer: "no-referrer" };

export default async function PortalPage({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  return <PortalView token={token} />;
}
