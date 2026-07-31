"use client";

import { Bar, BarChart, XAxis, YAxis, CartesianGrid, Tooltip, ResponsiveContainer, Cell } from "recharts";
import { useIsDark } from "../theme";
import { CHART_CHROME, seriesColor, STATUS } from "@/lib/palette";
import { ChartTooltip } from "./ChartTooltip";
import { EmptyState } from "../ChartCard";
import { formatValue, type ValueFormat } from "@/lib/chartFormat";

type Tone = "good" | "warning" | "serious" | "critical";

type Props = {
  data: Record<string, unknown>[];
  categoryKey: string;
  valueKey: string;
  valueFormat?: ValueFormat;
  height?: number;
  /** Optional per-row status coloring (e.g. chronic absenteeism severity)
   * instead of the flat categorical slot-1 fill. Rows carry their own tone
   * (`toneKey`) rather than a callback — Server Components can't pass
   * functions to Client Components, so classification happens where the
   * data is built (the page), not here. Status colors are reserved and
   * never doubled as a categorical series color elsewhere in the chart. */
  toneKey?: string;
};

/** Single-measure comparison across entities — one hue for all bars (no
 * rainbow-per-category anti-pattern) unless a status encoding is supplied. */
export function BarCompareChart({ data, categoryKey, valueKey, valueFormat, height = 280, toneKey }: Props) {
  const dark = useIsDark();
  if (data.length === 0) return <EmptyState message="No data for the selected filters." />;
  const chrome = dark ? CHART_CHROME.dark : CHART_CHROME.light;
  const base = seriesColor(0, dark);
  const formatter = (v: number) => formatValue(v, valueFormat);

  return (
    <ResponsiveContainer width="100%" height={height}>
      <BarChart data={data} layout="vertical" margin={{ top: 4, right: 24, bottom: 4, left: 8 }}>
        <CartesianGrid stroke={chrome.gridline} horizontal={false} />
        <XAxis type="number" stroke={chrome.axis} tick={{ fill: chrome.mutedInk, fontSize: 11 }} tickLine={false} axisLine={{ stroke: chrome.axis }} tickFormatter={formatter} />
        <YAxis
          type="category"
          dataKey={categoryKey}
          stroke={chrome.axis}
          tick={{ fill: chrome.secondaryInk, fontSize: 11 }}
          tickLine={false}
          axisLine={false}
          width={140}
        />
        <Tooltip content={ChartTooltip} cursor={{ fill: chrome.gridline, opacity: 0.4 }} />
        <Bar dataKey={valueKey} radius={[0, 4, 4, 0]} isAnimationActive={false} maxBarSize={22}>
          {data.map((row, i) => {
            const tone = toneKey ? (row[toneKey] as Tone | undefined) : undefined;
            return <Cell key={i} fill={tone ? STATUS[tone] : base} />;
          })}
        </Bar>
      </BarChart>
    </ResponsiveContainer>
  );
}
