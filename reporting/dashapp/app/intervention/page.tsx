import { resolveFilters, loadFilterOptions, type SearchParams } from "@/lib/filters";
import { getInterventionImpact } from "@/lib/queries";
import { FilterBar } from "@/components/FilterBar";
import { ChartCard, PendingBanner } from "@/components/ChartCard";
import { StatTile } from "@/components/StatTile";
import { DataTable } from "@/components/DataTable";
import { InterventionLineChart } from "@/components/charts/InterventionLineChart";
import { GroupedBarChart } from "@/components/charts/GroupedBarChart";
import { pct, pctPoints, num } from "@/lib/format";

export const dynamic = "force-dynamic";

export default async function InterventionPage({ searchParams }: { searchParams: SearchParams }) {
  const filters = await resolveFilters(searchParams);
  const filterOptions = await loadFilterOptions(filters);
  const districtName = filters.district
    ? filterOptions.districts.find((d) => String(d.district_id) === filters.district)?.district_name ?? null
    : null;

  const { rows, pending } = await getInterventionImpact({ ...filters, districtName });

  const treated = rows.filter((r) => r.is_treated);
  const byMonth = new Map<number, { sum: number; n: number }>();
  for (const r of treated) {
    if (r.months_since_start === null) continue;
    const bucket = byMonth.get(r.months_since_start) ?? { sum: 0, n: 0 };
    bucket.sum += r.attendance_rate;
    bucket.n += 1;
    byMonth.set(r.months_since_start, bucket);
  }
  const trendData = [...byMonth.entries()]
    .sort(([a], [b]) => a - b)
    .map(([month, { sum, n }]) => ({ months_since_start: month, treated_attendance_rate: sum / n }));

  function avgBy(period: string, key: "attendance_rate" | "assessment_avg") {
    const subset = rows.filter((r) => r.period === period);
    if (subset.length === 0) return null;
    return subset.reduce((s, r) => s + r[key], 0) / subset.length;
  }

  const periodBarData = ["pre", "post", "control"].map((period) => ({
    period: period === "pre" ? "Pre-intervention" : period === "post" ? "Post-intervention" : "Control",
    attendance_pct: (avgBy(period, "attendance_rate") ?? 0) * 100,
    assessment_avg: avgBy(period, "assessment_avg") ?? 0,
  }));

  const preAttendance = avgBy("pre", "attendance_rate");
  const postAttendance = avgBy("post", "attendance_rate");
  const controlAttendance = avgBy("control", "attendance_rate");
  const uplift = preAttendance !== null && postAttendance !== null ? postAttendance - preAttendance : null;

  const treatedSchoolCount = new Set(treated.map((r) => r.school_id)).size;
  const controlSchoolCount = new Set(rows.filter((r) => r.period === "control").map((r) => r.school_id)).size;

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-xl font-semibold">Intervention Impact</h1>
        <p className="text-sm text-base-content/60">
          Pre/post uplift for schools receiving an intervention, vs. matched untreated control schools —
          gold.mart_intervention_impact.
        </p>
      </div>

      {pending && (
        <PendingBanner message="gold.mart_intervention_impact does not exist yet (pending Stream B — datagen + dbt). This page is wired against the frozen mart signature from docs/plans/phase-next.md and will populate automatically once that mart lands; charts below render their empty state." />
      )}

      <FilterBar years={filterOptions.years} districts={filterOptions.districts} schools={filterOptions.schools} />

      <div className="grid grid-cols-2 gap-4 lg:grid-cols-4">
        <StatTile label="Treated schools" value={num(treatedSchoolCount)} />
        <StatTile label="Control schools" value={num(controlSchoolCount)} />
        <StatTile
          label="Attendance uplift (pre → post)"
          value={uplift !== null ? `${uplift >= 0 ? "+" : ""}${(uplift * 100).toFixed(1)} pp` : "—"}
          tone={uplift !== null ? (uplift > 0 ? "good" : "critical") : "neutral"}
        />
        <StatTile
          label="Post vs. control gap"
          value={postAttendance !== null && controlAttendance !== null ? `${((postAttendance - controlAttendance) * 100).toFixed(1)} pp` : "—"}
        />
      </div>

      <ChartCard title="Attendance rate: treated schools, months since intervention" subtitle="Averaged across all treated schools in the current selection">
        <InterventionLineChart
          data={trendData.map((d) => ({ months_since_start: d.months_since_start, treated_attendance_rate: d.treated_attendance_rate, control_attendance_rate: controlAttendance }))}
          xKey="months_since_start"
          treatedKey="treated_attendance_rate"
          controlKey="control_attendance_rate"
          yFormat="percent0"
        />
      </ChartCard>

      <ChartCard title="Difference-in-differences: pre / post / control" subtitle="Attendance rate (%) and average assessment score (%), same 0–100 scale">
        <GroupedBarChart
          data={periodBarData}
          categoryKey="period"
          series={[
            { key: "attendance_pct", name: "Attendance rate (%)", slot: 0 },
            { key: "assessment_avg", name: "Avg. assessment score (%)", slot: 2 },
          ]}
          height={220}
        />
      </ChartCard>

      <ChartCard title="Row detail" subtitle="Raw mart rows for the current selection (first 200)">
        <DataTable
          rows={rows.slice(0, 200)}
          columns={[
            { key: "school_name", header: "School" },
            { key: "school_profile", header: "Profile" },
            { key: "period", header: "Period" },
            { key: "metric_date", header: "Month" },
            { key: "attendance_rate", header: "Attendance", align: "right", render: (r) => pct(r.attendance_rate) },
            { key: "assessment_avg", header: "Assessment", align: "right", render: (r) => pctPoints(r.assessment_avg) },
          ]}
          maxHeight="20rem"
        />
      </ChartCard>
    </div>
  );
}
