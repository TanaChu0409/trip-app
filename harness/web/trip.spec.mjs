import { readFile } from 'node:fs/promises';
import { expect, test } from '@playwright/test';

const web = new URL(process.env.TRIP_E2E_WEB_URL);
const api = new URL(process.env.TRIP_E2E_API_URL);
const anonKey = process.env.TRIP_E2E_ANON_KEY;
if (web.protocol !== 'http:' || web.hostname !== 'localhost' || !web.port ||
    api.protocol !== 'http:' || api.hostname !== '127.0.0.1' || !api.port ||
    !anonKey) {
  throw new Error('Trip App E2E requires loopback web and Supabase servers');
}

// Flutter draws to a canvas. The Flutter accessibility tree supplies names
// and bounds; browser mouse/keyboard input operates the actual painted app.
async function tap(page, locator) {
  const target = locator.first();
  // Flutter can replace a semantic node while a tab or route animates.
  // Wait for a rendered, in-viewport box rather than clicking a stale node.
  let point;
  await expect.poll(async () => {
    const box = await target.boundingBox({ timeout: 500 }).catch(() => null);
    if (!box) return false;
    const { width, height } = page.viewportSize();
    const x = box.x + box.width / 2;
    const y = box.y + box.height / 2;
    if (box.width <= 0 || box.height <= 0 || x < 0 || y < 0 || x >= width || y >= height) {
      return false;
    }
    point = { x, y };
    return true;
  }, { message: 'Flutter semantic target has a tappable viewport position' }).toBe(true);
  await page.mouse.click(point.x, point.y);
}

// While Flutter slides between tabs, adjacent pages can both expose the same
// button. Wait until exactly one is fully in view, not just first in DOM order.
async function visibleControlBounds(locator, { settled = false } = {}) {
  let bounds;
  let previous;
  await expect.poll(async () => {
    const hits = await locator.evaluateAll((nodes) => nodes.flatMap((node) => {
      const { left, right, top, bottom, width, height } = node.getBoundingClientRect();
      const inView = width > 0 && height > 0 &&
        left >= -1 && right <= window.innerWidth + 1 &&
        top >= -1 && bottom <= window.innerHeight + 1;
      return inView ? [{ x: left, y: top, width, height }] : [];
    }));
    bounds = hits.length === 1 ? hits[0] : null;
    const stationary = bounds && previous &&
      Math.abs(bounds.x - previous.x) < 0.5 &&
      Math.abs(bounds.y - previous.y) < 0.5 &&
      Math.abs(bounds.width - previous.width) < 0.5 &&
      Math.abs(bounds.height - previous.height) < 0.5;
    previous = bounds;
    return settled && !stationary ? 0 : hits.length;
  }, {
    intervals: [125],
    message: settled
      ? 'one matching Flutter control is fully in view and stationary'
      : 'exactly one matching Flutter control is in the viewport',
  }).toBe(1);
  return bounds;
}

// Flutter moves the invite sheet as it opens and when its content changes.
// Sample across polling intervals before sending a physical click.
async function tapSettledButton(page, name) {
  const control = page.getByRole('button', { name, exact: true });
  let previous;
  let point;
  await expect.poll(async () => {
    const box = await control.boundingBox({ timeout: 500 }).catch(() => null);
    if (!box) {
      previous = null;
      return false;
    }
    const { width, height } = page.viewportSize();
    const x = box.x + box.width / 2;
    const y = box.y + box.height / 2;
    if (box.width <= 0 || box.height <= 0 || x < 0 || y < 0 || x >= width || y >= height) {
      previous = null;
      return false;
    }
    const stationary = previous &&
      Math.abs(previous.x - x) < 0.5 && Math.abs(previous.y - y) < 0.5;
    previous = { x, y };
    if (!stationary) return false;
    point = { x, y };
    return true;
  }, { intervals: [125], message: `button "${name}" has settled in the viewport` }).toBe(true);
  await page.mouse.click(point.x, point.y);
}

function semanticText(page, value) {
  const options = { exact: typeof value === 'string' };
  return page.getByText(value, options).or(page.getByLabel(value, options)).first();
}

async function enterText(page, field, value, { replace = false } = {}) {
  const editor = field.first();
  await tap(page, editor);
  await expect(editor).toBeFocused();
  // With Flutter Web semantics the browser can focus the dormant input
  // before the TextField attaches its input configuration. Both forms here
  // use Flutter's default autocorrect=true; the dormant field has it off.
  await expect(editor).toHaveAttribute('autocorrect', 'on');
  if (replace) await editor.press('ControlOrMeta+A');
  await page.keyboard.insertText(value);
  await expect(editor).toHaveValue(value);
}

function responseFor(page, method, path, options) {
  return page.waitForResponse((response) => {
    const url = new URL(response.url());
    return url.origin === api.origin && url.pathname === path && response.request().method() === method;
  }, options);
}

async function successful(response) {
  expect(response.ok(), `${response.request().method()} ${new URL(response.url()).pathname}`).toBeTruthy();
  return response;
}

function localAuthEntry(url, role) {
  const entry = new URL(url);
  entry.searchParams.set('e2e-role', role);
  return entry;
}

async function signInHere(page) {
  // Headless Chromium otherwise may only focus a background tab on the
  // first physical click. The test still signs in via the production button.
  await page.bringToFront();
  const [signedIn] = await Promise.all([
    responseFor(page, 'POST', '/auth/v1/token', {timeout: 20_000}),
    tapSettledButton(page, '以 Google 帳號登入'),
  ]);
  return (await successful(signedIn)).json();
}

async function signIn(page, role, url = web) {
  await page.goto(localAuthEntry(url, role).href);
  return signInHere(page);
}

async function createTrip(page, title) {
  await tap(page, page.getByRole('button', { name: '新增旅程', exact: true }));
  await enterText(page, page.getByRole('textbox', { name: /旅程名稱/ }), title);
  const created = responseFor(page, 'POST', '/rest/v1/trips');
  await tap(page, page.getByRole('button', { name: '建立旅程' }));
  const trip = await (await successful(await created)).json();
  await expect(page.getByRole('tab', { name: /第一天/ })).toBeVisible();
  return trip;
}

async function addStop(page, title) {
  await tap(page, page.getByRole('tab', { name: /第一天/ }));
  await tap(page, page.getByRole('button', { name: '新增地點', exact: true }));
  await enterText(page, page.getByRole('textbox', { name: /地點名稱/ }), title);
  const created = responseFor(page, 'POST', '/rest/v1/rpc/create_stop_with_color_names');
  await tap(page, page.getByRole('button', { name: '儲存地點' }));
  return (await successful(await created)).json();
}

