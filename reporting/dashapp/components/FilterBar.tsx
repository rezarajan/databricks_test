"use client";

import { useRouter, useSearchParams, usePathname } from "next/navigation";
import { useTransition } from "react";
import type { DistrictRow, SchoolRow } from "@/lib/queries";

type Props = {
  years: string[];
  districts: DistrictRow[];
  schools: SchoolRow[];
};

/** One row of DaisyUI selects driving academic year / district / school
 * filters. Changing a select pushes a new URL (search params only) — Next.js
 * re-renders the page's Server Component tree with the new params, which
 * re-runs the allow-listed queries server-side. There is no client-side
 * fetch of data here at all: only navigation. */
export function FilterBar({ years, districts, schools }: Props) {
  const router = useRouter();
  const pathname = usePathname();
  const searchParams = useSearchParams();
  const [isPending, startTransition] = useTransition();

  const year = searchParams.get("year") ?? "";
  const district = searchParams.get("district") ?? "";
  const school = searchParams.get("school") ?? "";

  function push(next: Record<string, string>) {
    const params = new URLSearchParams(searchParams.toString());
    for (const [k, v] of Object.entries(next)) {
      if (v) params.set(k, v);
      else params.delete(k);
    }
    startTransition(() => {
      router.push(`${pathname}?${params.toString()}`);
    });
  }

  return (
    <div className="flex flex-wrap items-end gap-3 rounded-box bg-base-100 border border-base-300 p-4">
      <label className="form-control w-full max-w-[9rem]">
        <span className="label-text text-xs mb-1">Academic year</span>
        <select
          className="select select-bordered select-sm"
          value={year}
          onChange={(e) => push({ year: e.target.value })}
        >
          <option value="">All years</option>
          {years.map((y) => (
            <option key={y} value={y}>
              {y}
            </option>
          ))}
        </select>
      </label>

      <label className="form-control w-full max-w-[12rem]">
        <span className="label-text text-xs mb-1">District</span>
        <select
          className="select select-bordered select-sm"
          value={district}
          onChange={(e) => push({ district: e.target.value, school: "" })}
        >
          <option value="">All districts</option>
          {districts.map((d) => (
            <option key={d.district_id} value={d.district_id}>
              {d.district_name}
            </option>
          ))}
        </select>
      </label>

      <label className="form-control w-full max-w-[14rem]">
        <span className="label-text text-xs mb-1">School</span>
        <select
          className="select select-bordered select-sm"
          value={school}
          onChange={(e) => push({ school: e.target.value })}
        >
          <option value="">All schools</option>
          {schools.map((s) => (
            <option key={s.school_id} value={s.school_id}>
              {s.school_name}
            </option>
          ))}
        </select>
      </label>

      {(year || district || school) && (
        <button
          type="button"
          className="btn btn-ghost btn-sm"
          onClick={() => push({ year: "", district: "", school: "" })}
        >
          Clear filters
        </button>
      )}

      {isPending && <span className="loading loading-spinner loading-sm text-primary" />}
    </div>
  );
}
