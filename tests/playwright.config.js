import { defineConfig } from '@playwright/test';

export default defineConfig({
  testDir: './specs',
  timeout: 30000,
  // Bastillion keeps one auth token per user, so a second login invalidates the
  // first session. Specs all log in as admin and must not run in parallel.
  workers: 1,
  use: {
    baseURL: 'http://localhost:9080',
    trace: 'on-first-retry',
  },
  webServer: {
    command: 'echo "Docker Compose should be running"',
    port: 9080,
    reuseExistingServer: true,
  },
});
