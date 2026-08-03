import type { Metadata } from "next";
import { Suspense } from "react";
import "./globals.css";
import { Nav, MobileNav } from "@/components/Nav";

export const metadata: Metadata = {
  title: "Education Insights",
  description: "Executive, attendance, data-quality and intervention-impact dashboards over the Databricks lakehouse.",
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body className="min-h-screen bg-base-200/40">
        <Suspense fallback={<div className="h-14 border-b border-base-300 bg-base-100" />}>
          <Nav />
          <MobileNav />
        </Suspense>
        <main className="mx-auto max-w-7xl px-4 py-6 lg:px-6">{children}</main>
      </body>
    </html>
  );
}
