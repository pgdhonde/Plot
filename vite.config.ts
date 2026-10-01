import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

// When deploying to GitHub Pages the app is served from https://<user>.github.io/<repo>/,
// so assets must be requested from "/<repo>/". The workflow sets VITE_BASE accordingly.
// Locally (dev / preview) VITE_BASE is unset and we fall back to "/".
// https://vite.dev/config/
export default defineConfig({
  base: process.env.VITE_BASE || "/",
  plugins: [react()],
});
