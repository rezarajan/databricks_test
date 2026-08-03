import { EmptyState } from "./ChartCard";

export type Column<T> = {
  key: keyof T;
  header: string;
  align?: "left" | "right";
  render?: (row: T) => React.ReactNode;
};

export function DataTable<T extends Record<string, unknown>>({
  rows,
  columns,
  emptyMessage = "No rows.",
  maxHeight = "20rem",
}: {
  rows: T[];
  columns: Column<T>[];
  emptyMessage?: string;
  maxHeight?: string;
}) {
  if (rows.length === 0) return <EmptyState message={emptyMessage} />;

  return (
    <div className="overflow-auto rounded-lg border border-base-300" style={{ maxHeight }}>
      <table className="table table-sm table-pin-rows">
        <thead>
          <tr className="bg-base-200">
            {columns.map((c) => (
              <th key={String(c.key)} className={c.align === "right" ? "text-right" : "text-left"}>
                {c.header}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {rows.map((row, i) => (
            <tr key={i}>
              {columns.map((c) => (
                <td
                  key={String(c.key)}
                  className={`tabular-nums ${c.align === "right" ? "text-right" : "text-left"}`}
                >
                  {c.render ? c.render(row) : String(row[c.key] ?? "—")}
                </td>
              ))}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
