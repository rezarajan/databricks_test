import { resolveFilters, loadFilterOptions, type SearchParams } from "@/lib/filters";
import { getSchoolAttendanceTable, getAttendanceMonthlyTrend, getChronicAbsenteeismBySchool } from "@/lib/queries";
import { FilterBar } from "@/components/FilterBar";
import { ChartCard } from "@/components/ChartCard";
import { StatTile } from "@/components/StatTile";
import { TrendLineChart } from "@/components/charts/TrendLineChart";
import { BarCompareChart } from "@/components/charts/BarCompareChart";
import { DataTable } from "@/components/DataTable";
import { pct, num } from "@/lib/format";

export const dynamic = "force-dynamic";

export default async function AttendancePage({ searchParams }: { searchParams: SearchParams }) {
  const filters = await resolveFilters(searchParams);
  const [{ rows: schoolRows }, { rows: trendRows }, { rows: chronicRows }, filterOptions] = await Promise.all([
    getSchoolAttendanceTable(filters),
    getAttendanceMonthlyTrend(filters),
    getChronicAbsenteeismBySchool(filters),
    loadFilterOptions(filters),
  ]);

  const avgRate = schoolRows.length
    ? schoolRows.reduce((s, r) => s + r.attendance_rate * r.enrolled_count, 0) / schoolRows.reduce((s, r) => s + r.enrolled_count, 0)
    : null;
  const totalChronic = chronicRows.reduce((s, r) => s + r.chronic_count, 0);
  const totalStudents = chronicRows.reduce((s, r) => s + r.student_count, 0);
  const worstSchool = [...schoolRows].sort((a, b) => a.attendance_rate - b.attendance_rate)[0];

  const trendChartData = trendRows.map((r) => ({
    month: r.month.slice(0, 7),
    attendance_rate: r.recorded_count > 0 ? r.present_count / r.recorded_count : 0,
  }));

  const chronicChartData = [...chronicRows]
    .sort((a, b) => b.chronic_count - a.chronic_count)
    .slice(0, 12)
    .map((r) => ({
      name: r.school_name,
      chronic_count: r.chronic_count,
      // Precomputed here (Server Component) rather than a callback prop —
      // Server Components can't pass functions to Client Components.
      tone: r.chronic_count > 20 ? "critical" : r.chronic_count > 8 ? "warning" : "good",
    }));

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-xl font-semibold">Attendance Operations</h1>
        <p className="text-sm text-base-content/60">Daily/monthly attendance trend, school comparison and chronic absenteeism.</p>
      </div>

      <FilterBar years={filterOptions.years} districts={filterOptions.districts} schools={filterOptions.schools} />

      <div className="grid grid-cols-2 gap-4 lg:grid-cols-4">
        <StatTile label="Weighted attendance rate" value={pct(avgRate)} />
        <StatTile
          label="Chronic absentees"
          value={num(totalChronic)}
          hint={totalStudents ? `${((totalChronic / totalStudents) * 100).toFixed(1)}% of ${num(totalStudents)} students` : undefined}
          tone={totalStudents && totalChronic / totalStudents > 0.15 ? "serious" : "neutral"}
        />
        <StatTile label="Schools in view" value={num(schoolRows.length)} />
        <StatTile
          label="Lowest-attendance school"
          value={worstSchool ? pct(worstSchool.attendance_rate) : "—"}
          hint={worstSchool?.school_name}
          tone="warning"
        />
      </div>

      <ChartCard title="Monthly attendance trend" subtitle="Present ÷ recorded, by calendar month">
        <TrendLineChart data={trendChartData} xKey="month" yKey="attendance_rate" yFormat="percent0" />
      </ChartCard>

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        <ChartCard title="Chronic absentee count by school" subtitle="Top 12 in current selection">
          <BarCompareChart data={chronicChartData} categoryKey="name" valueKey="chronic_count" toneKey="tone" />
        </ChartCard>

        <ChartCard title="School detail" subtitle="Attendance + chronic-absentee rate per school">
          <DataTable
            rows={schoolRows}
            columns={[
              { key: "school_name", header: "School" },
              { key: "district_name", header: "District" },
              { key: "enrolled_count", header: "Enrolled", align: "right", render: (r) => num(r.enrolled_count) },
              { key: "attendance_rate", header: "Attendance", align: "right", render: (r) => pct(r.attendance_rate) },
              { key: "chronic_absentee_rate", header: "Chronic", align: "right", render: (r) => pct(r.chronic_absentee_rate) },
            ]}
            maxHeight="24rem"
          />
        </ChartCard>
      </div>
    </div>
  );
}
