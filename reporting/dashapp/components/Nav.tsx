"use client";

import Link from "next/link";
import { usePathname, useSearchParams } from "next/navigation";
import { ThemeToggle } from "./theme";

const LINKS = [
  { href: "/executive", label: "Executive", icon: "M3 3v18h18M7 15l4-6 4 4 5-8" },
  { href: "/attendance", label: "Attendance Operations", icon: "M12 8v4l3 3M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18z" },
  { href: "/quality", label: "Data Quality", icon: "M9 12l2 2 4-4M12 3l8 4v5c0 5-3.5 8.5-8 9-4.5-.5-8-4-8-9V7l8-4z" },
  { href: "/intervention", label: "Intervention Impact", icon: "M3 17l6-6 4 4 8-8M14 7h7v7" },
];

export function Nav() {
  const pathname = usePathname();
  const searchParams = useSearchParams();
  const qs = searchParams.toString();

  return (
    <div className="navbar bg-base-100 border-b border-base-300 px-4 lg:px-6">
      <div className="flex-1">
        <Link href={`/executive${qs ? `?${qs}` : ""}`} className="flex items-center gap-2 text-lg font-semibold">
          <span className="inline-flex h-7 w-7 items-center justify-center rounded-md bg-primary text-primary-content text-sm font-bold">
            E
          </span>
          Education Insights
        </Link>
      </div>
      <div className="hidden md:flex items-center gap-1">
        {LINKS.map((l) => {
          const active = pathname?.startsWith(l.href);
          return (
            <Link
              key={l.href}
              href={`${l.href}${qs ? `?${qs}` : ""}`}
              className={`btn btn-sm ${active ? "btn-primary" : "btn-ghost"}`}
            >
              <svg xmlns="http://www.w3.org/2000/svg" className="h-4 w-4" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
                <path d={l.icon} />
              </svg>
              {l.label}
            </Link>
          );
        })}
      </div>
      <div className="flex-none pl-2">
        <ThemeToggle />
      </div>
    </div>
  );
}

export function MobileNav() {
  const pathname = usePathname();
  const searchParams = useSearchParams();
  const qs = searchParams.toString();

  return (
    <div className="md:hidden flex overflow-x-auto gap-1 px-4 pb-2 bg-base-100 border-b border-base-300">
      {LINKS.map((l) => {
        const active = pathname?.startsWith(l.href);
        return (
          <Link
            key={l.href}
            href={`${l.href}${qs ? `?${qs}` : ""}`}
            className={`btn btn-xs whitespace-nowrap ${active ? "btn-primary" : "btn-ghost"}`}
          >
            {l.label}
          </Link>
        );
      })}
    </div>
  );
}
