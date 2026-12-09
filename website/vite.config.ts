import { defineConfig } from 'vite'

// In development the API is proxied, so the site and the API share an origin like in production (Caddy routes
// /api and /legal of the site's domain to the API).
const api = process.env.API_URL ?? 'http://localhost:5081'

export default defineConfig({
  server: {
    port: 5174,
    proxy: {
      '/api': { target: api, changeOrigin: true },
      '/legal': { target: api, changeOrigin: true },
    },
  },
})
