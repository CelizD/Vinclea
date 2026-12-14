import "./globals.css";
import type { Metadata } from "next";
import type { ReactNode } from "react";
import { headers } from "next/headers";
import { Inter } from "next/font/google";
import { cn } from "@/lib/utils";

const inter = Inter({ subsets: ["latin"], variable: "--font-sans" });


export const metadata: Metadata = { title: { default: "VINCLEA", template: "%s · VINCLEA" } };

// Reading the request headers makes every page dynamic, which is what lets Next.js put this request's CSP nonce on its scripts.
export default async function RootLayout({children}:{children:ReactNode}) {
  await headers();
  return <html lang="es" className={cn("font-sans", inter.variable)}><body>{children}</body></html>;
}

