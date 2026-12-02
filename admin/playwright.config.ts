import { defineConfig } from '@playwright/test'

// End-to-end tests of the admin panel against a REAL running backend.
// Uses the locally installed Google Chrome (no browser download). See docs/TESTING.md.
// E2E_BASE_URL (the admin panel, default http://localhost:5173) and E2E_API_URL (the API the specs call directly,
// default http://localhost:5080) let a run target another environment instead of the default dev one.
const baseURL = process.env.E2E_BASE_URL ?? 'http://localhost:5173'

export default defineConfig({
  testDir: './e2e',
  timeout: 60_000,
  retries: 0,
  workers: 1, // specs share one database and compare report totals
  reporter: 'list',
  use: {
    baseURL,
    channel: 'chrome',
    headless: true,
    screenshot: 'only-on-failure',
    trace: 'retain-on-failure',
  },
  webServer: {
    command: `npm run dev -- --port ${new URL(baseURL).port || '5173'} --strictPort`,
    url: baseURL,
    reuseExistingServer: true,
    timeout: 60_000,
    // A dev server started here proxies /api to the same API the specs call.
    env: process.env.E2E_API_URL ? { API_URL: process.env.E2E_API_URL } : {},
  },
})