test('signed-out welcome shows a static sample and rejects malformed invites locally', async ({ page }) => {
  const privateRequests = [];
  page.on('request', (request) => {
    if (new URL(request.url()).pathname.startsWith('/rest/v1/')) {
      privateRequests.push(request.url());
    }
  });
  await page.goto(web.href);
  // Flutter can merge the welcome card's static copy into one accessible
  // group name, so match the sentence within the rendered semantics.
  await expect(semanticText(page, /自己排行程，也能和旅伴一起改/)).toBeVisible();
  await expect(semanticText(page, /可讓對方只看，或一起編輯/)).toBeVisible();
  await tapSettledButton(page, '先看範例行程（免登入）');
  await expect(page).toHaveURL(/#\/sample$/);
  await expect(semanticText(page, /藍灣兩日小旅行/)).toBeVisible();
  await expect(semanticText(page, /虛構旅程/)).toBeVisible();
  await expect(semanticText(page, /晨光碼頭/)).toBeVisible();
  await expect(page.getByRole('button', {name: '確認加入'})).toHaveCount(0);
  await tap(page, page.getByRole('button', {name: '返回登入頁'}));
  await expect(page.getByRole('button', {name: '以 Google 帳號登入'})).toBeVisible();
  const invalid = new URL(web.href);
  invalid.searchParams.set('invite', 'not-a-real-link');
  await page.goto(invalid.href);
  await expect(semanticText(page, /邀請連結不完整或無效/)).toBeVisible();
  await expect(page).toHaveURL(/#\/invite-unavailable$/);
  expect(privateRequests).toEqual([]);
});

test('mobile quick add saves with the selected day and optional details survive collapsing', async ({ page }) => {
  const title = 'Harness Quick Add Stop';
  const mapUrl = 'https://maps.example.com/quick-stop';
  const note = 'Arrive at the side entrance';
  const save = page.getByRole('button', { name: '儲存地點' });
  await signIn(page, 'owner');
  await createTrip(page, 'Harness Mobile Trip');

  await page.setViewportSize({ width: 390, height: 844 });
  const dayTwo = page.getByRole('tab', { name: /第二天/ });
  await tap(page, dayTwo);
  await expect(dayTwo).toHaveAttribute('aria-selected', 'true');
  // On this empty day, the inline action replaces the floating button.
  const add = page.getByRole('tabpanel').getByRole('button', { name: '新增地點', exact: true });
  // aria-selected changes before the TabBarView finishes sliding. In the
  // trace the single visible Add button was still offset from its final X.
  const addBounds = await visibleControlBounds(add, { settled: true });
  await page.mouse.click(addBounds.x + addBounds.width / 2, addBounds.y + addBounds.height / 2);
  await expect(page.getByRole('button', { name: /第二天.*·/ })).toBeVisible();
  await expect(save).toBeInViewport();
  await expect(page.getByRole('textbox', { name: /備註/ })).toHaveCount(0);
  await enterText(page, page.getByRole('textbox', { name: /地點名稱/ }), title);
  await enterText(page, page.getByRole('textbox', { name: /地圖連結/ }), mapUrl);
  const created = responseFor(page, 'POST', '/rest/v1/rpc/create_stop_with_color_names');
  await tap(page, save);
  const saved = await (await successful(await created)).json();
  expect(saved).toMatchObject({ title, map_url: mapUrl, time: null });
  await expect(dayTwo).toHaveAttribute('aria-selected', 'true');
  const map = page.getByRole('tabpanel').getByRole('button', { name: '開啟地圖', exact: true });
  const editStop = async () => {
    const box = await visibleControlBounds(map);
    // The map control has its own action; tap the body of its stop card.
    await page.mouse.click(box.x + box.width / 2, box.y - 24);
    await expect(semanticText(page, '編輯地點')).toBeVisible();
  };

  await test.step('set a note, collapse it, and persist it', async () => {
    await editStop();
    await openMoreOptions(page);
    const noteField = page.getByRole('textbox', { name: /備註/ });
    await revealInForm(page, noteField);
    await enterText(page, noteField, note);
    const collapse = page.getByRole('button', { name: '收合更多選項' });
    await page.mouse.move(195, 460);
    await expect(async () => {
      await page.mouse.wheel(0, -600);
      await expect(collapse).toBeInViewport({ timeout: 800 });
    }).toPass({ timeout: 5000 });
    await tap(page, collapse);
    await expect(noteField).toHaveCount(0);
    await expect(save).toBeInViewport();
    const updated = responseFor(page, 'POST', '/rest/v1/rpc/update_stop_with_color_names');
    await tap(page, save);
    expect(await (await successful(await updated)).json()).toMatchObject({ id: saved.id, note });
  });

  await test.step('edit without ever expanding and preserve the saved note', async () => {
    await editStop();
    await enterText(page, page.getByRole('textbox', { name: /地點名稱/ }), title + ' edited', { replace: true });
    const updated = responseFor(page, 'POST', '/rest/v1/rpc/update_stop_with_color_names');
    await tap(page, save);
    expect(await (await successful(await updated)).json())
      .toMatchObject({ id: saved.id, title: title + ' edited', note, map_url: mapUrl, day_id: saved.day_id });
  });
});

test('mark a timed stop as a reservation and retain it after reload', async ({ page }) => {
  const title = 'Harness Reservation Stop';
  const owner = await signIn(page, 'owner');
  await createTrip(page, 'Harness Reservation Trip');
  const stop = await addStop(page, title);
  // Seed the arrival time through the real database API. The form suggests
  // this existing time as the reservation time without changing the arrival.
  const seeded = await page.request.patch(
    new URL(`/rest/v1/stops?id=eq.${stop.id}`, api).href,
    {
      headers: { apikey: anonKey, Authorization: `Bearer ${owner.access_token}` },
      data: { time: '14:20:00' },
    },
  );
  expect(seeded.ok()).toBeTruthy();
  const fetched = responseFor(page, 'GET', '/rest/v1/stops');
  await page.reload();
  const initial = await (await successful(await fetched)).json();
  expect(initial.find((row) => row.id === stop.id)?.time).toBe('14:20:00');

  await tap(page, semanticText(page, new RegExp(title)));
  await expect(semanticText(page, '編輯地點')).toBeVisible();
  await openMoreOptions(page);
  const marker = semanticText(page, /有預約／需準時/);
  await revealInForm(page, marker);
  await tap(page, marker);
  await expect(semanticText(page, /預約時間（旅程當地時間）/)).toBeVisible();
  const updated = responseFor(page, 'POST', '/rest/v1/rpc/update_stop_with_color_names');
  await tap(page, page.getByRole('button', { name: '儲存地點' }));
  expect(await (await successful(await updated)).json()).toMatchObject({
    id: stop.id, time: '14:20:00', reservation: { local_time: '14:20' },
  });
  const label = semanticText(page, /需準時 · 14:20（當地時間）/);
  await expect(label).toBeVisible();
  await page.reload();
  await expect(label).toBeVisible();
  await expect(page.getByRole('button', { name: '開啟訂位連結' })).toHaveCount(0);
});

test('owner downloads a versioned UTF-8 itinerary without private metadata', async ({ page }) => {
  const title = '行程匯出測試';
  const stopTitle = '海邊散步';
  await signIn(page, 'owner');
  const trip = await createTrip(page, title);
  const stop = await addStop(page, stopTitle);
  await expect(page.getByRole('button', { name: new RegExp(stopTitle) })).toBeInViewport();
  await tap(page, page.getByRole('button', { name: '旅程操作' }));
  await tap(page, semanticText(page, '匯出行程 JSON'));
  const downloaded = page.waitForEvent('download');
  await tap(page, page.getByRole('button', { name: '下載 JSON' }));
  const file = await downloaded;
  expect(file.suggestedFilename()).toBe(`trip-${trip.id}.json`);
  const json = JSON.parse(await readFile(await file.path(), 'utf8'));
  expect(json).toEqual({
    format: 'trip-app.itinerary',
    version: 1,
    trip_id: trip.id,
    trip_title: title,
    revision: expect.stringMatching(/^sha256:[0-9a-f]{64}$/),
    days: expect.any(Array),
  });
  expect(json.days).toHaveLength(6);
  expect(json.days[0]).toEqual({
    day_id: stop.day_id,
    date: expect.stringMatching(/^\d{4}-\d{2}-\d{2}$/),
    stops: [{
      stop_id: stop.id,
      title: stopTitle,
      time: null,
      note: null,
      badge: null,
      map_url: null,
    }],
  });
  expect(json.days[1].stops).toEqual([]);
});

test('edited JSON previews without writing, then applies a move and new stop', async ({ page }) => {
  test.setTimeout(90_000);
  const title = '匯入預覽測試';
  const original = '原本的港口';
  const moved = '港口散步';
  const added = '匯入新景點';
  const operations = page.getByRole('button', { name: '旅程操作' });
  const stopCard = (name) => page.getByRole('button', { name: new RegExp(name) });

  await signIn(page, 'owner');
  await createTrip(page, title);
  await addStop(page, original);
  await expect(stopCard(original)).toBeInViewport();
  await tap(page, operations);
  await tap(page, semanticText(page, '匯出行程 JSON'));
  const [download] = await Promise.all([
    page.waitForEvent('download'),
    tap(page, page.getByRole('button', { name: '下載 JSON' })),
  ]);
  const doc = JSON.parse(await readFile(await download.path(), 'utf8'));
  const originalStop = doc.days[0].stops.shift();
  doc.days[1].stops = [
    { ...originalStop, title: moved, time: '10:15' },
    { title: added, time: null, note: '虛構的備註', badge: null, map_url: null },
  ];

  const upload = async () => {
    await tap(page, operations);
    await tap(page, semanticText(page, '匯入行程 JSON'));
    const [chooser] = await Promise.all([
      page.waitForEvent('filechooser'),
      tap(page, page.getByRole('button', { name: '選擇 JSON', exact: true })),
    ]);
    const pending = responseFor(page, 'POST', '/rest/v1/rpc/import_itinerary_v1');
    await chooser.setFiles({
      name: 'edited-itinerary.json',
      mimeType: 'application/json',
      buffer: Buffer.from(JSON.stringify(doc), 'utf8'),
    });
    const response = await successful(await pending);
    expect(response.request().postDataJSON().p_apply).toBe(false);
    expect((await response.json()).changes).toHaveLength(2);
    await expect(semanticText(page, '預覽：2 筆差異')).toBeVisible();
  };

  await upload();
  await tap(page, page.getByRole('button', { name: '關閉', exact: true }));
  await expect(page.getByRole('button', { name: '確認更新' })).toBeHidden();
  await expect(stopCard(original)).toBeVisible();

  await upload();
  const refresh = page.waitForResponse((response) => {
    const url = new URL(response.url());
    return url.origin === api.origin && url.pathname === '/rest/v1/trips' &&
      response.request().method() === 'GET' &&
      url.searchParams.get('id') === `eq.${doc.trip_id}`;
  });
  const [applied, refreshed] = await Promise.all([
    responseFor(page, 'POST', '/rest/v1/rpc/import_itinerary_v1'),
    refresh,
    tap(page, page.getByRole('button', { name: '確認更新', exact: true })),
  ]);
  await successful(applied);
  await successful(refreshed);
  expect(applied.request().postDataJSON().p_apply).toBe(true);
  expect((await applied.json()).changes).toHaveLength(2);
  await expect(semanticText(page, '已更新行程（2 筆差異）。')).toBeVisible();

  const expectImportedStops = async () => {
    const first = page.getByRole('tab', { name: /第一天/ });
    const second = page.getByRole('tab', { name: /第二天/ });
    await tap(page, first);
    await expect(stopCard(original)).toHaveCount(0);
    await expect(stopCard(moved)).toHaveCount(0);
    await tap(page, second);
    await expect(stopCard(moved)).toBeInViewport();
    await expect(stopCard(added)).toBeInViewport();
  };
  await tap(page, page.getByRole('button', { name: '關閉', exact: true }));
  await expect(page.getByRole('alertdialog')).toBeHidden();
  await expectImportedStops();
  await page.reload();
  await expectImportedStops();
});

test('offline download repairs missing assets and preserves drafts and account isolation', async ({ page, context }) => {
  test.setTimeout(150_000);
  const title = '離線旅程測試';
  const stop = '離線讀取的海邊';
  const owner = await signIn(page, 'owner');
  await createTrip(page, title);
  const savedStop = await addStop(page, stop);
  const updated = await page.request.patch(
    new URL(`/rest/v1/stops?id=eq.${savedStop.id}`, api).href,
    {
      headers: { apikey: anonKey, Authorization: `Bearer ${owner.access_token}` },
      data: { reservation: {
        local_time: '14:20',
        meeting: '車站北門',
        address: '中央大路 100 號',
        url: 'https://example.test/private-booking',
      } },
    },
  );
  expect(updated.ok()).toBeTruthy();
  await page.reload();
  await expect(semanticText(page, /需準時 · 14:20/)).toBeVisible();
  await tap(page, page.getByRole('button', { name: '旅程操作' }));
  await tap(page, semanticText(page, '下載供離線查看'));
  await expect(semanticText(page, '尚未下載')).toBeVisible();
  await tap(page, page.getByRole('button', { name: '下載', exact: true }));
  await expect(semanticText(page, '已下載到此裝置')).toBeVisible({ timeout: 60_000 });
  await expect.poll(() => page.evaluate(() => navigator.serviceWorker.controller?.scriptURL))
    .toContain('/offline-worker.js');

  // Evict a real static file without unregistering the worker, then use the
  // UI to repair it. Offline readiness must not be permanently false.
  const foundAsset = () => page.evaluate(async () => {
    const key = (await caches.keys()).find((name) => name.startsWith('trip-app-offline:'));
    return !!(key && await (await caches.open(key)).match(new URL('offline-cjk.otf', document.baseURI)));
  });
  expect(await foundAsset()).toBe(true);
  expect(await page.evaluate(async () => {
    const key = (await caches.keys()).find((name) => name.startsWith('trip-app-offline:'));
    return (await caches.open(key)).delete(new URL('offline-cjk.otf', document.baseURI));
  })).toBe(true);
  expect(await foundAsset()).toBe(false);
  await tapSettledButton(page, '更新離線副本');
  await expect.poll(foundAsset, { timeout: 25_000 }).toBe(true);
  await expect(semanticText(page, '已下載到此裝置')).toBeVisible({ timeout: 25_000 });
  await tap(page, page.getByRole('button', { name: '關閉', exact: true }));
  await expect(page.getByRole('alertdialog')).toBeHidden();

  const add = page.getByRole('tabpanel').getByRole('button', { name: '新增地點', exact: true });
  const addBounds = await visibleControlBounds(add, { settled: true });
  await page.mouse.click(addBounds.x + addBounds.width / 2, addBounds.y + addBounds.height / 2);
  const draft = page.getByRole('textbox', { name: /地點名稱/ });
  await enterText(page, draft, '還沒儲存的草稿');
  const editorUrl = page.url();
  await page.evaluate(() => {
    window.tripTestSawOffline = false;
    window.addEventListener('offline', () => requestAnimationFrame(() => {
      window.tripTestSawOffline = true;
    }), { once: true });
  });
  await context.setOffline(true);
  await expect.poll(() => page.evaluate(() => window.tripTestSawOffline)).toBe(true);
  await expect(draft).toHaveValue('還沒儲存的草稿');
  await expect(page).toHaveURL(editorUrl);
  await page.close();
  const reopened = await context.newPage();
  await reopened.goto(web.href);
  await expect(semanticText(reopened, /離線副本（唯讀）/)).toBeVisible({ timeout: 25_000 });
  await tap(reopened, semanticText(reopened, /離線旅程測試/));
  await expect(semanticText(reopened, /離線讀取的海邊/)).toBeVisible();
  await expect(semanticText(reopened, /最後同步：/)).toBeVisible();
  await expect(semanticText(reopened, /未排時間/)).toBeVisible();
  await expect(semanticText(reopened, /需準時 · 14:20（旅程當地時間）/)).toBeVisible();
  await expect(semanticText(reopened, /集合：車站北門/)).toBeVisible();
  await expect(semanticText(reopened, /集合地址：中央大路 100 號/)).toBeVisible();
  await expect(reopened.getByRole('button', { name: '複製集合地址' })).toBeVisible();
  await expect(semanticText(reopened, /private-booking/)).toHaveCount(0);
  expect(await reopened.evaluate(() => Object.keys(localStorage)
    .filter((key) => key.includes('offline_trip_v1:'))
    .map((key) => JSON.stringify(JSON.parse(localStorage.getItem(key))))))
    .toEqual([expect.not.stringContaining('private-booking')]);
  await expect(reopened.getByRole('button', { name: '新增地點' })).toHaveCount(0);

  await context.setOffline(false);
  const online = reopened.getByRole('button', { name: '回線上旅程', exact: true });
  await expect(online).toBeEnabled();
  await tapSettledButton(reopened, '回線上旅程');
  await expect(reopened).toHaveURL(/#\/trips$/);
  await tap(reopened, reopened.getByRole('button', { name: '登出' }));
  await signIn(reopened, 'invitee');
  await tap(reopened, reopened.getByRole('button', { name: '離線行程', exact: true }));
  await expect(semanticText(reopened, /尚未下載離線副本/)).toBeVisible();
  await expect(semanticText(reopened, /離線旅程測試/)).toHaveCount(0);

  // A saved invitation must not replace the offline home. Once back online,
  // the app can go to the original invitation through its normal flow.
  const pendingToken = 'f'.repeat(64);
  await reopened.evaluate((token) => {
    localStorage.setItem('flutter.pending_trip_invite', JSON.stringify(token));
  }, pendingToken);
  await context.setOffline(true);
  await reopened.close();
  const pending = await context.newPage();
  const inviteUrl = new URL(web.href);
  inviteUrl.hash = '/invite/' + pendingToken;
  await pending.goto(inviteUrl.href);
  await expect(semanticText(pending, /尚未下載離線副本/)).toBeVisible({ timeout: 25_000 });
  await expect(pending).toHaveURL(/#\/offline$/);
  await context.setOffline(false);
  await expect(pending.getByRole('button', { name: '回線上旅程' })).toBeEnabled();
  const [preview] = await Promise.all([
    responseFor(pending, 'POST', '/rest/v1/rpc/preview_trip_invite_link'),
    tap(pending, pending.getByRole('button', { name: '回線上旅程' })),
  ]);
  expect(preview.request().postDataJSON().p_token).toBe(pendingToken);
});

async function createInvite(owner, permission) {
  await owner.bringToFront();
  await tap(owner, owner.getByRole('button', { name: '邀請成員', exact: true }));
  await expect(owner.getByRole('textbox', { name: '對方的 Email' })).toBeVisible();
  await tapSettledButton(owner, '分享連結');
  // Both modes have a "可編輯" button. Never select email permissions by mistake.
  await expect(owner.getByRole('textbox', { name: '對方的 Email' })).toBeHidden();
  await expect(owner.getByRole('button', { name: '產生邀請連結', exact: true })).toBeEnabled();
  await tapSettledButton(owner, permission === 'viewer' ? '唯讀' : '可編輯');
  const [created] = await Promise.all([
    responseFor(owner, 'POST', '/rest/v1/rpc/create_trip_invite_link'),
    tapSettledButton(owner, '產生邀請連結'),
  ]);
  const result = await (await successful(created)).json();
  expect(result).toMatchObject({ status: 'success', permission });
  expect(result.token).toMatch(/^[0-9a-f]{64}$/);
  // Flutter renders SelectableText on canvas, not as ordinary DOM text.
  // Use the app's Copy Link action and validate the link the user gets.
  await owner.context().grantPermissions(['clipboard-read', 'clipboard-write'], {
    origin: web.origin,
  });
  await owner.bringToFront();
  await tap(owner, owner.getByRole('button', { name: '複製連結', exact: true }));
  // The transient Flutter snackbar is not a reliable DOM signal. Check
  // the actual clipboard contents rather than an accessibility notice.
  const expected = new URL(web);
  expected.searchParams.set('invite', result.token);
  let copied;
  await expect.poll(async () => {
    copied = await owner.evaluate(() => navigator.clipboard.readText());
    return copied;
  }, { message: 'browser clipboard contains the generated invitation' }).toBe(expected.href);
  const link = new URL(copied);
  expect(link.origin).toBe(web.origin);
  expect(link.pathname).toBe('/');
  expect(link.searchParams.get('invite')).toBe(result.token);
  return link;
}

async function acceptInvite(invitee, { url, permission, title, ownerAuth }) {
  const unauthenticatedLookups = [];
  const watchInviteLookups = (request) => {
    const path = new URL(request.url()).pathname;
    if (path.startsWith('/rest/v1/')) unauthenticatedLookups.push(path);
  };
  invitee.on('request', watchInviteLookups);
  await invitee.goto(localAuthEntry(url, 'invitee').href);
  await expect(semanticText(invitee, /你收到一則旅伴邀請/)).toBeVisible();
  await expect(semanticText(invitee, /登入後繼續加入/)).toBeVisible();
  const tripTitle = new RegExp(title.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'));
  await expect(semanticText(invitee, tripTitle)).toHaveCount(0);
  await expect(invitee.getByRole('button', {name: '確認加入'})).toHaveCount(0);
  // Model the browser returning to the app origin with no invite in its URL.
  // The intent must have been saved, not reconstructed from a live preview.
  await invitee.goto(localAuthEntry(web, 'invitee').href);
  await expect(semanticText(invitee, /你收到一則旅伴邀請/)).toBeVisible();
  expect(unauthenticatedLookups).toEqual([]);
  invitee.off('request', watchInviteLookups);
  const auth = await signInHere(invitee);
  expect(auth.user.id).not.toBe(ownerAuth.user.id);
  const permissionLabel = permission === 'viewer' ? '唯讀' : '可編輯';
  await expect(semanticText(invitee, `加入權限：${permissionLabel}`)).toBeVisible();
  const accepted = responseFor(invitee, 'POST', '/rest/v1/rpc/accept_trip_invite_link');
  await tap(invitee, invitee.getByRole('button', { name: '確認加入' }));
  const result = await (await successful(await accepted)).json();
  expect(result).toMatchObject({ status: 'success', permission });
  expect(result.trip_id).toMatch(/^[0-9a-f-]{36}$/);
  await expect(semanticText(invitee, title)).toBeVisible();
  return { auth, tripId: result.trip_id };
}

async function closeInviteSheet(owner) {
  // Tap the modal backdrop, then wait for the sheet to disappear.
  await owner.mouse.click(30, 50);
  await expect(owner.getByRole('button', { name: '重設連結並套用權限' })).not.toBeVisible();
}

test('a signed-in traveler can preview a valid invite and sees safe recovery if it is revoked', async ({ browser }) => {
  test.setTimeout(90_000);
  const ownerContext = await browser.newContext();
  const travelerContext = await browser.newContext();
  try {
    const owner = await ownerContext.newPage();
    const ownerAuth = await signIn(owner, 'owner');
    const title = '邀請失效預覽測試';
    const trip = await createTrip(owner, title);
    const invite = await createInvite(owner, 'viewer');
    const traveler = await travelerContext.newPage();
    await signIn(traveler, 'invitee');
    // Wait for the authenticated app, not just the token endpoint response,
    // before opening the invitation in a new document.
    await expect(traveler.getByRole('button', {name: '新增旅程'})).toBeVisible();
    await traveler.goto(invite.href);
    await expect(semanticText(traveler, title)).toBeVisible();
    await expect(semanticText(traveler, '加入權限：唯讀')).toBeVisible();
    await expect(traveler.getByRole('button', {name: '確認加入'})).toBeVisible();
    const revoked = await ownerContext.request.post(
      new URL('/rest/v1/rpc/revoke_trip_invite_link', api).href, {
        headers: {apikey: anonKey, Authorization: `Bearer ${ownerAuth.access_token}`},
        data: {p_trip_id: trip.id},
      },
    );
    expect(revoked.ok()).toBe(true);
    expect(await revoked.json()).toMatchObject({status: 'success'});
    await traveler.reload();
    await expect(semanticText(traveler, '邀請連結已失效或已撤銷')).toBeVisible();
    await expect(semanticText(traveler, /索取新的邀請連結/)).toBeVisible();
    await expect(semanticText(traveler, title)).toHaveCount(0);
    await expect(traveler.getByRole('button', {name: '確認加入'})).toHaveCount(0);
  } finally {
    await travelerContext.close();
    await ownerContext.close();
  }
});

test('a moved stop stays on day two after a full browser reload', async ({ page }) => {
  const tripTitle = 'Harness Web Trip';
  const stopTitle = 'Harness River Walk';
  const dayOne = page.getByRole('tab', { name: /第一天/ });
  const dayTwo = page.getByRole('tab', { name: /第二天/ });
  const stop = page.getByRole('button', { name: new RegExp(stopTitle) });

  await test.step('sign in through the disposable Supabase Auth', () => signIn(page, 'owner'));

  const tripId = await test.step('create a trip and add a stop on its first day', async () => {
    const trip = await createTrip(page, tripTitle);
    await addStop(page, stopTitle);
    await tap(page, dayOne);
    await expect(stop).toBeVisible();
    return trip.id;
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
    expect(tripId).toMatch(/^[0-9a-f-]{36}$/);
    const days = responseFor(page, 'GET', '/rest/v1/days');
    const stops = responseFor(page, 'GET', '/rest/v1/stops');
    await page.reload();
    const [dayRows, stopRows] = await Promise.all([
      days.then(successful).then((response) => response.json()),
      stops.then(successful).then((response) => response.json()),
    ]);
    // The owner can see other fixtures' trips; they also have a day two.
    const targetDay = dayRows.find((day) => day.trip_id === tripId && day.label === '第二天');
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

test('manual travel warning uses the next reservation and survives reload', async ({ page }) => {
  const owner = await signIn(page, 'owner');
  await createTrip(page, 'Harness Travel Timing');
  const from = await addStop(page, 'Transit Museum');
  const headers = { apikey: anonKey, Authorization: `Bearer ${owner.access_token}` };
  const arrival = await page.request.patch(
    new URL(`/rest/v1/stops?id=eq.${from.id}`, api).href,
    { headers, data: { time: '11:00' } },
  );
  expect(arrival.ok(), await arrival.text()).toBeTruthy();
  const inserted = await page.request.post(
    new URL('/rest/v1/rpc/create_stop_with_color_names', api).href,
    {
      headers,
      data: {
        p_day_id: from.day_id,
        p_stop: {
          title: 'KTX Station',
          time: '12:50',
          sort_order: from.sort_order + 1,
          reservation: { local_time: '12:34' },
        },
      },
    },
  );
  expect(inserted.ok(), await inserted.text()).toBeTruthy();

  await page.reload();
  await expect(semanticText(page, /KTX Station/)).toBeVisible();
  await tap(page, page.getByRole('button', { name: /Transit Museum/ }));
  await expect(semanticText(page, '編輯地點')).toBeVisible();
  await openMoreOptions(page);
  const endTime = page.getByRole('textbox', { name: /預計結束時間/ });
  const travel = page.getByRole('textbox', { name: /到下一站分鐘數/ });
  await revealInForm(page, endTime);
  await enterText(page, endTime, '12:10');
  await revealInForm(page, travel);
  await enterText(page, travel, '30');
  const updated = responseFor(page, 'POST', '/rest/v1/rpc/update_stop_with_color_names');
  await tap(page, page.getByRole('button', { name: '儲存地點' }));
  expect(await (await successful(await updated)).json()).toMatchObject({
    id: from.id, transition: { end_time: '12:10', travel_minutes: 30 },
  });

  const warning = semanticText(page, /到 KTX Station 的時間少了 6 分鐘/);
  await expect(warning).toBeVisible();
  await page.reload();
  await expect(warning).toBeVisible();
});

test('an invited viewer can read the shared trip but only the owner can add a stop', async ({
  page: owner, browser,
}) => {
  test.setTimeout(90_000);
  const title = 'Harness Shared Trip';
  const existingStop = 'Harness Existing Stop';
  const newStop = 'Harness Owner Addition';
  const viewerContext = await browser.newContext();
  try {
    const viewer = await viewerContext.newPage();
    const ownerAuth = await signIn(owner, 'owner');
    await createTrip(owner, title);
    await addStop(owner, existingStop);
    await expect(owner.getByRole('button', { name: new RegExp(existingStop) })).toBeVisible();

    const inviteUrl = await test.step('owner generates a viewer invitation', () =>
      createInvite(owner, 'viewer'));

    const { auth: viewerAuth, tripId } = await test.step('a different account opens and accepts the link', async () => {
      const accepted = await acceptInvite(viewer, {
        url: inviteUrl, permission: 'viewer', title, ownerAuth,
      });
      await expect(semanticText(viewer, /你目前僅限查看此旅程/)).toBeVisible();
      await tap(viewer, viewer.getByRole('tab', { name: /第一天/ }));
      // Read-only stop cards expose one semantic string with the title
      // and a read-only hint, not a standalone title element.
      await expect(semanticText(viewer, new RegExp(`^${existingStop}\\s+此旅程僅限查看`))).toBeVisible();
      await expect(viewer.getByRole('button', { name: '新增地點', exact: true })).toHaveCount(0);
      return accepted;
    });

    await test.step('disposable Supabase denies writes to the accepted viewer', async () => {
      const headers = { apikey: anonKey, Authorization: `Bearer ${viewerAuth.access_token}` };
      const daysUrl = new URL('/rest/v1/days', api);
      daysUrl.search = new URLSearchParams({ trip_id: `eq.${tripId}`, select: 'id,label' });
      const days = await fetch(daysUrl, { headers, redirect: 'error' });
      expect(days.status).toBe(200);
      const day = (await days.json()).find((entry) => entry.label === '第一天');
      expect(day?.id).toBeDefined();

      const result = await fetch(new URL('/rest/v1/rpc/create_stop_with_color_names', api), {
        method: 'POST',
        headers: { ...headers, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          p_day_id: day.id, p_stop: { title: newStop }, p_color_names: {},
        }),
        redirect: 'error',
      });
      expect(result.status).toBe(403);
      expect((await result.json()).code).toBe('42501');

      const stopsUrl = new URL('/rest/v1/stops', api);
      stopsUrl.search = new URLSearchParams({
        day_id: `eq.${day.id}`, title: `eq.${newStop}`, select: 'id',
      });
      const stops = await fetch(stopsUrl, { headers, redirect: 'error' });
      expect(stops.status).toBe(200);
      expect(await stops.json()).toEqual([]);
    });

    await test.step('the owner can add a stop and the viewer sees it after reload', async () => {
      await closeInviteSheet(owner);
      await addStop(owner, newStop);
      await viewer.reload();
      await tap(viewer, viewer.getByRole('tab', { name: /第一天/ }));
      await expect(semanticText(viewer, new RegExp(`^${newStop}\\s+此旅程僅限查看`))).toBeVisible();
      await expect(viewer.getByRole('button', { name: '新增地點', exact: true })).toHaveCount(0);
    });
  } finally {
    await viewerContext.close();
  }
});

test('an invited editor can add and update stops without owner invitation privileges', async ({
  page: owner, browser,
}) => {
  test.setTimeout(90_000);
  const title = 'Harness Editor Trip';
  const initialTitle = 'Harness Editor Station';
  const updatedTitle = 'Harness Editor Riverside';
  const editorContext = await browser.newContext();
  try {
    const editor = await editorContext.newPage();
    const ownerAuth = await signIn(owner, 'owner');
    await createTrip(owner, title);
    const url = await test.step('owner generates an editor invitation', () =>
      createInvite(owner, 'editor'));
    await closeInviteSheet(owner);

    const { auth: editorAuth, tripId } = await test.step('editor accepts in a separate browser session', async () => {
      const accepted = await acceptInvite(editor, { url, permission: 'editor', title, ownerAuth });
      await expect(semanticText(editor, /協作模式/)).toBeVisible();
      return accepted;
    });

    const stopId = await test.step('editor adds a stop and changes its title', async () => {
      await addStop(editor, initialTitle);
      await tap(editor, editor.getByRole('tab', { name: /第一天/ }));
      await tap(editor, editor.getByRole('button', { name: new RegExp(initialTitle) }));
      await enterText(editor, editor.getByRole('textbox', { name: /地點名稱/ }), updatedTitle, { replace: true });
      const updated = responseFor(editor, 'POST', '/rest/v1/rpc/update_stop_with_color_names');
      await tap(editor, editor.getByRole('button', { name: '儲存地點' }));
      const row = await (await successful(await updated)).json();
      expect(row).toMatchObject({ id: expect.any(String), title: updatedTitle });
      return row.id;
    });

    await test.step('editor has no invitation-management controls or API access', async () => {
      await expect(editor.getByRole('button', { name: '邀請成員', exact: true })).toHaveCount(0);
      await tap(editor, editor.getByRole('button', { name: '旅程操作', exact: true }));
      await expect(semanticText(editor, '退出旅程')).toBeVisible();
      await expect(semanticText(editor, '成員管理')).toHaveCount(0);
      for (const [auth, status] of [[ownerAuth, 'success'], [editorAuth, 'not_owner']]) {
        const result = await fetch(new URL('/rest/v1/rpc/get_trip_invite_link', api), {
          method: 'POST',
          headers: { apikey: anonKey, Authorization: `Bearer ${auth.access_token}`, 'Content-Type': 'application/json' },
          body: JSON.stringify({ p_trip_id: tripId }),
          redirect: 'error',
        });
        expect(result.status).toBe(200);
        expect(await result.json()).toMatchObject({ status });
      }
    });

    await test.step('owner sees the updated stop after a real browser reload', async () => {
      const stops = responseFor(owner, 'GET', '/rest/v1/stops');
      await owner.reload();
      const rows = await (await successful(await stops)).json();
      expect(rows.filter((row) => row.id === stopId)).toEqual([
        expect.objectContaining({ title: updatedTitle }),
      ]);
      await tap(owner, owner.getByRole('tab', { name: /第一天/ }));
      await expect(owner.getByRole('button', { name: new RegExp(updatedTitle) })).toBeVisible();
      await expect(owner.getByRole('button', { name: new RegExp(initialTitle) })).toHaveCount(0);
    });
  } finally {
    await editorContext.close();
  }
});

async function openMoreOptions(page) {
  await tap(page, page.getByRole('button', { name: '更多選項', exact: true }));
}

// The photo controls are in the scrollable advanced section.
async function revealInForm(page, button) {
  const { width, height } = page.viewportSize();
  const x = width / 2;
  const y = height * 0.7;
  await page.mouse.move(x, y);
  await expect(async () => {
    const bounds = await button.boundingBox();
    if (bounds && bounds.y + bounds.height / 2 > 100 &&
        bounds.y + bounds.height / 2 < height - 125) return;
    await page.mouse.wheel(0, 140);
    throw new Error('Waiting for the photo form control to scroll into view');
  }).toPass({ timeout: 10_000, intervals: [250] });
}

// CanvasKit paints the thumbnail into the canvas. Detect the fixture's
// distinctive solid magenta rather than requiring a DOM image or a golden.
async function fixtureBounds(page, minPixels = 41) {
  const screenshot = await page.screenshot({ timeout: 3_000, scale: 'css' });
  return page.evaluate(async ({ encoded, minPixels }) => {
    const bytes = Uint8Array.from(atob(encoded), (char) => char.charCodeAt(0));
    const bitmap = await createImageBitmap(new Blob([bytes], { type: 'image/png' }));
    try {
      const scale = 4;
      const canvas = new OffscreenCanvas(Math.ceil(bitmap.width / scale), Math.ceil(bitmap.height / scale));
      const ctx = canvas.getContext('2d');
      ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
      const { data } = ctx.getImageData(0, 0, canvas.width, canvas.height);
      let count = 0;
      let top = canvas.height;
      let right = 0;
      for (let i = 0; i < data.length; i += 4) {
        if (data[i] <= 230 || data[i + 1] >= 25 || data[i + 2] <= 190) continue;
        count++;
        top = Math.min(top, Math.floor(i / 4 / canvas.width));
        right = Math.max(right, (i / 4) % canvas.width + 1);
      }
      return count >= minPixels ? {
        top: top * bitmap.height / canvas.height,
        right: right * bitmap.width / canvas.width,
      } : null;
    } finally {
      bitmap.close();
    }
  }, { encoded: screenshot.toString('base64'), minPixels });
}

async function paintedFixture(page, minPixels) {
  let bounds;
  await expect.poll(async () => {
    bounds = await fixtureBounds(page, minPixels);
    return bounds !== null;
  }, { message: 'the synthetic magenta photo is painted on the Flutter canvas' }).toBe(true);
  return bounds;
}

async function chooseFixturePhoto(page, name = 'harness-stop-photo.png') {
  const addPhoto = page.getByRole('button', { name: '新增照片', exact: true });
  await revealInForm(page, addPhoto);
  const chooser = page.waitForEvent('filechooser');
  await tap(page, addPhoto);
  await (await chooser).setFiles({
    name,
    mimeType: 'image/png',
    // Solid 16 × 12 PNG generated for the test; no real photo or metadata.
    buffer: Buffer.from('iVBORw0KGgoAAAANSUhEUgAAABAAAAAMCAIAAADkharWAAAAFUlEQVR4nGP4znSBJMQwqmFUA3YEANcTVtDI64r/AAAAAElFTkSuQmCC', 'base64'),
  });
}

test('a stop photo survives reload, then is removed from the trip and storage', async ({ page }) => {
  test.setTimeout(90_000);
  const stopTitle = 'Harness Photo Stop';
  // The thumbnail adds its own interactive control, so Flutter exposes
  // the named photo-bearing stop as a group rather than one button.
  const stop = page.getByRole('group', { name: new RegExp(`^${stopTitle}\\s`) });
  const owner = await signIn(page, 'owner');
  await createTrip(page, 'Harness Photo Trip');
  await tap(page, page.getByRole('button', { name: '新增地點', exact: true }));
  await enterText(page, page.getByRole('textbox', { name: /地點名稱/ }), stopTitle);

  const save = page.getByRole('button', { name: '儲存地點' });
  await test.step('choose a synthetic PNG through the real photo picker', async () => {
    await openMoreOptions(page);
    await chooseFixturePhoto(page);
    await paintedFixture(page);
  });

  const photo = await test.step('save the stop and record its uploaded photo row', async () => {
    const created = responseFor(page, 'POST', '/rest/v1/rpc/create_stop_with_color_names');
    const inserted = responseFor(page, 'POST', '/rest/v1/stop_photos');
    await tap(page, save);
    const [savedStop, savedPhoto] = await Promise.all(
      [created, inserted].map(async (pending) => (await successful(await pending)).json()),
    );
    expect(savedStop).toMatchObject({ id: expect.any(String), title: stopTitle });
    expect(savedPhoto).toMatchObject({
      id: expect.any(String), stop_id: savedStop.id, sort_order: 0,
      storage_path: expect.any(String),
    });
    const [userId, tripId, stopId, file, ...extra] = savedPhoto.storage_path.split('/');
    expect(userId).toBe(owner.user.id);
    expect(tripId).toMatch(/^[0-9a-f-]{36}$/);
    expect(stopId).toBe(savedStop.id);
    expect(file).toMatch(/^[0-9a-f-]{36}\.jpg$/);
    expect(extra).toEqual([]);
    await expect(stop).toBeVisible();
    return savedPhoto;
  });

  const signedImageUrl = await test.step('reload, match the photo row, and decode the image requested by the stop card', async () => {
    const reloadedRows = responseFor(page, 'GET', '/rest/v1/stop_photos');
    const reloadedImage = responseFor(page, 'GET', `/storage/v1/object/sign/stop-photos/${photo.storage_path}`);
    await page.reload();
    const rows = await (await successful(await reloadedRows)).json();
    expect(rows.filter((row) => row.stop_id === photo.stop_id)).toEqual([
      expect.objectContaining({
        id: photo.id, storage_path: photo.storage_path, sort_order: 0,
      }),
    ]);
    await tap(page, page.getByRole('tab', { name: /第一天/ }));
    await expect(stop).toBeVisible();

    // Flutter Web paints the thumbnail on a canvas, not as a DOM <img>.
    // Use the actual browser response for this object's signed URL, not a
    // test fetch, and verify the image bytes are valid in Chromium.
    const image = await successful(await reloadedImage);
    expect(image.headers()['content-type']).toMatch(/^image\/jpeg\b/i);
    const base64 = (await image.body()).toString('base64');
    const size = await page.evaluate(async (encoded) => {
      const bytes = Uint8Array.from(atob(encoded), (char) => char.charCodeAt(0));
      const bitmap = await createImageBitmap(new Blob([bytes], { type: 'image/jpeg' }));
      try {
        return [bitmap.width, bitmap.height];
      } finally {
        bitmap.close();
      }
    }, base64);
    expect(size).toEqual([16, 12]);
    await paintedFixture(page);
    return image.url();
  });

  await test.step('remove the existing photo through the edit form and save', async () => {
    const card = await stop.boundingBox();
    if (!card) throw new Error('The photo stop has no bounds');
    // The card also has a photo-preview gesture. Click its title area.
    await page.mouse.click(card.x + card.width / 2, card.y + 24);
    await expect(semanticText(page, '編輯地點')).toBeVisible();
    await openMoreOptions(page);
    await revealInForm(page, page.getByRole('button', { name: '新增照片', exact: true }));
    const thumbnail = await paintedFixture(page);
    // Flutter paints the thumbnail's unlabeled close icon at its upper-right
    // corner. Use the fixture bounds, not an absolute viewport coordinate.
    await page.mouse.click(thumbnail.right - 12, thumbnail.top + 12);
    await expect.poll(() => fixtureBounds(page), { message: 'the pending removal hides the edit thumbnail' }).toBeNull();

    const removedObject = responseFor(page, 'DELETE', '/storage/v1/object/stop-photos');
    const removedRow = responseFor(page, 'DELETE', '/rest/v1/stop_photos');
    await tap(page, save);
    const [storage, row] = await Promise.all([removedObject, removedRow].map(async (r) => successful(await r)));
    expect(storage.request().postDataJSON()).toEqual({ prefixes: [photo.storage_path] });
    expect(new URL(row.url()).searchParams.get('id')).toBe(`eq.${photo.id}`);
    await expect(page.getByRole('tab', { name: /第一天/ })).toBeVisible();
  });

  await test.step('reload and confirm the stop remains but its thumbnail, row and file are gone', async () => {
    const reloadedRows = responseFor(page, 'GET', '/rest/v1/stop_photos');
    await page.reload();
    const rows = await (await successful(await reloadedRows)).json();
    expect(rows.filter((row) => row.stop_id === photo.stop_id)).toEqual([]);
    await tap(page, page.getByRole('tab', { name: /第一天/ }));
    // With the child photo control gone, the card is exposed as a button.
    await expect(page.getByRole('button', { name: new RegExp(stopTitle) })).toBeVisible();
    expect(await fixtureBounds(page)).toBeNull();

    await expectStoredPhotoMissing(signedImageUrl);
  });
});

async function expectStoredPhotoMissing(signedImageUrl) {
  // Use the same signed URL, outside Chromium's image cache and without
  // rerunning authorization against a stop that may itself have been removed.
  const missing = await fetch(signedImageUrl, { redirect: 'error', cache: 'no-store' });
  expect([400, 404]).toContain(missing.status);
  const body = await missing.json();
  expect([body.code, body.error, body.message].filter(Boolean).join(' '))
    .toMatch(/NoSuchKey|not[_ ]found|does not exist/i);
}

test('a failed second photo upload rolls back the new stop and its first photo', async ({ page }) => {
  test.setTimeout(90_000);
  const stopTitle = 'Harness Rolled Back Photo Stop';
  const keptTitle = 'Harness Unrelated Stop';
  const owner = await signIn(page, 'owner');
  await createTrip(page, 'Harness Photo Rollback Trip');
  await addStop(page, keptTitle);
  const keptStop = page.getByRole('button', { name: new RegExp(keptTitle) });
  await expect(keptStop).toBeVisible();
  const tripUrl = page.url();
  const dayOne = page.getByRole('tab', { name: /第一天/ });
  await tap(page, dayOne);
  await tap(page, page.getByRole('button', { name: '新增地點', exact: true }));
  await enterText(page, page.getByRole('textbox', { name: /地點名稱/ }), stopTitle);
  const save = page.getByRole('button', { name: '儲存地點' });

  await test.step('choose two synthetic photos through the real Flutter picker', async () => {
    await openMoreOptions(page);
    await chooseFixturePhoto(page, 'harness-first-photo.png');
    await paintedFixture(page);
    await chooseFixturePhoto(page, 'harness-second-photo.png');
    // At the scanner's 4px sampling scale, one 90px thumbnail has at
    // most ~530 samples; 700 requires both pending thumbnails to paint.
    await paintedFixture(page, 700);
  });

  const uploadPrefix = `/storage/v1/object/stop-photos/${owner.user.id}/`;
  const uploadUrl = (url) => url.origin === api.origin && url.pathname.startsWith(uploadPrefix);
  const signPrefix = `/storage/v1/object/sign/stop-photos/${owner.user.id}/`;
  const injectedMessage = 'Harness injected second image upload failure';
  const gate = Promise.withResolvers();
  let firstUpload;
  let signedImageUrl;
  let savedStop;
  let savedPhoto;

  await page.route(uploadUrl, async (route) => {
    if (route.request().method() !== 'POST') return route.continue();
    const path = new URL(route.request().url()).pathname;
    firstUpload ??= path;
    if (path === firstUpload) return route.continue();
    await gate.promise;
    return route.fulfill({
      status: 500,
      headers: { 'access-control-allow-origin': web.origin },
      json: { statusCode: '500', error: 'Internal Server Error', message: injectedMessage },
    });
  });

  try {
    await test.step('prove the first photo is stored before allowing the second upload to fail', async () => {
      const created = responseFor(page, 'POST', '/rest/v1/rpc/create_stop_with_color_names');
      const inserted = responseFor(page, 'POST', '/rest/v1/stop_photos');
      const signed = page.waitForResponse((response) => {
        const url = new URL(response.url());
        return url.origin === api.origin && url.pathname.startsWith(signPrefix) &&
          response.request().method() === 'POST';
      });
      await tap(page, save);
      const [stop, photo, signing] = await Promise.all(
        [created, inserted, signed].map(async (response) => (await successful(await response)).json()),
      );
      savedStop = stop;
      savedPhoto = photo;
      expect(savedStop).toMatchObject({ id: expect.any(String), title: stopTitle });
      expect(savedPhoto).toMatchObject({ id: expect.any(String), stop_id: savedStop.id, sort_order: 0 });
      expect(firstUpload).toBe(`/storage/v1/object/stop-photos/${savedPhoto.storage_path}`);
      const signedPath = new URL(signing.signedURL, api);
      expect(signedPath.origin).toBe(api.origin);
      const signedToken = signedPath.searchParams.get('token');
      expect(signedToken).toBeTruthy();
      const url = new URL(`/storage/v1/object/sign/stop-photos/${savedPhoto.storage_path}`, api);
      url.searchParams.set('token', signedToken);
      signedImageUrl = url.href;
      const stored = await fetch(signedImageUrl, { redirect: 'error', cache: 'no-store' });
      expect(stored.status).toBe(200);
      expect(stored.headers.get('content-type')).toMatch(/^image\/jpeg\b/i);
      expect((await stored.arrayBuffer()).byteLength).toBeGreaterThan(0);
    });

    await test.step('release the injected failure and verify the rollback requests and visible error', async () => {
      const failed = page.waitForResponse((r) => uploadUrl(new URL(r.url())) &&
        r.request().method() === 'POST' && r.status() === 500);
      const deleteObject = responseFor(page, 'DELETE', '/storage/v1/object/stop-photos');
      const deletePhotoRow = responseFor(page, 'DELETE', '/rest/v1/stop_photos');
      const deleteStopRow = responseFor(page, 'DELETE', '/rest/v1/stops');
      const banner = expect(semanticText(page, /操作失敗，請稍後再試/), 'the current save error is shown')
        .toBeVisible({ timeout: 10_000 });
      gate.resolve();
      const [failure, object, photoRow, stopRow] = await Promise.all([
        failed, deleteObject.then(successful), deletePhotoRow.then(successful), deleteStopRow.then(successful), banner,
      ]);
      expect(new URL(failure.url()).pathname).not.toBe(firstUpload);
      expect(await failure.json()).toMatchObject({ message: injectedMessage });
      expect(object.request().postDataJSON()).toEqual({ prefixes: [savedPhoto.storage_path] });
      expect(new URL(photoRow.url()).searchParams.get('id')).toBe(`eq.${savedPhoto.id}`);
      expect(new URL(stopRow.url()).searchParams.get('id')).toBe(`eq.${savedStop.id}`);
    });
  } finally {
    gate.resolve();
    await page.unroute(uploadUrl);
  }

  await test.step('reopen and reload the trip; no partial stop, rows or file remain', async () => {
    // The error leaves the editor open. Return to the trip before reloading.
    await page.goto(tripUrl);
    await expect(dayOne).toBeVisible();
    await page.reload();
    await tap(page, dayOne);
    await expect(keptStop).toBeVisible();
    await expect(semanticText(page, new RegExp(stopTitle))).toHaveCount(0);

    const headers = { apikey: anonKey, Authorization: `Bearer ${owner.access_token}` };
    for (const [table, filter] of [['stops', 'id'], ['stop_photos', 'stop_id']]) {
      const url = new URL(`/rest/v1/${table}`, api);
      url.search = new URLSearchParams({ [filter]: `eq.${savedStop.id}`, select: 'id' });
      const rows = await fetch(url, { headers, redirect: 'error' });
      expect(rows.status).toBe(200);
      expect(await rows.json()).toEqual([]);
    }
    await expectStoredPhotoMissing(signedImageUrl);
  });
});

test('a failed photo replacement restores the existing stop and keeps its original photo', async ({ page }) => {
  test.setTimeout(90_000);
  const originalTitle = 'Harness Original Photo Stop';
  const editedTitle = 'Harness Unsaved Photo Edit';
  const save = page.getByRole('button', { name: '儲存地點' });
  const dayOne = page.getByRole('tab', { name: /第一天/ });
  const stop = page.getByRole('group', { name: new RegExp(`^${originalTitle}\\s`) });
  const owner = await signIn(page, 'owner');
  await createTrip(page, 'Harness Edit Rollback Trip');
  const tripUrl = page.url();

  const { photo, originalImage } = await test.step('create a stop and store a real original photograph', async () => {
    await tap(page, page.getByRole('button', { name: '新增地點', exact: true }));
    await enterText(page, page.getByRole('textbox', { name: /地點名稱/ }), originalTitle);
    await openMoreOptions(page);
    await chooseFixturePhoto(page, 'harness-original.png');
    await paintedFixture(page);

    const inserted = responseFor(page, 'POST', '/rest/v1/stop_photos');
    const loaded = page.waitForResponse((r) => {
      const url = new URL(r.url());
      return url.origin === api.origin && r.request().method() === 'GET' &&
        url.pathname.startsWith(`/storage/v1/object/sign/stop-photos/${owner.user.id}/`);
    });
    await tap(page, save);
    const [photo, image] = await Promise.all([inserted.then(successful).then((r) => r.json()), loaded.then(successful)]);
    expect(photo).toMatchObject({ id: expect.any(String), stop_id: expect.any(String), storage_path: expect.any(String) });
    expect(new URL(image.url()).pathname).toBe(`/storage/v1/object/sign/stop-photos/${photo.storage_path}`);
    await expect(stop).toBeVisible();
    await paintedFixture(page);
    return { photo, originalImage: await image.body() };
  });

  await test.step('rename the existing stop and swap its original thumbnail in the edit form', async () => {
    const card = await stop.boundingBox();
    if (!card) throw new Error('The photo stop has no bounds');
    await page.mouse.click(card.x + card.width / 2, card.y + 24);
    await expect(semanticText(page, '編輯地點')).toBeVisible();
    await enterText(page, page.getByRole('textbox', { name: /地點名稱/ }), editedTitle, { replace: true });
    await openMoreOptions(page);
    await revealInForm(page, page.getByRole('button', { name: '新增照片', exact: true }));
    const thumbnail = await paintedFixture(page);
    await page.mouse.click(thumbnail.right - 12, thumbnail.top + 12);
    await expect.poll(() => fixtureBounds(page), { message: 'the original thumbnail was removed from the draft' }).toBeNull();
    await chooseFixturePhoto(page, 'harness-replacement.png');
    await paintedFixture(page);
  });

  await test.step('fail only the new upload and verify the app restores the submitted title change', async () => {
    const prefix = `/storage/v1/object/stop-photos/${photo.storage_path.slice(0, photo.storage_path.lastIndexOf('/') + 1)}`;
    const isReplacement = (url) => url.origin === api.origin && url.pathname.startsWith(prefix) &&
      url.pathname !== `/storage/v1/object/stop-photos/${photo.storage_path}`;
    const injectedMessage = 'Harness injected photo replacement failure';
    const captureUpdates = [];
    const capture = (r) => {
      const url = new URL(r.url());
      if (url.origin === api.origin && url.pathname === '/rest/v1/rpc/update_stop_with_color_names' &&
          r.request().method() === 'POST') captureUpdates.push(r);
    };
    page.on('response', capture);
    await page.route(isReplacement, (route) => route.request().method() === 'POST' ? route.fulfill({
      status: 500,
      headers: { 'access-control-allow-origin': web.origin },
      json: { statusCode: '500', error: 'Internal Server Error', message: injectedMessage },
    }) : route.continue());
    try {
      const failed = page.waitForResponse((r) => isReplacement(new URL(r.url())) &&
        r.request().method() === 'POST' && r.status() === 500);
      const banner = expect(semanticText(page, /操作失敗，請稍後再試/), 'the save error is shown')
        .toBeVisible({ timeout: 10_000 });
      await tap(page, save);
      const [response] = await Promise.all([failed, banner]);
      expect(await response.json()).toMatchObject({ message: injectedMessage });
      const rows = await Promise.all(captureUpdates.map(async (r) => (await successful(r)).json()));
      expect(rows).toEqual([
        expect.objectContaining({ id: photo.stop_id, title: editedTitle }),
        expect.objectContaining({ id: photo.stop_id, title: originalTitle }),
      ]);
    } finally {
      page.off('response', capture);
      await page.unroute(isReplacement);
    }
  });

  await test.step('fully reload and verify the same stop, photo record and original bytes survive', async () => {
    // The failed save keeps the edit form open. Reopen the trip first.
    await page.goto(tripUrl);
    await expect(dayOne).toBeVisible();
    const stops = responseFor(page, 'GET', '/rest/v1/stops');
    const photos = responseFor(page, 'GET', '/rest/v1/stop_photos');
    const image = responseFor(page, 'GET', `/storage/v1/object/sign/stop-photos/${photo.storage_path}`);
    await page.reload();
    const [stopRows, photoRows] = await Promise.all(
      [stops, photos].map(async (r) => (await successful(await r)).json()),
    );
    expect(stopRows.filter((row) => row.id === photo.stop_id)).toEqual([
      expect.objectContaining({ title: originalTitle }),
    ]);
    expect(photoRows.filter((row) => row.stop_id === photo.stop_id)).toEqual([
      expect.objectContaining({ id: photo.id, storage_path: photo.storage_path, sort_order: photo.sort_order }),
    ]);
    await tap(page, dayOne);
    await expect(stop).toBeVisible();
    await expect(semanticText(page, new RegExp(editedTitle))).toHaveCount(0);
    await paintedFixture(page);
    const restoredImage = await successful(await image);
    expect((await restoredImage.body()).equals(originalImage)).toBe(true);
  });
});


test('save a candidate without a date, schedule it, then reload the itinerary', async ({ page }) => {
  await signIn(page, 'owner');
  await createTrip(page, 'Harness Candidate Trip');
  const title = 'Harness Candidate Cafe';
  const mapUrl = 'https://maps.example.com/candidate-cafe';
  const openCandidates = async () => {
    await tap(page, page.getByRole('button', { name: '旅程操作' }));
    await tap(page, semanticText(page, '候選地點'));
    await expect(page.getByRole('button', { name: '新增候選地點', exact: true })).toBeEnabled();
  };
  await openCandidates();
  await tap(page, page.getByRole('button', { name: '新增候選地點', exact: true }));
  await enterText(page, page.getByRole('textbox', { name: /候選名稱/ }), title);
  await enterText(page, page.getByRole('textbox', { name: /地圖連結/ }), mapUrl);
  const inserted = responseFor(page, 'POST', '/rest/v1/trip_stop_candidates');
  await tap(page, page.getByRole('button', { name: '儲存候選地點', exact: true }));
  expect(await (await successful(await inserted)).json()).toMatchObject({ title, map_url: mapUrl });
  await expect(semanticText(page, new RegExp(title))).toBeVisible();
  await tap(page, page.getByRole('button', { name: '排入日期', exact: true }));
  const converted = responseFor(page, 'POST', '/rest/v1/rpc/schedule_trip_stop_candidate');
  await tap(page, semanticText(page, /第二天.*·/));
  expect(await (await successful(await converted)).json()).toMatch(/^[0-9a-f-]{36}$/);
  const secondDay = page.getByRole('tab', { name: /第二天/ });
  await expect(secondDay).toHaveAttribute('aria-selected', 'true');
  await expect(semanticText(page, new RegExp(title))).toBeVisible();
  const stops = responseFor(page, 'GET', '/rest/v1/stops');
  await page.reload();
  const rows = await (await successful(await stops)).json();
  expect(rows.filter((row) => row.title === title)).toEqual([
    expect.objectContaining({ map_url: mapUrl, time: null }),
  ]);
  await expect(secondDay).toBeVisible();
  if (await secondDay.getAttribute('aria-selected') !== 'true') await tap(page, secondDay);
  await expect(semanticText(page, new RegExp(title))).toBeVisible();
  await openCandidates();
  await expect(semanticText(page, /還沒有候選地點/)).toBeVisible();
});
