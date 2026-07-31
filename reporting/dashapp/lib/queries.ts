import "server-only";
import { z } from "zod";
import { executeStatement, type SqlParameter } from "./databricks";

// ---------------------------------------------------------------------------
// The allow-list. Every statement the app can ever run against the
// Databricks warehouse is a literal string constant in THIS file, scoped to
// `lakehouse.gold.*` / `lakehouse.dq.*`. Filter values (academic year,
// district, school) are never concatenated into SQL text — they are always
// bound as named parameters (`:year`, `:district_id`, `:school_id`) sent
// separately to the Statement Execution API, and validated with zod before
// that. There is no code path from a browser request to arbitrary SQL: the
// UI never sends SQL, only a page navigation; Server Components call the
// typed functions below directly.
// ---------------------------------------------------------------------------

export type Filters = {
  year?: string | null;
  district?: string | null;
  school?: string | null;
};

const yearField = z
  .string()
  .regex(/^\d{4}$/)
  .nullish()
  .transform((v) => v ?? null);
const idField = z
  .string()
  .regex(/^\d+$/)
  .nullish()
  .transform((v) => v ?? null);

const filtersSchema = z.object({
  year: yearField,
  district: idField,
  school: idField,
});

function normalize(f: Filters) {
  return filtersSchema.parse({
    year: f.year ?? null,
    district: f.district ?? null,
    school: f.school ?? null,
  });
}

function commonParams(f: Filters): SqlParameter[] {
  const n = normalize(f);
  return [
    { name: "year", value: n.year, type: "STRING" },
    { name: "district_id", value: n.district, type: "BIGINT" },
    { name: "school_id", value: n.school, type: "BIGINT" },
  ];
}

// --- Filter dropdown data -----------------------------------------------

export type YearRow = { academic_year: string };
export async function listYears() {
  return executeStatement<YearRow>(
    "SELECT DISTINCT academic_year FROM lakehouse.gold.mart_metrics_overall ORDER BY academic_year DESC",
  );
}

export type DistrictRow = { district_id: number; district_name: string };
export async function listDistricts() {
  return executeStatement<DistrictRow>(
    "SELECT district_id, district_name FROM lakehouse.gold.dim_district ORDER BY district_name",
  );
}

export type SchoolRow = { school_id: number; school_name: string; district_id: number };
export async function listSchools(f: Pick<Filters, "district">) {
  const n = normalize(f);
  return executeStatement<SchoolRow>(
    `SELECT school_id, school_name, district_id
     FROM lakehouse.gold.dim_school
     WHERE (:district_id IS NULL OR district_id = :district_id)
     ORDER BY school_name`,
    [{ name: "district_id", value: n.district, type: "BIGINT" }],
  );
}

// --- Executive dashboard ---------------------------------------------------

export type OverallMetricsRow = {
  academic_year: string;
  enrolled_count: number;
  present_count: number;
  absent_count: number;
  attendance_rate: number;
  chronic_absentee_rate: number;
  assessment_participation_rate: number;
  avg_assessment_pct: number;
};
export async function getOverallMetrics(f: Pick<Filters, "year">) {
  const n = normalize(f);
  return executeStatement<OverallMetricsRow>(
    `SELECT * FROM lakehouse.gold.mart_metrics_overall
     WHERE (:year IS NULL OR academic_year = :year)
     ORDER BY academic_year`,
    [{ name: "year", value: n.year, type: "STRING" }],
  );
}

export type DistrictBreakdownRow = {
  district_id: number;
  district_name: string;
  academic_year: string;
  enrolled_count: number;
  attendance_rate: number;
  chronic_absentee_rate: number;
  assessment_participation_rate: number;
  avg_assessment_pct: number;
};
export async function getDistrictBreakdown(f: Pick<Filters, "year" | "district">) {
  const n = normalize(f);
  return executeStatement<DistrictBreakdownRow>(
    `SELECT dd.district_id, dd.district_name, m.academic_year, m.enrolled_count,
            m.attendance_rate, m.chronic_absentee_rate,
            m.assessment_participation_rate, m.avg_assessment_pct
     FROM lakehouse.gold.mart_metrics_attendance_district m
     JOIN lakehouse.gold.dim_district dd ON dd.district_id = m.district_id
     WHERE (:year IS NULL OR m.academic_year = :year)
       AND (:district_id IS NULL OR m.district_id = :district_id)
     ORDER BY dd.district_name`,
    [
      { name: "year", value: n.year, type: "STRING" },
      { name: "district_id", value: n.district, type: "BIGINT" },
    ],
  );
}

