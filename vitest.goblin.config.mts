import { defineConfig } from "vitest/config";

// The pictures of the Goblin Manager design (companion/harness/goblin.shots.ts): the real app, one window.
export default defineConfig({
  test: {
    include: ["companion/harness/goblin.shots.ts"],
    environment: "node",
    testTimeout: 10 * 60_000,
    hookTimeout: 120_000,
    fileParallelism: false,
  },
});
