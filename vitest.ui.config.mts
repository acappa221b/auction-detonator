import { defineConfig } from "vitest/config";

// The UI/UX harness of the Companion (companion/harness): the real app, one window, in order.
export default defineConfig({
  test: {
    include: ["companion/harness/**/*.harness.ts"],
    environment: "node",
    testTimeout: 15 * 60_000,
    hookTimeout: 120_000,
    fileParallelism: false,
  },
});