// --- Attendance Operations dashboard ---------------------------------------

export type SchoolAttendanceRow = {
  school_id: number;
  school_name: string;
  district_name: string;
  academic_year: string;
  enrolled_count: number;
  attendance_rate: number;
  chronic_absentee_rate: number;
};
export async function getSchoolAttendanceTable(f: Filters) {
  const params = commonParams(f);
  return executeStatement<SchoolAttendanceRow>(
    `SELECT sc.school_id, sc.school_name, dd.district_name, m.academic_year,
            m.enrolled_count, m.attendance_rate, m.chronic_absentee_rate
     FROM lakehouse.gold.mart_metrics_attendance_school m
     JOIN lakehouse.gold.dim_school sc ON sc.school_id = m.school_id
     JOIN lakehouse.gold.dim_district dd ON dd.district_id = sc.district_id
     WHERE (:year IS NULL OR m.academic_year = :year)
       AND (:district_id IS NULL OR sc.district_id = :district_id)
       AND (:school_id IS NULL OR m.school_id = :school_id)
     ORDER BY dd.district_name, sc.school_name`,
    params,
  );
}

export type MonthlyTrendRow = { month: string; present_count: number; recorded_count: number };
export async function getAttendanceMonthlyTrend(f: Filters) {
  const params = commonParams(f);
  return executeStatement<MonthlyTrendRow>(
    `SELECT CAST(date_trunc('month', a.attendance_date) AS STRING) AS month,
            sum(a.present_count) AS present_count,
            sum(a.recorded_count) AS recorded_count
     FROM lakehouse.gold.agg_attendance_school_daily a
     JOIN lakehouse.gold.dim_school sc ON sc.school_id = a.school_id
     JOIN lakehouse.gold.dim_date dd ON dd.date_day = a.attendance_date
     WHERE (:year IS NULL OR dd.academic_year = :year)
       AND (:district_id IS NULL OR sc.district_id = :district_id)
       AND (:school_id IS NULL OR a.school_id = :school_id)
     GROUP BY 1
     ORDER BY 1`,
    params,
  );
}

export type ChronicAbsenteeismRow = {
  school_id: number;
  school_name: string;
  district_name: string;
  student_count: number;
  chronic_count: number;
  avg_attendance_rate: number;
};
export async function getChronicAbsenteeismBySchool(f: Filters) {
  const params = commonParams(f);
  return executeStatement<ChronicAbsenteeismRow>(
    `SELECT sc.school_id, sc.school_name, dd.district_name,
            count(*) AS student_count,
            sum(CASE WHEN mp.is_chronic_absentee THEN 1 ELSE 0 END) AS chronic_count,
            avg(mp.attendance_rate) AS avg_attendance_rate
     FROM lakehouse.gold.mart_student_participation mp
     JOIN lakehouse.gold.dim_school sc ON sc.school_id = mp.school_id
     JOIN lakehouse.gold.dim_district dd ON dd.district_id = mp.district_id
     WHERE (:year IS NULL OR mp.academic_year = :year)
       AND (:district_id IS NULL OR mp.district_id = :district_id)
       AND (:school_id IS NULL OR mp.school_id = :school_id)
     GROUP BY sc.school_id, sc.school_name, dd.district_name
     ORDER BY chronic_count DESC`,
    params,
  );
}

export type AssessmentBySchoolRow = {
  school_id: number;
  school_name: string;
  subject: string;
  academic_year: string;
  participated_count: number;
  registered_count: number;
  avg_assessment_pct: number;
};
export async function getAssessmentBySchool(f: Filters) {
  const params = commonParams(f);
  return executeStatement<AssessmentBySchoolRow>(
    `SELECT sc.school_id, sc.school_name, a.subject, a.academic_year,
            sum(a.participated_count) AS participated_count,
            sum(a.registered_count) AS registered_count,
            avg(a.avg_assessment_pct) AS avg_assessment_pct
     FROM lakehouse.gold.agg_assessment_school a
     JOIN lakehouse.gold.dim_school sc ON sc.school_id = a.school_id
     WHERE (:year IS NULL OR a.academic_year = :year)
       AND (:district_id IS NULL OR sc.district_id = :district_id)
       AND (:school_id IS NULL OR a.school_id = :school_id)
     GROUP BY sc.school_id, sc.school_name, a.subject, a.academic_year
     ORDER BY sc.school_name, a.subject`,
    params,
  );
}

