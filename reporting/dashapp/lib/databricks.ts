import "server-only";

// ---------------------------------------------------------------------------
// Server-side Databricks SQL Statement Execution API client.
//
// This module is the ONLY place in the app that ever sees the Databricks
// token. It is marked `server-only` (a build-time guard — importing it from
// a Client Component fails the build), reads the token from process.env
// (populated from a Key Vault secret ref in Azure — see
// infra/azure/modules/dashapp-runtime), and never returns the token or the
// raw request to a caller. Callers only ever get back typed row data.
//
// PRODUCTION note: DATABRICKS_TOKEN here is a demo-shortcut PAT. Replace with
// Databricks OAuth machine-to-machine (client_credentials grant) against the
// runner service principal (appId 333ec9ea-6c95-49e0-ad0e-336ba0f89819):
// exchange DATABRICKS_CLIENT_ID/DATABRICKS_CLIENT_SECRET for a short-lived
// bearer token (cache ~55 min, refresh on 401) instead of a static PAT. The
// call shape below (Authorization: Bearer <token>) is unchanged either way.
// ---------------------------------------------------------------------------

export type SqlParamType = "STRING" | "BIGINT" | "DOUBLE" | "BOOLEAN" | "DATE";

export type SqlParameter = {
  name: string;
  value: string | null;
  type: SqlParamType;
};

export type QueryResult<T extends Record<string, unknown> = Record<string, unknown>> = {
  columns: string[];
  rows: T[];
  /** True when the underlying table doesn't exist yet (e.g. gold.mart_intervention_impact
   * before Stream B lands it). The UI renders a "pending" state instead of erroring. */
  pending?: boolean;
};

type StatementState = "PENDING" | "RUNNING" | "SUCCEEDED" | "FAILED" | "CANCELED" | "CLOSED";

type StatementApiResponse = {
  statement_id: string;
  status: {
    state: StatementState;
    error?: { error_code?: string; message?: string };
  };
  manifest?: {
    schema: { columns: { name: string; type_name: string }[] };
  };
  result?: {
    data_array?: (string | null)[][];
  };
};

function env(name: string): string {
  const v = process.env[name];
  if (!v) throw new Error(`Missing required env var ${name}`);
  return v;
}

function apiBase(): string {
  return `https://${env("DATABRICKS_HOST")}/api/2.0/sql/statements`;
}

async function authHeader(): Promise<string> {
  return `Bearer ${env("DATABRICKS_TOKEN")}`;
}

/** Coerce the API's stringly-typed result cells into JS values by column type. */
function coerceCell(raw: string | null, typeName: string): unknown {
  if (raw === null) return null;
  switch (typeName) {
    case "LONG":
    case "INT":
    case "SHORT":
    case "BYTE":
      return Number(raw);
    case "DOUBLE":
    case "FLOAT":
    case "DECIMAL":
      return Number(raw);
    case "BOOLEAN":
      return raw === "true";
    default:
      return raw;
  }
}

const RETRYABLE_MISSING_TABLE_CODES = new Set([
  "TABLE_OR_VIEW_NOT_FOUND",
  "TABLE_OR_VIEW_NOT_FOUND_ERROR",
  "TABLE_UNRESOLVED",
]);

/**
 * Execute one already-vetted SQL statement (see lib/queries.ts — the ONLY
 * caller of this function outside tests) with bound named parameters against
 * the shared serverless warehouse. Polls until the statement finishes or a
 * wall-clock budget is exhausted.
 *
 * This function does not — and must not — accept a queryId or raw
 * user-controlled SQL. Allow-listing happens one layer up, in queries.ts,
 * which is the only module permitted to call this one.
 */
export async function executeStatement<T extends Record<string, unknown> = Record<string, unknown>>(
  statement: string,
  parameters: SqlParameter[] = [],
): Promise<QueryResult<T>> {
  const warehouseId = env("DATABRICKS_WAREHOUSE_ID");
  const headers = {
    Authorization: await authHeader(),
    "Content-Type": "application/json",
  };

  const submitRes = await fetch(apiBase(), {
    method: "POST",
    headers,
    body: JSON.stringify({
      warehouse_id: warehouseId,
      statement,
      parameters,
      wait_timeout: "30s",
      disposition: "INLINE",
      format: "JSON_ARRAY",
    }),
    cache: "no-store",
  });

  if (!submitRes.ok) {
    const text = await submitRes.text().catch(() => "");
    throw new Error(`Databricks statement submit failed: ${submitRes.status} ${text}`);
  }

  let payload = (await submitRes.json()) as StatementApiResponse;

  const deadline = Date.now() + 45_000;
  while (
    (payload.status.state === "PENDING" || payload.status.state === "RUNNING") &&
    Date.now() < deadline
  ) {
    await new Promise((r) => setTimeout(r, 750));
    const pollRes = await fetch(`${apiBase()}/${payload.statement_id}`, {
      method: "GET",
      headers,
      cache: "no-store",
    });
    if (!pollRes.ok) {
      const text = await pollRes.text().catch(() => "");
      throw new Error(`Databricks statement poll failed: ${pollRes.status} ${text}`);
    }
    payload = (await pollRes.json()) as StatementApiResponse;
  }

  if (payload.status.state === "FAILED") {
    const code = payload.status.error?.error_code ?? "";
    if (RETRYABLE_MISSING_TABLE_CODES.has(code) || /TABLE_OR_VIEW_NOT_FOUND/i.test(payload.status.error?.message ?? "")) {
      return { columns: [], rows: [], pending: true };
    }
    throw new Error(`Databricks statement failed [${code}]: ${payload.status.error?.message ?? "unknown error"}`);
  }

  if (payload.status.state !== "SUCCEEDED") {
    throw new Error(`Databricks statement ended in state ${payload.status.state}`);
  }

  const columns = payload.manifest?.schema.columns ?? [];
  const dataArray = payload.result?.data_array ?? [];

  const rows = dataArray.map((row) => {
    const record: Record<string, unknown> = {};
    columns.forEach((col, i) => {
      record[col.name] = coerceCell(row[i] ?? null, col.type_name);
    });
    return record as T;
  });

  return { columns: columns.map((c) => c.name), rows, pending: false };
}
