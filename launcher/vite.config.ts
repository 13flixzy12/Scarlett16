import { defineConfig } from 'vite'

// Tauri serves the built files; the dev server runs on a fixed port for `tauri dev`.
export default defineConfig({
  clearScreen: false,
  server: { port: 1430, strictPort: true },
  build: { target: 'es2022', outDir: 'dist', emptyOutDir: true },
})
