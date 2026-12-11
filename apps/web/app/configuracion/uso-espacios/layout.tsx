import type { Metadata } from "next";
import type { ReactNode } from "react";

export const metadata: Metadata = { title: "Uso de espacios" };

export default function Layout({ children }: { children: ReactNode }) {
  return children;
}
