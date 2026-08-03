import { STATUS } from "@/lib/palette";

type Props = {
  label: string;
  value: string;
  hint?: string;
  tone?: "good" | "warning" | "serious" | "critical" | "neutral";
};

const TONE_TEXT: Record<string, string> = {
  good: STATUS.good,
  warning: STATUS.warning,
  serious: STATUS.serious,
  critical: STATUS.critical,
};

/** A single KPI headline number. Values use default proportional figures
 * (per the dataviz skill); only tabular columns get tabular-nums. */
export function StatTile({ label, value, hint, tone = "neutral" }: Props) {
  return (
    <div className="rounded-box border border-base-300 bg-base-100 p-5">
      <div className="text-xs font-medium uppercase tracking-wide text-base-content/60">{label}</div>
      <div
        className="mt-2 text-3xl font-semibold"
        style={tone !== "neutral" ? { color: TONE_TEXT[tone] } : undefined}
      >
        {value}
      </div>
      {hint && <div className="mt-1 text-xs text-base-content/50">{hint}</div>}
    </div>
  );
}
