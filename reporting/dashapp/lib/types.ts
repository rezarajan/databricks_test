/** Shared filter shape threaded through every dashboard page via the URL
 * search params (`?year=2025&district=1&school=3`). Kept as strings because
 * that's what Next.js searchParams give us; parsed at the query boundary. */
export type DashboardFilters = {
  year?: string;
  district?: string;
  school?: string;
};

export type FilterOption = { value: string; label: string };

export type YearRow = { academic_year: string };
export type DistrictRow = { district_id: number; district_name: string };
export type SchoolRow = { school_id: number; school_name: string; district_id: number };
