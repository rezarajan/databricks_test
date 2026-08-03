import "server-only";
import { listYears, listDistricts, listSchools, type Filters } from "./queries";

export type SearchParams = Promise<Record<string, string | string[] | undefined>>;

function first(v: string | string[] | undefined): string | undefined {
  return Array.isArray(v) ? v[0] : v;
}

export async function resolveFilters(searchParams: SearchParams): Promise<Filters> {
  const sp = await searchParams;
  return {
    year: first(sp.year) || null,
    district: first(sp.district) || null,
    school: first(sp.school) || null,
  };
}

export async function loadFilterOptions(f: Pick<Filters, "district">) {
  const [years, districts, schools] = await Promise.all([listYears(), listDistricts(), listSchools(f)]);
  return {
    years: years.rows.map((r) => r.academic_year),
    districts: districts.rows,
    schools: schools.rows,
  };
}
