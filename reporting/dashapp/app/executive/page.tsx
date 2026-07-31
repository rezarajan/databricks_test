import { resolveFilters, loadFilterOptions, type SearchParams } from "@/lib/filters";
import { getOverallMetrics, getDistrictBreakdown } from "@/lib/queries";
import { FilterBar } from "@/components/FilterBar";
import { StatTile } from "@/components/StatTile";
import { ChartCard } from "@/components/ChartCard";
import { BarCompareChart } from "@/components/charts/BarCompareChart";
import { TrendLineChart } from "@/components/charts/TrendLineChart";
import { DataTable } from "@/components/DataTable";
import { pct, pctPoints, num } from "@/lib/format";

// Explicit — don't rely on Next.js's implicit "reads searchParams" dynamic
// detection; force per-request rendering so this page never gets prerendered
// against a build environment with no DATABRICKS_TOKEN configured.
export const dynamic = "force-dynamic";

export default async function ExecutivePage({ searchParams }: { searchParams: SearchParams }) {
  const filters = await resolveFilters(searchParams);
  const [{ rows: overallRows }, { rows: districtRows }, filterOptions] = await Promise.all([
    getOverallMetrics(filters),
    getDistrictBreakdown(filters),
    loadFilterOptions(filters),
  ]);

  const sorted = [...overallRows].sort((a, b) => a.academic_year.localeCompare(b.academic_year));
  const headline = sorted[sorted.length - 1];

  const districtChartData = districtRows.map((r) => ({
    name: r.district_name,
    attendance_rate: r.attendance_rate,
  }));
  const districtAssessmentData = districtRows.map((r) => ({
    name: r.district_name,
    avg_assessment_pct: r.avg_assessment_pct,
  }));

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-xl font-semibold">Executive Overview</h1>
        <p className="text-sm text-base-content/60">System-wide KPIs across every district and school.</p>
      </div>

      <FilterBar years={filterOptions.years} districts={filterOptions.districts} schools={filterOptions.schools} />

      {headline ? (
        <div className="grid grid-cols-2 gap-4 lg:grid-cols-5">
          <StatTile label="Enrolled students" value={num(headline.enrolled_count)} hint={headline.academic_year} />
          <StatTile
            label="Attendance rate"
            value={pct(headline.attendance_rate)}
            tone={headline.attendance_rate >= 0.92 ? "good" : headline.attendance_rate >= 0.85 ? "warning" : "critical"}
          />
          <StatTile
            label="Chronic absenteeism"
            value={pct(headline.chronic_absentee_rate)}
            tone={headline.chronic_absentee_rate <= 0.1 ? "good" : headline.chronic_absentee_rate <= 0.2 ? "warning" : "critical"}
          />
          <StatTile label="Assessment participation" value={pct(headline.assessment_participation_rate)} />
          <StatTile label="Avg. assessment score" value={pctPoints(headline.avg_assessment_pct)} />
        </div>
      ) : (
        <div className="alert alert-warning text-sm">No mart_metrics_overall rows for the selected filters.</div>
      )}

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        <ChartCard title="Attendance rate by district" subtitle="Share of school days present, current selection">
          <BarCompareChart
            data={districtChartData}
            categoryKey="name"
            valueKey="attendance_rate"
            valueFormat="percent0"
          />
        </ChartCard>

        <ChartCard title="Average assessment score by district" subtitle="Percent of max score, across subjects">
          <BarCompareChart
            data={districtAssessmentData}
            categoryKey="name"
            valueKey="avg_assessment_pct"
            valueFormat="score0"
          />
        </ChartCard>
      </div>

      <ChartCard title="Year over year" subtitle="Overall attendance rate by academic year">
        <TrendLineChart
          data={sorted.map((r) => ({ academic_year: r.academic_year, attendance_rate: r.attendance_rate }))}
          xKey="academic_year"
          yKey="attendance_rate"
          yFormat="percent0"
        />
      </ChartCard>

      <ChartCard title="District detail" subtitle="Full KPI breakdown for the current filter selection">
        <DataTable
          rows={districtRows}
          columns={[
            { key: "district_name", header: "District" },
            { key: "academic_year", header: "Year" },
            { key: "enrolled_count", header: "Enrolled", align: "right", render: (r) => num(r.enrolled_count) },
            { key: "attendance_rate", header: "Attendance", align: "right", render: (r) => pct(r.attendance_rate) },
            { key: "chronic_absentee_rate", header: "Chronic absentee", align: "right", render: (r) => pct(r.chronic_absentee_rate) },
            { key: "avg_assessment_pct", header: "Avg. score", align: "right", render: (r) => pctPoints(r.avg_assessment_pct) },
          ]}
        />
      </ChartCard>
    </div>
  );
}