// --- Data Quality dashboard --------------------------------------------------

export type RunSummaryRow = {
  invocation_id: string;
  run_started_at: string;
  total: number;
  passed: number;
  warned: number;
  failed: number;
  skipped: number;
  models_built: number;
  models_failed: number;
};
export async function getRunSummaryTrend() {
  return executeStatement<RunSummaryRow>(
    "SELECT * FROM lakehouse.dq.run_summary ORDER BY run_started_at DESC LIMIT 20",
  );
}

export type CheckResultRow = {
  node_name: string;
  resource_type: string;
  test_severity: string;
  status: string;
  failures: number;
  execution_time_s: number;
  column_name: string | null;
  layer: string;
};
export async function getLatestCheckResults() {
  return executeStatement<CheckResultRow>(
    `WITH latest AS (SELECT max(run_started_at) AS m FROM lakehouse.dq.check_results)
     SELECT c.node_name, c.resource_type, c.test_severity, c.status, c.failures,
            c.execution_time_s, c.column_name, c.layer
     FROM lakehouse.dq.check_results c, latest
     WHERE c.run_started_at = latest.m
     ORDER BY (CASE c.status WHEN 'fail' THEN 0 WHEN 'warn' THEN 1 ELSE 2 END), c.node_name`,
  );
}

export type DefectSummaryRow = {
  defect_type: string;
  table_name: string;
  injected_count: number;
  found_count: number;
  found_minus_injected: number;
};
export async function getDefectSummary() {
  return executeStatement<DefectSummaryRow>(
    "SELECT * FROM lakehouse.dq.dq_source_defect_summary ORDER BY injected_count DESC",
  );
}

export type FreshnessRow = {
  source_name: string;
  table_name: string;
  max_loaded_at: string;
  age_seconds: number;
  status: string;
};
export async function getLatestFreshness() {
  return executeStatement<FreshnessRow>(
    `WITH latest AS (SELECT max(checked_at) AS m FROM lakehouse.dq.asset_freshness)
     SELECT f.source_name, f.table_name, f.max_loaded_at, f.age_seconds, f.status
     FROM lakehouse.dq.asset_freshness f, latest
     WHERE f.checked_at = latest.m
     ORDER BY f.table_name`,
  );
}

// --- Intervention Impact showcase ------------------------------------------
// gold.mart_intervention_impact — frozen signature, docs/plans/phase-next.md.
// Stream B may not have shipped the table yet; executeStatement() maps a
// TABLE_OR_VIEW_NOT_FOUND failure to { pending: true } rather than throwing,
// and the page renders a "pending Stream B" banner against this same schema.

export type InterventionImpactRow = {
  school_id: string;
  school_name: string;
  district_name: string;
  school_profile: string;
  is_treated: boolean;
  intervention_type: string | null;
  intervention_start: string | null;
  metric_date: string;
  months_since_start: number | null;
  period: string;
  attendance_rate: number;
  assessment_avg: number;
  enrolled_students: number;
};
export async function getInterventionImpact(f: Filters & { districtName?: string | null }) {
  const n = normalize(f);
  return executeStatement<InterventionImpactRow>(
    `SELECT school_id, school_name, district_name, school_profile, is_treated,
            intervention_type, CAST(intervention_start AS STRING) AS intervention_start,
            CAST(metric_date AS STRING) AS metric_date, months_since_start, period,
            attendance_rate, assessment_avg, enrolled_students
     FROM lakehouse.gold.mart_intervention_impact
     WHERE (:year IS NULL OR CAST(year(metric_date) AS STRING) = :year)
       AND (:district_name IS NULL OR district_name = :district_name)
       AND (:school_id IS NULL OR school_id = CAST(:school_id AS STRING))
     ORDER BY school_id, metric_date`,
    [
      { name: "year", value: n.year, type: "STRING" },
      { name: "district_name", value: f.districtName ?? null, type: "STRING" },
      { name: "school_id", value: n.school, type: "BIGINT" },
    ],
  );
}
