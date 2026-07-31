"use client";

import { useEffect, useState, useCallback } from "react";

const THEME_EVENT = "dashapp:theme-change";
const STORAGE_KEY = "dashapp-theme";

function applyTheme(theme: "corporate" | "business") {
  document.documentElement.setAttribute("data-theme", theme);
  window.localStorage.setItem(STORAGE_KEY, theme);
  window.dispatchEvent(new CustomEvent(THEME_EVENT, { detail: theme }));
}

/** Small sun/moon toggle. DaisyUI reads `data-theme` on <html>; charts read
 * it too (via useIsDark) so series colors stay in sync with the UI theme. */
export function ThemeToggle() {
  const [dark, setDark] = useState(false);

  useEffect(() => {
    const stored = window.localStorage.getItem(STORAGE_KEY);
    const prefersDark = window.matchMedia("(prefers-color-scheme: dark)").matches;
    const initial = stored === "business" || (!stored && prefersDark) ? "business" : "corporate";
    applyTheme(initial);
    // One-time mount bootstrap reading browser-only state (localStorage,
    // matchMedia) that isn't available during server render — the standard
    // exception to "don't setState in an effect"; there's no synchronous
    // external-store API here to prefer instead.
    // eslint-disable-next-line react-hooks/set-state-in-effect
    setDark(initial === "business");
  }, []);

  const toggle = useCallback(() => {
    const next = dark ? "corporate" : "business";
    applyTheme(next);
    setDark(!dark);
  }, [dark]);

  return (
    <button
      type="button"
      onClick={toggle}
      className="btn btn-ghost btn-circle btn-sm"
      aria-label="Toggle dark mode"
      title="Toggle dark mode"
    >
      {dark ? (
        <svg xmlns="http://www.w3.org/2000/svg" className="h-4 w-4" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
          <circle cx="12" cy="12" r="4" />
          <path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M4.93 19.07l1.41-1.41M17.66 6.34l1.41-1.41" />
        </svg>
      ) : (
        <svg xmlns="http://www.w3.org/2000/svg" className="h-4 w-4" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
          <path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z" />
        </svg>
      )}
    </button>
  );
}

/** Reactive dark-mode flag for chart components (Recharts needs plain hex
 * strings, not CSS variables, for stroke/fill props). */
export function useIsDark(): boolean {
  const [dark, setDark] = useState(false);

  useEffect(() => {
    const read = () => setDark(document.documentElement.getAttribute("data-theme") === "business");
    read();
    window.addEventListener(THEME_EVENT, read);
    return () => window.removeEventListener(THEME_EVENT, read);
  }, []);

  return dark;
}
