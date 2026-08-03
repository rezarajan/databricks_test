import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // Standalone output for the Docker image (infra/azure Container App): copies
  // only the production node_modules subset + server bundle into
  // .next/standalone, so the runtime image doesn't need `npm install`.
  output: "standalone",
};

export default nextConfig;
