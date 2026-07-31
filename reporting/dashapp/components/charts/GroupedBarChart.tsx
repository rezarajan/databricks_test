"use client";

import { Bar, BarChart, XAxis, YAxis, CartesianGrid, Tooltip, Legend, ResponsiveContainer } from "recharts";
import { useIsDark } from "../theme";
import { CHART_CHROME, seriesColor } from "@/lib/palette";
import { ChartTooltip } from "./ChartTooltip";
import { EmptyState } from "../ChartCard";

type Series = { key: string; name: string; slot: number };

/** Two (or a few) named measures compared per category — grouped, not
 * stacked, so each measure keeps its own baseline. Used for
 * injected-vs-found defect counts. Legend always shown for 2+ series. */
export function GroupedBarChart({
  data,
  categoryKey,
  series,
  height = 280,
}: {
  data: Record<string, unknown>[];
  categoryKey: string;
  series: Series[];
  height?: number;
}) {
  const dark = useIsDark();
  if (data.length === 0) return <EmptyState message="No data for the selected filters." />;
  const chrome = dark ? CHART_CHROME.dark : CHART_CHROME.light;

  return (
    <ResponsiveContainer width="100%" height={height}>
      <BarChart data={data} layout="vertical" margin={{ top: 4, right: 24, bottom: 4, left: 8 }}>
        <CartesianGrid stroke={chrome.gridline} horizontal={false} />
        <XAxis type="number" stroke={chrome.axis} tick={{ fill: chrome.mutedInk, fontSize: 11 }} tickLine={false} axisLine={{ stroke: chrome.axis }} />
        <YAxis type="category" dataKey={categoryKey} stroke={chrome.axis} tick={{ fill: chrome.secondaryInk, fontSize: 11 }} tickLine={false} axisLine={false} width={150} />
        <Tooltip content={ChartTooltip} cursor={{ fill: chrome.gridline, opacity: 0.4 }} />
        <Legend wrapperStyle={{ fontSize: 12, color: chrome.secondaryInk }} />
        {series.map((s) => (
          <Bar key={s.key} dataKey={s.key} name={s.name} fill={seriesColor(s.slot, dark)} radius={[0, 4, 4, 0]} maxBarSize={14} isAnimationActive={false} />
        ))}
      </BarChart>
    </ResponsiveContainer>
  );
}
