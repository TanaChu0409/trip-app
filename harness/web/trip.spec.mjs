import { expect, test } from '@playwright/test';

const web = new URL(process.env.TRIP_E2E_WEB_URL);
const api = new URL(process.env.TRIP_E2E_API_URL);
for (const url of [web, api]) {
  if (url.protocol !== 'http:' || url.hostname !== '127.0.0.1' || !url.port) {
    throw new Error('Trip App E2E requires loopback web and Supabase servers');
  }
}

// Flutter draws to a canvas. The Flutter accessibility tree supplies names
// and bounds; browser mouse/keyboard input operates the actual painted app.
async function tap(page, locator) {
  const target = locator.first();
  await expect(target).toBeVisible();
  const box = await target.boundingBox();
  if (!box) throw new Error('Flutter semantic target has no bounds');
  await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2);
}

async function enterText(page, field, value) {
  await tap(page, field);
  // Canvas semantics can render a textbox before Flutter attaches/focuses
  // its native editing element. Do not send text until that element is ready.
  const editor = page.locator('input:focus, textarea:focus, [contenteditable="true"]:focus');
  await expect(editor).toBeFocused();
  await page.keyboard.insertText(value);
  await expect.poll(() => editor.evaluate((element) =>
    'value' in element ? element.value : element.textContent)).toBe(value);
}

function responseFor(page, method, path) {
  return page.waitForResponse((response) => {
    const url = new URL(response.url());
    return url.origin === api.origin && url.pathname === path && response.request().method() === method;
  });
}

async function successful(response) {
  expect(response.ok(), `${response.request().method()} ${new URL(response.url()).pathname}`).toBeTruthy();
  return response;
}

test('a moved stop stays on day two after a full browser reload', async ({ page }) => {
  const tripTitle = 'Harness Web Trip';
  const stopTitle = 'Harness River Walk';
  const dayOne = page.getByRole('tab', { name: /第一天/ });
  const dayTwo = page.getByRole('tab', { name: /第二天/ });
  const stop = page.getByRole('button', { name: new RegExp(stopTitle) });

  await test.step('sign in through the disposable Supabase Auth', async () => {
    await page.goto(web.href);
    const signedIn = responseFor(page, 'POST', '/auth/v1/token');
    await tap(page, page.getByRole('button', { name: 'Sign in to local test account' }));
    await successful(await signedIn);
  });

  await test.step('create a trip and add a stop on its first day', async () => {
    await tap(page, page.getByRole('button', { name: '新增旅程', exact: true }));
    await enterText(page, page.getByRole('textbox', { name: /旅程名稱/ }), tripTitle);
    await tap(page, page.getByRole('button', { name: '建立旅程' }));
    await expect(dayOne).toBeVisible();
    await tap(page, dayOne);
    await tap(page, page.getByRole('button', { name: '新增地點', exact: true }));
    await enterText(page, page.getByRole('textbox', { name: /地點名稱/ }), stopTitle);
    const created = responseFor(page, 'POST', '/rest/v1/rpc/create_stop_with_color_names');
    await tap(page, page.getByRole('button', { name: '儲存地點' }));
    await successful(await created);
    await tap(page, dayOne);
    await expect(stop).toBeVisible();
  });

  await test.step('move the stop to the second day through the edit form', async () => {
    await tap(page, stop);
    await tap(page, page.getByRole('button', { name: /第一天.*·/ }));
    await tap(page, page.getByRole('menuitem', { name: /第二天/ })
      .or(page.getByRole('option', { name: /第二天/ })));
    const moved = responseFor(page, 'POST', '/rest/v1/rpc/move_stop_to_day');
    await tap(page, page.getByRole('button', { name: '儲存地點' }));
    await successful(await moved);
    await tap(page, dayTwo);
    await expect(stop.first()).toBeVisible();
  });

  await test.step('reload and confirm the server response and both days in the UI', async () => {
    const days = responseFor(page, 'GET', '/rest/v1/days');
    const stops = responseFor(page, 'GET', '/rest/v1/stops');
    await page.reload();
    const [dayRows, stopRows] = await Promise.all([
      days.then(successful).then((response) => response.json()),
      stops.then(successful).then((response) => response.json()),
    ]);
    const targetDay = dayRows.find((day) => day.label === '第二天');
    expect(targetDay).toBeDefined();
    expect(stopRows.filter((row) => row.title === stopTitle)).toEqual([
      expect.objectContaining({ day_id: targetDay.id }),
    ]);

    await tap(page, dayTwo);
    await expect(stop.first()).toBeVisible();
    await tap(page, dayOne);
    await expect(stop.first()).not.toBeVisible();
  });
});
