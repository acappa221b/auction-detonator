import { defineConfig } from "vitest/config";

// One test run for the whole workspace: the shared package and the Companion's main process.
export default defineConfig({
  test: {
    include: ["packages/*/test/**/*.test.ts", "companion/test/**/*.test.ts"],
    environment: "node",
    // File databases (WAL) on Windows can take seconds when the antivirus scans them.
    testTimeout: 20_000,
  },
});
