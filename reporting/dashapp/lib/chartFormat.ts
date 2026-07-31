/**
 * Named tick/value formats for chart axes. A plain string enum (not a
 * function prop) on purpose: React Server Components cannot pass functions
 * to Client Components across the serialization boundary, and every chart
 * in this app is rendered from a Server Component page. Add a case here
 * rather than threading a formatter callback through props.
 */
export type ValueFormat = "percent0" | "percent1" | "score0" | "raw";

export function formatValue(v: number, format: ValueFormat = "raw"): string {
  switch (format) {
    case "percent0":
      return `${Math.round(v * 100)}%`;
    case "percent1":
      return `${(v * 100).toFixed(1)}%`;
    case "score0":
      return `${Math.round(v)}%`;
    default:
      return v.toLocaleString();
  }
}
