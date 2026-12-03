import { defineConfig } from "vite";
import react from "@vitejs/plugin-react";

// Built files are served to the app's web view from a private pf:// scheme.
export default defineConfig({
  plugins: [react()],
  base: "./",
  build: { outDir: "dist", emptyOutDir: true, assetsInlineLimit: 0 },
});
