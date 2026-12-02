// Lint for the Companion (desktop app) and its shared packages. The addon (Lua) uses luacheck.
import js from "@eslint/js";
import reactHooks from "eslint-plugin-react-hooks";
import globals from "globals";
import tseslint from "typescript-eslint";

export default tseslint.config(
  {
    ignores: [
      "**/node_modules/**",
      ".claude/**",
      "**/out/**",
      "**/dist/**",
      "**/release/**",
      "coverage/**",
      "backend/functions/lib/**",
      "backend/billing/lib/**",
      "backend/cloudflare-updates/**",
      "backend/hosting/**",
      "AuctionDetonator/**",
      "Auctionator/**",
      "TradeSkillMaster/**",
      "tools/**",
      "docs/**",
      // The phone app has its own checks (mobile/package.json: npm run check).
      "mobile/**",
    ],
  },
  js.configs.recommended,
  ...tseslint.configs.recommended,
  {
    files: ["**/*.{ts,tsx,mts,mjs}"],
    languageOptions: { globals: { ...globals.node } },
  },
  {
    // Plain Node scripts (the release workflow's helpers).
    files: ["**/*.cjs"],
    languageOptions: { sourceType: "commonjs", globals: { ...globals.node } },
    rules: { "@typescript-eslint/no-require-imports": "off" },
  },
  {
    files: ["companion/src/renderer/**/*.{ts,tsx}"],
    languageOptions: { globals: { ...globals.browser } },
    plugins: { "react-hooks": reactHooks },
    rules: {
      "react-hooks/rules-of-hooks": "error",
      "react-hooks/exhaustive-deps": "warn",
    },
  },
  {
    rules: {
      "@typescript-eslint/no-unused-vars": ["error", { argsIgnorePattern: "^_", varsIgnorePattern: "^_" }],
    },
  },
);
