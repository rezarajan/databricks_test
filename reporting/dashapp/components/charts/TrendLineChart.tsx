"use client";

import { Line, LineChart, XAxis, YAxis, CartesianGrid, Tooltip, ResponsiveContainer, ReferenceLine } from "recharts";
import { useIsDark } from "../theme";
import { CHART_CHROME, seriesColor } from "@/lib/palette";
import { ChartTooltip } from "./ChartTooltip";
import { EmptyState } from "../ChartCard";
import { formatValue, type ValueFormat } from "@/lib/chartFormat";

type Props = {
  data: Record<string, unknown>[];
  xKey: string;
  yKey: string;
  yFormat?: ValueFormat;
  referenceX?: string | number;
  referenceLabel?: string;
};

/** Single-measure trend over time — one axis, one hue (categorical slot 1),
 * thin 2px line, no markers except on hover (Recharts' built-in active dot). */
export function TrendLineChart({ data, xKey, yKey, yFormat, referenceX, referenceLabel }: Props) {
  const dark = useIsDark();
  if (data.length === 0) return <EmptyState message="No data for the selected filters." />;
  const chrome = dark ? CHART_CHROME.dark : CHART_CHROME.light;
  const color = seriesColor(0, dark);
  const formatter = (v: number) => formatValue(v, yFormat);

  return (
    <ResponsiveContainer width="100%" height={260}>
      <LineChart data={data} margin={{ top: 8, right: 16, bottom: 0, left: 0 }}>
        <CartesianGrid stroke={chrome.gridline} vertical={false} />
        <XAxis dataKey={xKey} stroke={chrome.axis} tick={{ fill: chrome.mutedInk, fontSize: 11 }} tickLine={false} axisLine={{ stroke: chrome.axis }} />
        <YAxis
          stroke={chrome.axis}
          tick={{ fill: chrome.mutedInk, fontSize: 11 }}
          tickLine={false}
          axisLine={false}
          tickFormatter={formatter}
          width={48}
        />
        <Tooltip content={ChartTooltip} />
        {referenceX !== undefined && (
          <ReferenceLine x={referenceX} stroke={chrome.axis} strokeDasharray="4 4" label={{ value: referenceLabel, fill: chrome.mutedInk, fontSize: 11, position: "insideTopRight" }} />
        )}
        <Line type="monotone" dataKey={yKey} stroke={color} strokeWidth={2} dot={false} activeDot={{ r: 4 }} isAnimationActive={false} />
      </LineChart>
    </ResponsiveContainer>
  );
}
