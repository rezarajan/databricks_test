"use client";

import type { TooltipContentProps } from "recharts";

/** Shared tooltip renderer — plain DOM + Tailwind/DaisyUI classes so it
 * follows the current `data-theme` automatically (no hardcoded hex here;
 * only the marks themselves need explicit palette colors). */
export function ChartTooltip({ active, payload, label }: TooltipContentProps) {
  if (!active || !payload || payload.length === 0) return null;
  return (
    <div className="rounded-lg border border-base-300 bg-base-100 px-3 py-2 text-xs shadow-lg">
      {label !== undefined && <div className="mb-1 font-medium text-base-content/70">{String(label)}</div>}
      <div className="space-y-1">
        {payload.map((entry, i) => (
          <div key={i} className="flex items-center gap-2">
            <span className="inline-block h-2 w-2 rounded-full" style={{ backgroundColor: entry.color }} />
            <span className="text-base-content/60">{entry.name}:</span>
            <span className="font-semibold tabular-nums">
              {typeof entry.value === "number" ? entry.value.toLocaleString(undefined, { maximumFractionDigits: 2 }) : entry.value}
            </span>
          </div>
        ))}
      </div>
    </div>
  );
}
