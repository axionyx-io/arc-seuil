import { defineConfig } from "vitest/config";
import vue from "@vitejs/plugin-vue";
import { fileURLToPath } from "node:url";

export default defineConfig({
  plugins: [vue()],
  resolve: { alias: { "@": fileURLToPath(new URL("./app/frontend", import.meta.url)) } },
  test: {
    environment: "jsdom",
    // Clé de traduction introuvable = exemple en échec (lot du 11/12, item 3) ; méthodes de défilement absentes de jsdom
    // fournies sans effet (CI publique export 8 du 12/12, dom-scroll.ts).
    setupFiles: [
      "app/frontend/test/intlify-guard.ts",
      "app/frontend/test/vue-warn-guard.ts",
      "app/frontend/test/dom-scroll.ts",
    ],
    include: ["app/frontend/**/*.spec.ts"],
    coverage: {
      provider: "v8",
      reporter: ["text", "lcov"],
      include: ["app/frontend/**/*.{ts,vue}"],
      exclude: ["app/frontend/entrypoints/**", "app/frontend/**/*.spec.ts", "app/frontend/**/*.d.ts"],
      reportsDirectory: "coverage/vitest",
    },
  },
});
