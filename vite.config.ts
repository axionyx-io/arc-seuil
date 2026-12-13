import { defineConfig } from "vite";
import RubyPlugin from "vite-plugin-ruby";
import vue from "@vitejs/plugin-vue";
import { fileURLToPath } from "node:url";
import { readFileSync } from "node:fs";

// Origine des fichiers du serveur de développement, celle que Rails écrit dans les balises (config/vite.json) : les
// polices et images des feuilles en héritent (server.origin). Sans elle, vite-plugin-ruby prend l'hôte d'écoute
// (VITE_RUBY_HOST=0.0.0.0 dans Procfile.dev) et la CSP de développement refuse http://0.0.0.0:3401.
const viteJson = JSON.parse(readFileSync(new URL("./config/vite.json", import.meta.url), "utf-8"));
// Port surchargé par VITE_RUBY_PORT (pile publiée sur un autre port, ex. worktree) : même règle que vite-plugin-ruby.
const devOrigin = `http://${viteJson.development.host}:${process.env.VITE_RUBY_PORT ?? viteJson.development.port}`;

// Trois applications Vue indépendantes (kiosk, app, visit) partagent cette configuration ;
// chaque entrée est déclarée dans app/frontend/entrypoints (ADR-0009, ADR-0013).
export default defineConfig({
  plugins: [RubyPlugin(), vue()],
  resolve: {
    alias: { "@": fileURLToPath(new URL("./app/frontend", import.meta.url)) },
  },
  server: {
    origin: devOrigin,
    // Le serveur Vite tourne dans le conteneur web et publie son port sur l'hôte :
    // le navigateur joint le rechargement à chaud via localhost:3401.
    hmr: {
      host: process.env.SEUIL_VITE_HMR_HOST || "localhost",
      clientPort: Number(process.env.SEUIL_VITE_PORT || 3401),
    },
  },
});
