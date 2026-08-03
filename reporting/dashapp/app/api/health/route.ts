// Liveness/readiness probe target for the Container App (mirrors Superset's
// /health convention). Deliberately does NOT touch Databricks — a warehouse
// hiccup shouldn't flip the container's health status and trigger a restart
// loop; dashboard pages surface Databricks errors on their own.
export async function GET() {
  return new Response("ok", { status: 200, headers: { "Content-Type": "text/plain" } });
}
