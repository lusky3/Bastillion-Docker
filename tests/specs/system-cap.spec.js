import { test, expect } from '@playwright/test';

// Matches ADMIN_INITIAL_PASSWORD in docker-compose.test.yml
const ADMIN_PASSWORD = process.env.ADMIN_PASSWORD || 'Ci-Test-Pass1!';

// Upstream's unlicensed cap is a small number (8 at the time of writing). The
// image must register more than that. 12 stays above it for a reasonable
// margin; the License section assertion below keeps the test meaningful if
// upstream ever raises its cap above 12.
const SYSTEM_COUNT = 12;
// Integer.MAX_VALUE: what patches/lift-system-cap.sh sets the cap to.
const LIFTED_CAP = '2147483647';

test.describe('Managed system cap is lifted', () => {
  test('registers 12 systems without hitting a license limit', async ({ page }) => {
    // Each save tries a real SSH connection, which fails fast against a closed port.
    test.setTimeout(240000);

    await page.goto('/');
    await page.fill('input[name="auth.username"]', 'admin');
    await page.fill('input[name="auth.password"]', ADMIN_PASSWORD);
    // Wait for the login redirect to finish; a goto issued earlier would abort it.
    await Promise.all([
      page.waitForURL((url) => url.pathname.startsWith('/admin/')),
      page.click('#login_btn'),
    ]);
    await page.waitForLoadState('networkidle');

    // The CSRF filter checks GETs too, so direct navigation needs the session
    // token, which the navigation links carry.
    // The token can change between pages, so read it from the page just loaded.
    const currentCsrf = async () => {
      const href = await page.locator('a.navbar-brand').getAttribute('href');
      const token = new URL(href, page.url()).searchParams.get('_csrf');
      expect(token).toBeTruthy();
      return token;
    };
    const open = async (path) => {
      await page.goto(`${path}?_csrf=${await currentCsrf()}`);
    };

    // The License section must report the lifted cap, not merely "more than 12".
    await open('/admin/userSettings.ktrl');
    const license = page.locator('.settings-license');
    await expect(license).toContainText(LIFTED_CAP);
    await expect(license.locator('strong', { hasText: LIFTED_CAP })).toBeVisible();

    const runId = Date.now().toString(36);
    const names = [];
    for (let i = 1; i <= SYSTEM_COUNT; i++) {
      const name = `cap-${runId}-${i}`;
      names.push(name);

      await open('/manage/viewSystems.ktrl');
      await page.click('button.add_btn');
      const dialog = page.locator('#add_dialog');
      await expect(dialog).toBeVisible();
      await dialog.locator('input[name="hostSystem.displayNm"]').fill(name);
      await dialog.locator('input[name="hostSystem.user"]').fill('nobody');
      // Closed local port: the connection is refused at once. The app still
      // saves the system, marking it as failed.
      await dialog.locator('input[name="hostSystem.host"]').fill('127.0.0.1');
      await dialog.locator('input[name="hostSystem.port"]').fill(String(20000 + i));
      await dialog.locator('input[name="hostSystem.authorizedKeys"]').fill('~/.ssh/authorized_keys');
      await dialog.locator('.submit_btn').click();
      await page.waitForLoadState('networkidle');

      await expect(page.locator('body')).not.toContainText('License limit reached');
    }

    await open('/manage/viewSystems.ktrl');
    for (const name of names) {
      await expect(page.locator('tbody').getByText(name, { exact: true })).toHaveCount(1);
    }
    await expect(page.locator('body')).not.toContainText('License limit reached');
  });
});
