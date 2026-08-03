"use client";

import { Line, LineChart, XAxis, YAxis, CartesianGrid, Tooltip, Legend, ResponsiveContainer, ReferenceLine } from "recharts";
import { useIsDark } from "../theme";
import { CHART_CHROME, seriesColor } from "@/lib/palette";
import { ChartTooltip } from "./ChartTooltip";
import { EmptyState } from "../ChartCard";
import { formatValue, type ValueFormat } from "@/lib/chartFormat";

type Props = {
  data: Record<string, unknown>[];
  xKey: string;
  treatedKey: string;
  controlKey: string;
  yFormat?: ValueFormat;
};

/** Difference-in-differences line: treated vs control average, one x-axis
 * (months since intervention start), a reference line at 0 marking the
 * intervention. Two series → legend always present (per the dataviz skill's
 * accessibility rule), both also direct-labeled via the legend text. */
export function InterventionLineChart({ data, xKey, treatedKey, controlKey, yFormat }: Props) {
  const dark = useIsDark();
  if (data.length === 0) return <EmptyState message="No intervention-impact data yet — pending Stream B." />;
  const chrome = dark ? CHART_CHROME.dark : CHART_CHROME.light;
  const treatedColor = seriesColor(0, dark); // blue
  const controlColor = seriesColor(4, dark); // violet — distinct hue, not adjacent in ΔE ranking
  const formatter = (v: number) => formatValue(v, yFormat);

  return (
    <ResponsiveContainer width="100%" height={300}>
      <LineChart data={data} margin={{ top: 8, right: 16, bottom: 0, left: 0 }}>
        <CartesianGrid stroke={chrome.gridline} vertical={false} />
        <XAxis dataKey={xKey} stroke={chrome.axis} tick={{ fill: chrome.mutedInk, fontSize: 11 }} tickLine={false} axisLine={{ stroke: chrome.axis }} />
        <YAxis stroke={chrome.axis} tick={{ fill: chrome.mutedInk, fontSize: 11 }} tickLine={false} axisLine={false} tickFormatter={formatter} width={48} />
        <Tooltip content={ChartTooltip} />
        <Legend wrapperStyle={{ fontSize: 12, color: chrome.secondaryInk }} />
        <ReferenceLine x={0} stroke={chrome.axis} strokeDasharray="4 4" label={{ value: "Intervention start", fill: chrome.mutedInk, fontSize: 11, position: "top" }} />
        <Line type="monotone" name="Treated (turnaround)" dataKey={treatedKey} stroke={treatedColor} strokeWidth={2} dot={false} activeDot={{ r: 4 }} isAnimationActive={false} />
        <Line type="monotone" name="Control (struggling)" dataKey={controlKey} stroke={controlColor} strokeWidth={2} strokeDasharray="6 3" dot={false} activeDot={{ r: 4 }} isAnimationActive={false} />
      </LineChart>
    </ResponsiveContainer>
  );
}
