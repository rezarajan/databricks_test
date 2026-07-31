import { getRunSummaryTrend, getLatestCheckResults, getDefectSummary, getLatestFreshness } from "@/lib/queries";
import { ChartCard, PendingBanner } from "@/components/ChartCard";
import { StatTile } from "@/components/StatTile";
import { DataTable } from "@/components/DataTable";
import { StatusStackedBar } from "@/components/charts/StatusStackedBar";
import { GroupedBarChart } from "@/components/charts/GroupedBarChart";
import { num } from "@/lib/format";

// No searchParams here (DQ checks aren't sliced by year/district/school), so
// Next.js would otherwise try to statically prerender this page at build
// time -- which would call Databricks with no token/env configured. Force
// it dynamic (rendered per-request) like the filtered dashboards.
export const dynamic = "force-dynamic";

export default async function QualityPage() {
  const [{ rows: runRows }, { rows: checkRows }, { rows: defectRows }, { rows: freshnessRows }] = await Promise.all([
    getRunSummaryTrend(),
    getLatestCheckResults(),
    getDefectSummary(),
    getLatestFreshness(),
  ]);

  const latestRun = runRows[0];
  const failingChecks = checkRows.filter((r) => r.status !== "pass");
  const staleAssets = freshnessRows.filter((r) => r.status !== "ok" && r.status !== "fresh");

  const defectChartData = defectRows.slice(0, 10).map((r) => ({
    name: r.table_name === r.defect_type ? r.table_name : `${r.table_name} · ${r.defect_type}`,
    injected: r.injected_count,
    found: r.found_count,
  }));

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-xl font-semibold">Data Quality</h1>
        <p className="text-sm text-base-content/60">
          dbt test results, injected-defect ground truth, and source freshness from the latest pipeline run. These
          checks are pipeline-wide (not sliced by academic year / district / school).
        </p>
      </div>

      {latestRun ? (
        <div className="grid grid-cols-2 gap-4 lg:grid-cols-4">
          <StatTile
            label="Latest run pass rate"
            value={latestRun.total ? `${Math.round((latestRun.passed / latestRun.total) * 100)}%` : "—"}
            hint={new Date(latestRun.run_started_at).toLocaleString()}
            tone={latestRun.failed > 0 ? "critical" : latestRun.warned > 0 ? "warning" : "good"}
          />
          <StatTile label="Total checks" value={num(latestRun.total)} />
          <StatTile label="Failed checks" value={num(latestRun.failed)} tone={latestRun.failed > 0 ? "critical" : "good"} />
          <StatTile label="Models built" value={num(latestRun.models_built)} hint={`${num(latestRun.models_failed)} failed`} />
        </div>
      ) : (
        <PendingBanner message="No dq.run_summary rows yet — run `just quality` after a dbt build." />
      )}

      <ChartCard title="Latest test run breakdown" subtitle="dbt test results by outcome">
        {latestRun ? (
          <StatusStackedBar
            segments={[
              { label: "Passed", value: latestRun.passed, tone: "good" },
              { label: "Warned", value: latestRun.warned, tone: "warning" },
              { label: "Failed", value: latestRun.failed, tone: "critical" },
            ]}
          />
        ) : (
          <span className="text-sm text-base-content/50">No data.</span>
        )}
      </ChartCard>

      <ChartCard title="Injected defects vs. detected" subtitle="Ground-truth DQ defects (datagen) vs. what dbt tests actually found">
        <GroupedBarChart
          data={defectChartData}
          categoryKey="name"
          series={[
            { key: "injected", name: "Injected", slot: 0 },
            { key: "found", name: "Found", slot: 2 },
          ]}
        />
      </ChartCard>

      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        <ChartCard title="Failing / warning checks" subtitle={`${failingChecks.length} of ${checkRows.length} checks in the latest run`}>
          <DataTable
            rows={failingChecks}
            emptyMessage="All checks passed in the latest run."
            columns={[
              { key: "node_name", header: "Test" },
              {
                key: "status",
                header: "Status",
                render: (r) => (
                  <span className={`badge badge-sm ${r.status === "fail" ? "badge-error" : "badge-warning"}`}>{r.status}</span>
                ),
              },
              { key: "column_name", header: "Column" },
              { key: "failures", header: "Failures", align: "right", render: (r) => num(r.failures) },
            ]}
          />
        </ChartCard>

        <ChartCard title="Source freshness" subtitle={`${staleAssets.length} stale of ${freshnessRows.length} tracked assets`}>
          <DataTable
            rows={freshnessRows}
            columns={[
              { key: "table_name", header: "Table" },
              {
                key: "age_seconds",
                header: "Age (h)",
                align: "right",
                render: (r) => (r.age_seconds !== null && r.age_seconds !== undefined ? (r.age_seconds / 3600).toFixed(1) : "—"),
              },
              {
                key: "status",
                header: "Status",
                render: (r) => (
                  <span className={`badge badge-sm ${r.status === "ok" || r.status === "fresh" ? "badge-success" : "badge-error"}`}>
                    {r.status}
                  </span>
                ),
              },
            ]}
          />
        </ChartCard>
      </div>
    </div>
  );
}
