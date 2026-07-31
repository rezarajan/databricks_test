import { STATUS } from "@/lib/palette";

type Segment = { label: string; value: number; tone: "good" | "warning" | "critical" };

/** A single stacked bar for pass/warn/fail counts. Built as plain flex
 * divs (not Recharts) since it's one bar with a handful of segments —
 * simplest way to keep the 2px surface gap between segments and put a
 * visible numeric label + icon on each (status color never carries meaning
 * alone). */
export function StatusStackedBar({ segments }: { segments: Segment[] }) {
  const total = segments.reduce((s, seg) => s + seg.value, 0) || 1;

  return (
    <div>
      <div className="flex h-8 w-full overflow-hidden rounded-md" style={{ gap: "2px" }}>
        {segments
          .filter((s) => s.value > 0)
          .map((seg) => (
            <div
              key={seg.label}
              className="flex items-center justify-center text-[11px] font-semibold text-white"
              style={{ width: `${(seg.value / total) * 100}%`, backgroundColor: STATUS[seg.tone] }}
              title={`${seg.label}: ${seg.value}`}
            >
              {seg.value / total > 0.06 ? seg.value : ""}
            </div>
          ))}
      </div>
      <div className="mt-2 flex flex-wrap gap-x-4 gap-y-1 text-xs text-base-content/60">
        {segments.map((seg) => (
          <span key={seg.label} className="inline-flex items-center gap-1.5">
            <span className="inline-block h-2 w-2 rounded-full" style={{ backgroundColor: STATUS[seg.tone] }} />
            {seg.label}: <span className="font-semibold tabular-nums">{seg.value}</span>
          </span>
        ))}
      </div>
    </div>
  );
}
