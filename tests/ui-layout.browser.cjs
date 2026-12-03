/* Run against an isolated bridge, never the personal runtime:
 * FREAKSHOW_QA_URL=http://127.0.0.1:18181 WEB_QUALITY_MODULES=<existing node_modules> node tests/ui-layout.browser.cjs
 */
const assert = require('node:assert/strict');
const { chromium } = require(require.resolve('playwright-core', { paths: [process.env.WEB_QUALITY_MODULES || process.cwd()] }));
const url = process.env.FREAKSHOW_QA_URL;
assert.equal(url, 'http://127.0.0.1:18181', 'Use the isolated QA bridge on18181');
(async () => {
  const browser = await chromium.launch({ executablePath: process.env.CHROME_PATH || 'C:/Program Files/Google/Chrome/Application/chrome.exe', headless: true });
  const page = await browser.newPage();
  page.setDefaultTimeout(5000);
  await page.routeWebSocket(/.*/, ws => ws.close());
  await page.route('**/video-overlays', async route => {
    if (route.request().method() !== 'GET') return route.fulfill({ json: { ok: true } });
    return route.fulfill({ json: { ok: true, items: [{ id: 'qa-video', name: 'QA', trigger: 'qa_video', videoPath: 'uploads/qa-neutral.mp4', enabled: true, managed: true }] } });
  });
  const results = [];
  async function check(name, run) { try { await run(); results.push({ name, ok: true }); } catch (e) { results.push({ name, ok: false, error: e.message }); } }
  try {
    await page.goto(url);
    for (const width of [320, 390, 768, 1280, 1920]) {
      await page.setViewportSize({ width, height: 900 });
      await check('Settings icon receives clicks at ' + width, async () => {
        assert(await page.locator('#streamer-icon').evaluate(e => { const r = e.getBoundingClientRect(); return document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2) === e; }));
      });
      await check('No horizontal page overflow at ' + width, async () => {
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
      });
    }
    await page.setViewportSize({ width: 1440, height: 1000 });
    await page.locator('#streamer-icon').click();
    await page.locator('[data-settings-panel="media"]').click();
    await page.setViewportSize({ width: 320, height: 900 });
    await check('Media action fits its card', async () => {
      assert(await page.locator('[data-program-action="change-root"]').evaluate(e => e.getBoundingClientRect().right <= e.closest('.settings-card').getBoundingClientRect().right));
    });
    await page.locator('[data-settings-panel="audio"]').click();
    await check('Audio save has a separate row below mute', async () => {
      const mute = await page.locator('#ps-muted').locator('..').boundingBox();
      const save = await page.locator('[data-program-action="save-audio"]').boundingBox();
      assert(save.y >= mute.y + mute.height + 8);
    });
    await page.locator('[data-settings-panel="extras"]').click();
    await page.locator('#set-language').selectOption('es');
    await page.locator('#chat-platform').selectOption('youtube');
    await page.locator('#chat-platform').selectOption('twitch');
    await page.locator('#set-language').selectOption('de');
    await check('Chat status follows language changes', async () => {
      assert.match(await page.locator('#chat-send-status').innerText(), /Unter Verbindungen/);
    });
    await page.locator('#btn-view-links').click();
    await check('Chat setup is fully visible', async () => {
      assert(await page.locator('#chat-import-copy-empty').evaluate(e => { const r = e.getBoundingClientRect(), p = e.closest('.chat-log-shell').getBoundingClientRect(); return r.top >= p.top && r.bottom <= p.bottom; }));
    });
    await page.setViewportSize({ width: 1440, height: 1000 });
    await page.locator('#right-sidebar-toggle').focus(); await page.keyboard.press('Enter');
    await check('Collapsed chat cannot receive focus', async () => {
      await page.locator('#chat-send-btn').evaluate(e => e.focus());
      assert.notEqual(await page.evaluate(() => document.activeElement.id), 'chat-send-btn');
    });
    await page.locator('#right-sidebar-toggle').focus(); await page.keyboard.press('Enter');
    await page.locator('#left-nav-toggle').focus(); await page.keyboard.press('Enter');
    await check('Collapsed list cannot receive focus', async () => {
      await page.locator('#workspace-view-links button').filter({ hasText: /^\+$/ }).evaluate(e => e.focus());
      assert(await page.evaluate(() => !document.activeElement.closest('#workspace-view-links')));
    });
    await page.locator('#left-nav-toggle').focus(); await page.keyboard.press('Enter');
    await page.locator('#btn-view-overlays').click();
    await page.setViewportSize({ width: 2560, height: 1440 });
    await page.locator('#left-nav-toggle').focus(); await page.keyboard.press('Enter');
    await check('Collapsed wide-screen navigation cannot receive focus', async () => {
      await page.locator('#btn-video-group').evaluate(e => e.focus());
      assert.notEqual(await page.evaluate(() => document.activeElement.id), 'btn-video-group');
    });
    await page.locator('#left-nav-toggle').focus(); await page.keyboard.press('Enter');
    await page.setViewportSize({ width: 320, height: 900 });
    await check('Video controls fit narrow editor', async () => {
      assert.deepEqual(await page.locator('#workspace-view-overlays button, #workspace-view-overlays .switch').evaluateAll(es => es.filter(e => e.getClientRects().length).filter(e => { const r = e.getBoundingClientRect(); return r.left < 0 || r.right > innerWidth; }).map(e => e.id || e.className)), []);
    });
    await page.setViewportSize({ width: 1440, height: 1000 });
    await page.locator('#btn-video-group').click();
    await check('Name prompt traps keyboard focus', async () => {
      await page.locator('#kappi-prompt button').last().focus(); await page.keyboard.press('Tab');
      assert(await page.evaluate(() => !!document.activeElement.closest('#kappi-prompt')));
    });
    await page.locator('#kappi-prompt input').fill('QA must remain cancelled');
    const groupsBefore = await page.locator('.video-group-head').count();
    await page.locator('#kappi-prompt button').first().focus(); await page.keyboard.press('Enter');
    await check('Enter on Cancel does not create a group', async () => {
      assert.equal(await page.locator('.video-group-head').count(), groupsBefore);
    });
    await page.locator('#btn-video-sb-code').click();
    await check('Selecting code outside the panel keeps the dialog open', async () => {
      const r = await page.locator('#sb-code-modal textarea').boundingBox();
      await page.mouse.move(r.x + 30, r.y + 30); await page.mouse.down();
      await page.mouse.move(5, 5); await page.mouse.up();
      assert.equal(await page.locator('#sb-code-modal[open]').count(), 1);
    });
    if (!await page.locator('#sb-code-modal[open]').count()) await page.locator('#btn-video-sb-code').click();
    await page.setViewportSize({ width: 640, height: 360 });
    await check('Code modal traps keyboard focus', async () => {
      await page.locator('#sb-code-modal button').last().focus(); await page.keyboard.press('Tab');
      assert(await page.evaluate(() => !!document.activeElement.closest('#sb-code-modal')));
    });
    await check('Code modal close button is reachable in short viewport', async () => {
      const button = page.locator('#sb-code-modal button').last();
      await button.scrollIntoViewIfNeeded();
      const r = await button.boundingBox(); assert(r.y >= 0 && r.y + r.height <= 360);
      await button.click({ timeout: 1500 });
    });
    await page.keyboard.press('Escape');
    await page.setViewportSize({ width: 1280, height: 900 });
    await page.locator('#btn-view-endgame').click();
    await page.locator('#cheat-fields-tab-text').click();
    await page.locator('#cheat-text').fill('QA preview animation');
    await page.locator('#cheat-fields-tab-anim').click();
    await page.locator('#cheat-anim-duration').fill('2000');
    await page.locator('#cheat-text-enter-anim').selectOption('slide-up');
    await page.locator('#cheat-animation-preview').click();
    await page.locator('#cheat-animation-preview').click();
    await check('Restarting preview does not stack animations', async () => {
      assert.equal(await page.locator('#cheat-mon-box').evaluate(e => e.getAnimations({ subtree: true }).length), 1);
    });
    await page.emulateMedia({ reducedMotion: 'reduce' });
    await page.locator('#cheat-animation-preview').click();
    await check('Reduced preview ends existing motion', async () => {
      assert.equal(await page.locator('#cheat-mon-box').evaluate(e => e.getAnimations({ subtree: true }).length), 0);
    });
    await check('Reduced motion avoids sidebar movement', async () => {
      assert.equal(await page.locator('.workspace-layout').evaluate(e => getComputedStyle(e).transitionDuration), '0s');
    });
  } finally { await browser.close(); }
  for (const result of results) console.log(JSON.stringify(result));
  if (results.some(r => !r.ok)) process.exitCode = 1;
})().catch(error => { console.error(error); process.exitCode = 1; });
