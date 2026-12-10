// End-to-end: loads dist-e2e/ (the built extension, with Auto mode permissions pre-granted because a
// headless run cannot click Chrome's permission prompt) in headless Chromium. Every page comes from
// tests/fixtures via request interception; any other request is aborted.
process.env.PW_EXPERIMENTAL_SERVICE_WORKER_NETWORK_EVENTS = '1';

import { chromium, expect, test, type BrowserContext, type Page, type Worker } from '@playwright/test';
import { mkdtempSync, readFileSync, readdirSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const ROOT = resolve(process.cwd());
const DIST_E2E = join(ROOT, 'dist-e2e');
const DIST = join(ROOT, 'dist');
const FIX = join(ROOT, 'tests/fixtures');

const PAGES: Record<string, string> = {
  amazon: 'https://www.amazon.com/checkout/p/p-106-0000000/pay',
  amazonProduct: 'https://www.amazon.com/dp/B000TEST01',
  doordash: 'https://www.doordash.com/consumer/checkout/',
  united: 'https://www.united.com/en/us/checkout/payment',
  unitedCorner: 'https://www.united.com/en/us/checkout/review',
  instacart: 'https://www.instacart.com/store/checkout_v4',
  airbnb: 'https://www.airbnb.com/book/stays/12345678?numberOfAdults=2',
  gbp: 'https://www.example-shop.co.uk/checkout',
  unknown: 'https://www.tiny-candle-shop.com/products/lavender',
  pizzeria: 'https://www.marios-pizzeria-test.com/order/checkout',
  amazonSaved: 'https://www.amazon.com/checkout/p/p-106-0000001/pay',
  targetSaved: 'https://www.target.com/checkout',
  doordashSaved: 'https://www.doordash.com/consumer/checkout/payment/',
};
const FILES: Record<string, string> = {
  amazon: 'amazon-checkout.html',
  amazonProduct: 'amazon-product.html',
  doordash: 'doordash-checkout.html',
  united: 'united-checkout.html',
  unitedCorner: 'united-checkout-corner.html',
  instacart: 'instacart-checkout.html',
  airbnb: 'airbnb-checkout.html',
  gbp: 'gbp-shop-checkout.html',
  unknown: 'unknown-shop.html',
  pizzeria: 'pizzeria-checkout.html',
  amazonSaved: 'amazon-saved-cards.html',
  targetSaved: 'target-saved-cards.html',
  doordashSaved: 'doordash-saved-cards.html',
};
const strip = (u: string) => {
  const x = new URL(u);
  return x.origin + x.pathname;
};
const ROUTES = new Map(Object.entries(PAGES).map(([k, u]) => [strip(u), join(FIX, FILES[k]!)]));
const PAYMENT_FRAME = /^https:\/\/(js\.stripe\.com|assets\.braintreegateway\.com)\//;

interface Ext {
  ctx: BrowserContext;
  sw: Worker;
  id: string;
  /** Requests made by the service worker, popup or options page to anything outside the extension. */
  extensionNetwork: string[];
  /** Requests to hosts that are not fixtures (all aborted). */
  unexpected: string[];
}

/** David's six cards (data/cards.json). A fresh install starts empty, so most tests store these first. */
const FIXTURE_CARDS = JSON.parse(readFileSync(join(ROOT, 'data/cards.json'), 'utf8'));

/**
 * Starts Chromium with the extension. A new profile gets the empty card file a
 * fresh install stores; this waits for it, so a test's own writes can't race
 * it. `cards: 'fixture'` (the default) then stores David's six cards when the
 * profile has none, as a profile from before the catalog would; 'none' keeps
 * the fresh, empty install.
 */
async function launch(profile: string, opts: { cards?: 'fixture' | 'none' } = {}): Promise<Ext> {
  const ctx = await chromium.launchPersistentContext(profile, {
    channel: 'chromium',
    headless: true,
    acceptDownloads: true,
    args: [`--disable-extensions-except=${DIST_E2E}`, `--load-extension=${DIST_E2E}`],
  });
  openContexts.push(ctx);
  const extensionNetwork: string[] = [];
  const unexpected: string[] = [];
  ctx.on('request', (req) => {
    const url = req.url();
    if (url.startsWith('chrome-extension://')) return;
    let fromExtension = !!req.serviceWorker();
    try {
      fromExtension ||= req.frame().url().startsWith('chrome-extension://');
    } catch {
      /* service worker requests have no frame */
    }
    if (fromExtension) extensionNetwork.push(url);
  });
  await ctx.route('**/*', async (route) => {
    const url = route.request().url();
    if (url.startsWith('chrome-extension://')) return route.continue(); // the extension's own files
    const file = ROUTES.get(strip(url));
    if (file) return route.fulfill({ status: 200, contentType: 'text/html; charset=utf-8', body: readFileSync(file) });
    if (PAYMENT_FRAME.test(url)) return route.fulfill({ status: 200, contentType: 'text/html', body: readFileSync(join(FIX, 'payment-frame.html')) });
    unexpected.push(url);
    return route.abort();
  });
  let [sw] = ctx.serviceWorkers();
  if (!sw) sw = await ctx.waitForEvent('serviceworker');
  const id = new URL(sw.url()).host;
  await expect.poll(() => sw.evaluate(async () => (await chrome.storage.local.get('cardsFile')).cardsFile !== undefined)).toBe(true);
  if ((opts.cards ?? 'fixture') === 'fixture') {
    await sw.evaluate(async (file) => {
      const { cardsFile } = (await chrome.storage.local.get('cardsFile')) as { cardsFile: { cards: unknown[] } };
      if (!cardsFile.cards.length) await chrome.storage.local.set({ cardsFile: file });
    }, FIXTURE_CARDS);
  }
  return { ctx, sw, id, extensionNetwork, unexpected };
}

async function openOptions(ext: Ext, hash = ''): Promise<Page> {
  const options = await ext.ctx.newPage();
  await options.goto(`chrome-extension://${ext.id}/options/index.html${hash}`);
  await expect(options.locator('#cardList, #noCards:not([hidden])').first()).toBeAttached();
  return options;
}

/** Opens a card's editor on the options page. */
async function editCard(options: Page, id: string): Promise<void> {
  await options.locator(`[data-testid="edit-${id}"]`).click();
  await expect(options.locator(`form[data-editor="${id}"]`)).toBeVisible();
}

// Every browser profile and browser this file starts, so the hooks below can close and delete
// them even when a test fails or times out. Each profile is a Chromium user-data folder of
// about 5 MB in the system temp folder; without this they piled up after every run.
const profiles: string[] = [];
const openContexts: BrowserContext[] = [];

function newProfile(): string {
  const dir = mkdtempSync(join(tmpdir(), 'bcp-e2e-'));
  profiles.push(dir);
  return dir;
}

async function removeProfiles(): Promise<void> {
  // Close first: a running Chromium keeps writing into its profile.
  for (const ctx of openContexts.splice(0)) await ctx.close().catch(() => {});
  for (const dir of profiles.splice(0)) rmSync(dir, { recursive: true, force: true, maxRetries: 3 });
}

test.afterEach(removeProfiles);
test.afterAll(removeProfiles); // in case an afterEach was cut short

async function tabIdFor(ext: Ext, url: string): Promise<number> {
  return expect
    .poll(async () => ext.sw.evaluate(async (u) => (await chrome.tabs.query({})).find((t) => t.url === u)?.id ?? null, url))
    .not.toBeNull()
    .then(() => ext.sw.evaluate(async (u) => (await chrome.tabs.query({})).find((t) => t.url === u)!.id!, url));
}

interface PageState {
  saved: string | null;
  highlight: { shown: boolean; label: string | null; count: number };
  following: boolean;
}

/** What the injected content script reports, or null when nothing has been injected into the tab. */
async function pageState(ext: Ext, tabId: number): Promise<PageState | null> {
  try {
    return (await ext.sw.evaluate(
      (t) => (globalThis as unknown as { bcpTest: { pageState: (id: number) => Promise<unknown> } }).bcpTest.pageState(t),
      tabId,
    )) as PageState;
  } catch {
    return null; // no content script in this tab
  }
}

/** Nothing of ours is in the page: no content script, no overlay. */
async function expectUntouched(ext: Ext, page: Page, tabId: number): Promise<void> {
  expect(await pageState(ext, tabId)).toBeNull();
  expect(await page.locator('bcp-highlight-host').count()).toBe(0);
  expect(await page.evaluate(() => (window as unknown as { __bcpLoaded?: boolean }).__bcpLoaded ?? null)).toBeNull();
}

/** First use: the popup's button asks Chrome for the optional scripting permission, then reads the page. */
async function clickPoint(popup: Page): Promise<void> {
  await popup.locator('#point').click();
  // Afterwards the button is gone (no digits saved) or offers to look again.
  await expect
    .poll(() => popup.evaluate(() => document.getElementById('point')?.textContent ?? 'gone'))
    .toMatch(/^(gone|Look for my card again)$/);
}

async function openPopup(ext: Ext, tabId: number): Promise<Page> {
  const popup = await ext.ctx.newPage();
  await popup.goto(`chrome-extension://${ext.id}/popup/index.html?tab=${tabId}`);
  await expect(popup.locator('#best, .site').first()).toBeVisible();
  return popup;
}

async function storage(ext: Ext, key: string): Promise<unknown> {
  return ext.sw.evaluate(async (k) => (await chrome.storage.local.get(k))[k], key);
}

function assertNoExtensionNetwork(ext: Ext): void {
  expect(ext.extensionNetwork, 'requests from the service worker, popup or options page').toEqual([]);
  expect(ext.unexpected, 'requests to non-fixture hosts').toEqual([]);
}

// ---------------------------------------------------------------------------

test('built extension: permissions, CSP and no network APIs in dist/', () => {
  const manifest = JSON.parse(readFileSync(join(DIST, 'manifest.json'), 'utf8'));
  expect(manifest.manifest_version).toBe(3);
  expect(manifest.permissions).toEqual(['storage', 'activeTab']);
  expect(manifest.optional_host_permissions).toBeUndefined();
  expect(manifest.optional_permissions).toEqual(['scripting']);
  expect(manifest.host_permissions).toBeUndefined();
  expect(manifest.content_scripts).toBeUndefined();
  expect(manifest.content_security_policy.extension_pages).toBe("script-src 'self'; object-src 'self'; connect-src 'none'");
  const files: string[] = [];
  const walk = (d: string) => readdirSync(d).forEach((f) => (statSync(join(d, f)).isDirectory() ? walk(join(d, f)) : files.push(join(d, f))));
  walk(DIST);
  for (const f of files.filter((x) => /\.(js|html)$/.test(x))) {
    const src = readFileSync(f, 'utf8');
    expect(src, f).not.toMatch(/\bfetch\s*\(|XMLHttpRequest|WebSocket|sendBeacon|EventSource|storage\.sync|importScripts/);
  }
});

test('click-to-check: unknown site asks for a category and the answer survives a browser restart', async () => {
  const profile = newProfile();
  let ext = await launch(profile);
  const page = await ext.ctx.newPage();
  await page.goto(PAGES.unknown!);
  let tabId = await tabIdFor(ext, PAGES.unknown!);
  let popup = await openPopup(ext, tabId);
  await expect(popup.locator('#ask')).toContainText('What kind of store is this?');
  await expect(popup.locator('#best')).toContainText('Chase Freedom Unlimited'); // general until answered
  await popup.locator('#ask-category').selectOption('restaurant');
  await popup.locator('#ask-save').click();
  await expect(popup.locator('#ask')).toHaveCount(0);
  await expect(popup.locator('#best')).toContainText('Amex Gold');
  await expect(popup.locator('#category-source')).toContainText('your choice');
  expect(await storage(ext, 'siteCategories')).toEqual({ 'tiny-candle-shop.com': 'restaurant' });
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();

  ext = await launch(profile); // restart with the same profile
  const again = await ext.ctx.newPage();
  await again.goto(PAGES.unknown!);
  tabId = await tabIdFor(ext, PAGES.unknown!);
  popup = await openPopup(ext, tabId);
  await expect(popup.locator('#best')).toContainText('Amex Gold');
  await expect(popup.locator('#ask')).toHaveCount(0);
  await expect(popup.locator('#category-source')).toContainText('your choice');
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('click-only: nothing runs on any page until the toolbar icon is clicked', async () => {
  const ext = await launch(newProfile());
  await ext.sw.evaluate(async () => chrome.storage.local.set({ last4: { 'amex-gold': '0001', 'amex-blue-cash-everyday': '0006' } }));
  // scripting is optional and not granted yet, so nothing can be registered or injected.
  expect(await ext.sw.evaluate(() => typeof chrome.scripting)).toBe('undefined');
  for (const key of ['amazonSaved', 'doordashSaved', 'united', 'instacart', 'airbnb']) {
    const page = await ext.ctx.newPage();
    await page.goto(PAGES[key]!);
    await page.waitForLoadState('load');
    await page.waitForTimeout(800);
    await expectUntouched(ext, page, await tabIdFor(ext, PAGES[key]!));
    await page.close();
  }
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('click-to-check: the popup shows the expected card on the five PRD checkout pages', async () => {
  const ext = await launch(newProfile());
  const expected: [string, string, string][] = [
    ['amazon', 'Amex Blue Cash Everyday · 3%', 'Chase Freedom Unlimited'],
    ['doordash', 'Amex Gold · 4x', 'Chase Sapphire Preferred'],
    ['united', 'United Explorer · 3x', 'Amex Gold'],
    ['instacart', 'Chase Sapphire Preferred · 3x', 'Chase Freedom Unlimited'],
    ['airbnb', 'Chase Sapphire Preferred · 3x', 'Chase Freedom Unlimited'],
  ];
  for (const [key, best, runner] of expected) {
    const page = await ext.ctx.newPage();
    await page.goto(PAGES[key]!);
    const tabId = await tabIdFor(ext, PAGES[key]!);
    const popup = await openPopup(ext, tabId);
    await expect(popup.locator('#best'), key).toContainText(best);
    await expect(popup.locator('#runner-up'), key).toContainText(runner);
    await popup.close();
    await page.close();
  }
  // DoorDash details and badge.
  const page = await ext.ctx.newPage();
  await page.goto(PAGES.doordash!);
  const tabId = await tabIdFor(ext, PAGES.doordash!);
  const popup = await openPopup(ext, tabId);
  await expect(popup.locator('#reason')).toHaveText('4x at restaurants, about 8 cents per dollar');
  await expect(popup.locator('#category')).toHaveValue('restaurant');
  expect(await ext.sw.evaluate((t) => chrome.action.getBadgeText({ tabId: t }), tabId)).toBe('GOLD');
  // Before the first "yes", opening the popup reads nothing from the page.
  await expect(popup.locator('#point')).toHaveText('Check this page');
  await expectUntouched(ext, page, tabId);
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('click-to-check: after one "Check this page", each click reads the page (GBP prices, foreign fees)', async () => {
  const ext = await launch(newProfile());
  const page = await ext.ctx.newPage();
  await page.goto(PAGES.gbp!);
  const tabId = await tabIdFor(ext, PAGES.gbp!);
  let popup = await openPopup(ext, tabId);
  await expect(popup.locator('#best')).not.toContainText('Chase Freedom Unlimited');
  await clickPoint(popup);
  await expect(popup.locator('.tag', { hasText: 'Detected:' })).toContainText('prices in GBP');
  await expect(popup.locator('[data-code="foreign_fees"]')).toBeVisible();
  await expect(popup.locator('#foreign')).toBeChecked();
  for (const name of ['Chase Freedom Unlimited', 'Amex Blue Cash Everyday']) await expect(popup.locator('#best')).not.toContainText(name);
  await popup.close();

  // A later click on another page reads it without the button.
  const pizza = await ext.ctx.newPage();
  await pizza.goto(PAGES.pizzeria!);
  const pizzaTab = await tabIdFor(ext, PAGES.pizzeria!);
  popup = await openPopup(ext, pizzaTab);
  await expect(popup.locator('#ask')).toContainText('looks like restaurants');
  await expect(popup.locator('#best')).toContainText('Amex Gold');
  expect(await pageState(ext, pizzaTab)).not.toBeNull();
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('privacy: typed text in a fake card field never reaches the extension', async () => {
  const ext = await launch(newProfile());
  const page = await ext.ctx.newPage();
  await page.goto(PAGES.united!);
  const tabId = await tabIdFor(ext, PAGES.united!);
  const typed = 'TYPED-SECRET-not-a-card';
  for (const sel of ['#ccname', '#ccnumber', '#ccexp', '#cccsc']) await page.locator(sel).fill(typed);
  const popup = await openPopup(ext, tabId);
  await clickPoint(popup);
  await expect.poll(async () => pageState(ext, tabId)).not.toBeNull();
  const sent = await ext.sw.evaluate(async (t) => {
    const messages: unknown[] = [];
    messages.push(await chrome.storage.local.get(null));
    messages.push(await (globalThis as unknown as { bcpTest: { pageState: (id: number) => Promise<unknown> } }).bcpTest.pageState(t));
    return JSON.stringify(messages);
  }, tabId);
  expect(sent).not.toContain('TYPED-SECRET');
  const lastPage = await ext.sw.evaluate(() => JSON.stringify((globalThis as unknown as { bcpTest: { lastPages: () => unknown } }).bcpTest.lastPages()));
  expect(lastPage).toContain('united.com');
  expect(lastPage).not.toContain('TYPED-SECRET');
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('upgrade: leftovers from the old Auto mode are removed; pause stops the outline', async () => {
  const ext = await launch(newProfile());
  await ext.sw.evaluate(async () =>
    chrome.storage.local.set({ settings: { paused: false, autoMode: true, preferCashOnTie: true }, neverSites: ['united.com'] }),
  );
  await ext.sw.evaluate(() => (globalThis as unknown as { bcpTest: { removeOldAutoMode: () => Promise<void> } }).bcpTest.removeOldAutoMode());
  expect(await storage(ext, 'settings')).toEqual({ paused: false, preferCashOnTie: true });
  expect(await storage(ext, 'neverSites')).toBeUndefined();

  const options = await ext.ctx.newPage();
  await options.goto(`chrome-extension://${ext.id}/options/index.html`);
  await expect(options.locator('#autoMode')).toHaveCount(0);
  await options.locator('#paused').check();
  await expect(options.locator('#status')).toContainText('Paused');
  await ext.sw.evaluate(async () => chrome.storage.local.set({ last4: { 'amex-gold': '0001' } }));
  const page = await ext.ctx.newPage();
  await page.goto(PAGES.doordashSaved!);
  const tabId = await tabIdFor(ext, PAGES.doordashSaved!);
  const popup = await openPopup(ext, tabId);
  await expect(popup.locator('#point')).toHaveCount(0);
  await expectUntouched(ext, page, tabId);
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('options: editing a rate changes the next recommendation without a reload; caps toggle', async () => {
  const ext = await launch(newProfile());
  const page = await ext.ctx.newPage();
  await page.goto(PAGES.doordash!);
  const tabId = await tabIdFor(ext, PAGES.doordash!);
  let popup = await openPopup(ext, tabId);
  await expect(popup.locator('#best')).toContainText('Amex Gold');
  await popup.close();

  const options = await openOptions(ext);
  await editCard(options, 'amex-gold');
  await options.locator('[data-testid="rate-amex-gold-restaurant"]').fill('1');
  await options.locator('[data-testid="save-card"]').click();
  await expect(options.locator('#status')).toContainText('Saved Amex Gold');
  await expect(options.locator('[data-testid="tags-amex-gold"]')).toContainText('Edited by you');

  popup = await openPopup(ext, tabId); // same tab, page not reloaded
  await expect(popup.locator('#best')).toContainText('Chase Sapphire Preferred');
  await popup.close();

  // Cap toggle from the popup on Amazon: BCE -> FU.
  const amazon = await ext.ctx.newPage();
  await amazon.goto(PAGES.amazon!);
  const amazonTab = await tabIdFor(ext, PAGES.amazon!);
  popup = await openPopup(ext, amazonTab);
  await expect(popup.locator('#best')).toContainText('Amex Blue Cash Everyday');
  await popup.locator('#caps input[data-card="amex-blue-cash-everyday"]').check();
  await expect(popup.locator('#best')).toContainText('Chase Freedom Unlimited');
  expect(await storage(ext, 'capState')).toEqual({ 'amex-blue-cash-everyday': { us_online_retail: { reached: true } } });

  // Bad edits are refused with a readable error, and nothing is saved.
  await options.reload();
  const before = await storage(ext, 'cardsFile');
  await editCard(options, 'amex-gold');
  await options.locator('[data-testid="base-amex-gold"]').fill('-5');
  await options.locator('[data-testid="save-card"]').click();
  await expect(options.locator('#editorErrors li').first()).toContainText('baseRate');
  await options.locator('[data-testid="base-amex-gold"]').fill('');
  await options.locator('[data-testid="save-card"]').click();
  await expect(options.locator('#editorErrors')).toContainText('Amex Gold: enter a base rate.');
  expect(await storage(ext, 'cardsFile')).toEqual(before);
  // Cancel leaves the card as it was.
  await options.locator('[data-testid="cancel-edit"]').click();
  await expect(options.locator('form[data-editor]')).toHaveCount(0);
  expect(await storage(ext, 'cardsFile')).toEqual(before);
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('options: a blank cap saves on a rule with a yearly period; a retyped quarterly cap stays quarterly; a card turned off while its editor is open stays off', async () => {
  const ext = await launch(newProfile());
  type StoredCards = { cards: { id: string; enabled?: boolean; rules: { category: string; capUsdPerYear?: number; capPeriod?: string; capGroup?: string }[] }[] };
  // Catalog rules name their cap period even when it is yearly. The supermarket cap is made quarterly, in a group.
  await ext.sw.evaluate(async () => {
    const { cardsFile } = (await chrome.storage.local.get('cardsFile')) as { cardsFile: StoredCards };
    for (const r of cardsFile.cards.find((c) => c.id === 'amex-gold')!.rules) {
      if (r.capUsdPerYear !== undefined) r.capPeriod = 'year';
      if (r.category === 'us_supermarket') Object.assign(r, { capPeriod: 'quarter', capGroup: 'grocery' });
    }
    await chrome.storage.local.set({ cardsFile });
  });
  const options = await openOptions(ext);
  await editCard(options, 'amex-gold');
  const row = options.locator('form[data-editor="amex-gold"] tr', { has: options.locator('[data-testid="rate-amex-gold-restaurant"]') });
  await row.getByLabel('Cap ($, blank for none)').fill('');
  await expect(row.getByLabel('Cap resets')).toBeDisabled();
  const grocery = options.locator('form[data-editor="amex-gold"] tr', { has: options.locator('[data-testid="rate-amex-gold-us_supermarket"]') });
  await grocery.getByLabel('Cap ($, blank for none)').fill(''); // cleared to retype
  await grocery.getByLabel('Cap ($, blank for none)').fill('30000');
  await expect(grocery.getByLabel('Cap resets')).toHaveValue('quarter');
  await options.locator('[data-testid="toggle-amex-gold"]').click(); // from the card's row, editor still open
  await expect(options.locator('#status')).toContainText('Amex Gold turned off');
  await options.locator('[data-testid="save-card"]').click();
  await expect(options.locator('#status')).toContainText('Saved Amex Gold');
  const gold = ((await storage(ext, 'cardsFile')) as StoredCards).cards.find((c) => c.id === 'amex-gold')!;
  const restaurant = gold.rules.find((r) => r.category === 'restaurant')!;
  expect(restaurant).not.toHaveProperty('capUsdPerYear');
  expect(restaurant).not.toHaveProperty('capPeriod');
  expect(gold.rules.find((r) => r.category === 'us_supermarket')).toMatchObject({ capUsdPerYear: 30000, capPeriod: 'quarter', capGroup: 'grocery' });
  expect(gold.enabled).toBe(false);
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('options: exporting and re-importing cards.json changes nothing; Remove all cards can be undone', async () => {
  const ext = await launch(newProfile());
  const options = await openOptions(ext);
  // Make a non-default edit first so the round trip is meaningful. Point values have their own Save.
  await options.locator('[data-testid="pv-united_miles"]').fill('1.35');
  await options.locator('#savePoints').click();
  await expect(options.locator('#status')).toContainText('Point values saved');
  const before = await storage(ext, 'cardsFile');
  expect((before as { pointValuesCents: Record<string, number> }).pointValuesCents.united_miles).toBe(1.35);

  const [download] = await Promise.all([options.waitForEvent('download'), options.locator('#export').click()]);
  expect(download.suggestedFilename()).toBe('cards.json');
  const path = await download.path();
  const exported = readFileSync(path, 'utf8');
  expect(JSON.parse(exported)).toEqual(before);

  await options.locator('#import').setInputFiles(path);
  await expect(options.locator('#status')).toContainText('Imported 6 cards');
  expect(await storage(ext, 'cardsFile')).toEqual(before);

  // A file that fails validation changes nothing.
  await options.locator('#import').setInputFiles({ name: 'bad.json', mimeType: 'application/json', buffer: Buffer.from('{"version":1,"cards":[]}') });
  await expect(options.locator('#status')).toContainText('Import failed');
  expect(await storage(ext, 'cardsFile')).toEqual(before);

  options.on('dialog', (d) => void d.accept());
  await options.locator('#removeAll').click();
  await expect(options.locator('#status')).toContainText('Removed all your cards.');
  expect(((await storage(ext, 'cardsFile')) as { cards: unknown[] }).cards).toEqual([]);
  await expect(options.locator('#noCards')).toBeVisible();
  await options.locator('#undo').click();
  await expect(options.locator('#cardList li.card-row')).toHaveCount(6);
  expect(await storage(ext, 'cardsFile')).toEqual(before);
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

// ---------------------------------------------------------------------------
// Saved-card highlight. Fake digits only: Gold 0001, CSP 0002, FU 0003, UA 0004, AA 0005, BCE 0006.

const FAKE_LAST4 = {
  'amex-gold': '0001',
  'chase-sapphire-preferred': '0002',
  'chase-freedom-unlimited': '0003',
  'united-explorer': '0004',
  'citi-aa-platinum': '0005',
  'amex-blue-cash-everyday': '0006',
};

async function setLast4(ext: Ext, map: Record<string, string>): Promise<void> {
  await ext.sw.evaluate(async (m) => chrome.storage.local.set({ last4: m }), map);
}

/** Inputs, radio state, aria state, focus and every input/change/click event the page saw. */
async function formSnapshot(page: Page): Promise<unknown> {
  return page.evaluate(() => ({
    checked: Array.from(document.querySelectorAll('input')).map((i) => `${i.id}:${i.checked}:${i.value}`),
    aria: Array.from(document.querySelectorAll('[aria-checked],[aria-selected]')).map(
      (e) => `${e.id}:${e.getAttribute('aria-checked')}:${e.getAttribute('aria-selected')}`,
    ),
    active: document.activeElement?.tagName ?? null,
    events: (window as unknown as { __events: string[] }).__events,
  }));
}

async function waitForHighlight(ext: Ext, tabId: number): Promise<PageState> {
  await expect.poll(async () => (await pageState(ext, tabId))?.highlight?.shown ?? false, { timeout: 10_000 }).toBe(true);
  return (await pageState(ext, tabId))!;
}

/** The overlay sits on the row: its box contains the row's box (plus a few pixels of padding). */
async function expectOutlined(page: Page, rowSelector: string): Promise<void> {
  const r = await page.evaluate((sel) => {
    const host = document.querySelector('bcp-highlight-host')!.getBoundingClientRect();
    const row = document.querySelector(sel)!.getBoundingClientRect();
    return { host: { l: host.left, t: host.top, r: host.right, b: host.bottom }, row: { l: row.left, t: row.top, r: row.right, b: row.bottom } };
  }, rowSelector);
  expect(r.host.l).toBeLessThanOrEqual(r.row.l);
  expect(r.host.t).toBeLessThanOrEqual(r.row.t);
  expect(r.host.r).toBeGreaterThanOrEqual(r.row.r);
  expect(r.host.b).toBeGreaterThanOrEqual(r.row.b);
  expect(r.host.r - r.host.l - (r.row.r - r.row.l)).toBeLessThan(12);
}

test('saved cards: a click outlines the best saved card and never touches the form', async () => {
  const ext = await launch(newProfile());
  await setLast4(ext, FAKE_LAST4);

  const cases = [
    { key: 'amazonSaved', card: 'Amex Blue Cash Everyday', last4: '0006', label: 'Best card', row: '#row-amex', saved: 'best' },
    { key: 'doordashSaved', card: 'Amex Gold', last4: '0001', label: 'Best card', row: '#row-amex', saved: 'best' },
    { key: 'targetSaved', card: 'Amex Blue Cash Everyday', last4: '0006', label: 'Runner-up', row: '#row-visa', saved: 'runnerUp' },
  ];
  let first = true;
  for (const c of cases) {
    const page = await ext.ctx.newPage();
    await page.goto(PAGES[c.key]!);
    await page.waitForLoadState('load');
    const before = await formSnapshot(page);
    const tabId = await tabIdFor(ext, PAGES[c.key]!);
    await page.waitForTimeout(500);
    await expectUntouched(ext, page, tabId); // nothing until the click

    const popup = await openPopup(ext, tabId);
    await expect(popup.locator('#best')).toContainText(`${c.card} ••${c.last4}`);
    if (first) {
      await expect(popup.locator('#point')).toHaveText('Point to my card on this page');
      await clickPoint(popup);
      first = false;
    } // later clicks on the icon outline without the button
    const st = await waitForHighlight(ext, tabId);
    expect(st.highlight, c.key).toMatchObject({ shown: true, label: c.label, count: 1 });
    expect(st.saved, c.key).toBe(c.saved);
    if (c.saved === 'runnerUp') await expect(popup.locator('#saved')).toContainText("isn't saved on this site; Chase Freedom Unlimited ••0003");
    else await expect(popup.locator('#saved')).toContainText(`Outlined on the page: your saved ${c.card} ••${c.last4}`);
    await expect(popup.locator('#point')).toHaveText('Look for my card again');
    await expectOutlined(page, c.row);
    const shots = process.env.BCP_SHOTS; // optional: save screenshots of the outline for a human to look at
    if (shots) await page.waitForTimeout(500).then(() => page.screenshot({ path: join(shots, `${c.key}.png`) }));
    await page.mouse.wheel(0, 120);
    await page.waitForTimeout(150);
    await expectOutlined(page, c.row);

    // Pressing it again reuses the injected script: still one outline.
    await popup.locator('#point').click();
    await expect(popup.locator('#saved')).toContainText(c.saved === 'best' ? 'Outlined' : "isn't saved");
    expect((await pageState(ext, tabId))?.highlight.count).toBe(1);
    await popup.close();

    const after = await formSnapshot(page);
    expect(after, `${c.key}: form state`).toEqual(before);
    expect((after as { events: string[] }).events, `${c.key}: events`).toEqual([]);
    await page.close();
  }
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('saved cards: a 5-digit Amex ending matches a page that prints only the last 4', async () => {
  const ext = await launch(newProfile());
  await setLast4(ext, { ...FAKE_LAST4, 'amex-gold': '10001' });
  const page = await ext.ctx.newPage();
  await page.goto(PAGES.doordashSaved!); // shows "x0001"
  const tabId = await tabIdFor(ext, PAGES.doordashSaved!);
  const popup = await openPopup(ext, tabId);
  await expect(popup.locator('#best')).toContainText('Amex Gold ••10001');
  await clickPoint(popup);
  const st = await waitForHighlight(ext, tabId);
  expect(st.highlight).toMatchObject({ shown: true, label: 'Best card' });
  await expectOutlined(page, '#row-amex');
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('saved cards: last four live outside cardsFile and leave exports unless opted in', async () => {
  const ext = await launch(newProfile());
  const options = await openOptions(ext);
  options.on('dialog', (d) => void d.accept());

  await editCard(options, 'amex-gold');
  await options.locator('[data-testid="last4-amex-gold"]').fill('12');
  await options.locator('[data-testid="save-card"]').click();
  await expect(options.locator('#editorErrors')).toContainText('4 or 5 digits');
  await expect(options.locator('[data-testid="last4-amex-gold"]')).toHaveValue('');
  expect(await storage(ext, 'last4')).toBeUndefined();

  await options.locator('[data-testid="last4-amex-gold"]').fill('0001');
  await options.locator('[data-testid="save-card"]').click();
  await expect(options.locator('#status')).toContainText('Saved');
  await expect(options.locator('[data-testid="ending-amex-gold"]')).toHaveText(' ••0001');
  expect(await storage(ext, 'last4')).toEqual({ 'amex-gold': '0001' });
  expect(JSON.stringify(await storage(ext, 'cardsFile'))).not.toContain('last4');

  const exportText = async () => {
    const [download] = await Promise.all([options.waitForEvent('download'), options.locator('#export').click()]);
    return { text: readFileSync(await download.path(), 'utf8'), path: await download.path() };
  };
  const plain = await exportText();
  expect(plain.text).not.toContain('last4');
  expect(plain.text).not.toContain('0001');
  await expect(options.locator('#status')).toContainText('no last four digits');

  await options.locator('#exportLast4').check();
  const withDigits = await exportText();
  expect(JSON.parse(withDigits.text).cards.find((c: { id: string }) => c.id === 'amex-gold').last4).toBe('0001');

  // Importing that file puts the digits back in their own key, not in cardsFile.
  await setLast4(ext, {});
  await options.locator('#import').setInputFiles(withDigits.path);
  await expect(options.locator('#status')).toContainText('Imported 6 cards');
  expect(await storage(ext, 'last4')).toEqual({ 'amex-gold': '0001' });
  expect(JSON.stringify(await storage(ext, 'cardsFile'))).not.toContain('last4');
  await expect(options.locator('[data-testid="ending-amex-gold"]')).toHaveText(' ••0001');

  // Five digits (Amex prints a 5-digit ending on its own site) are accepted too.
  await editCard(options, 'amex-blue-cash-everyday');
  await options.locator('[data-testid="last4-amex-blue-cash-everyday"]').fill('10006');
  await options.locator('[data-testid="save-card"]').click();
  await expect(options.locator('#status')).toContainText('Saved');
  expect(await storage(ext, 'last4')).toEqual({ 'amex-gold': '0001', 'amex-blue-cash-everyday': '10006' });

  // Clear all data wipes them.
  await options.locator('#clear').click();
  await expect(options.locator('#status')).toContainText('last four digits cleared');
  expect(await storage(ext, 'last4')).toBeUndefined();
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

// ---------------------------------------------------------------------------
// My cards and the catalog (PRD 6). Fake digits only.

test('catalog: a fresh install is empty; the popup links to Add; add from the keyboard, then "Just got this card?"', async () => {
  const ext = await launch(newProfile(), { cards: 'none' });
  expect(await storage(ext, 'cardsFile')).toMatchObject({ cards: [], pointValuesCents: { cash: 1 } }); // an empty file, so an update keeps it empty
  const page = await ext.ctx.newPage();
  await page.goto(PAGES.united!);
  const tabId = await tabIdFor(ext, PAGES.united!);
  const popup = await ext.ctx.newPage();
  await popup.goto(`chrome-extension://${ext.id}/popup/index.html?tab=${tabId}`);
  await expect(popup.locator('#no-cards')).toHaveText('Add your cards to get answers.');
  const [options] = await Promise.all([ext.ctx.waitForEvent('page'), popup.locator('#add-cards').click()]);
  await options.waitForLoadState();
  await expect.poll(() => popup.isClosed()).toBe(true); // the popup gets out of the way
  expect(options.url()).toBe(`chrome-extension://${ext.id}/options/index.html#add`);

  // The dialog opens on the search box; arrows move and Enter adds.
  const search = options.locator('#catalogSearch');
  await expect(search).toBeFocused();
  await expect(search).toHaveAttribute('placeholder', 'Card, bank or nickname (CSP, Amex Plat)');
  await search.fill('sapphire res');
  await expect(options.locator('#catalogResults [role="option"]')).toHaveCount(1);
  await search.press('ArrowDown');
  await expect(options.locator('#opt-chase-sapphire-reserve')).toHaveAttribute('aria-selected', 'true');
  await expect(search).toHaveAttribute('aria-activedescendant', 'opt-chase-sapphire-reserve');
  await expect(options.locator('#catalogPreview [data-testid="card-facts"]')).toHaveText('Chase · Visa · $795 a year · No foreign fee');
  await expect(options.locator('#catalogPreview [data-testid="would-be-pick"]')).toHaveText('It would be your pick for everything until you add more cards.');
  await expect(options.locator('#catalogPreview [data-testid="issuer-link"]')).toHaveAttribute('target', '_blank');
  await search.press('Enter');

  // Saved at once, with Undo; then the optional questions. A pasted card number is refused, never cut down.
  await expect(options.locator('#justGotTitle')).toHaveText('Just got this card?');
  await expect(options.locator('#status')).toContainText('Added Chase Sapphire Reserve.');
  let file = (await storage(ext, 'cardsFile')) as { cards: { id: string; name: string }[]; pointValuesCents: Record<string, number> };
  expect(file.cards.map((c) => c.id)).toEqual(['chase-sapphire-reserve']);
  expect(file.pointValuesCents.chase_ur).toBeGreaterThan(0);
  await expect(options.locator('#justGotNickname')).toBeFocused();
  await options.locator('#justGotNickname').fill('Reserve');
  await options.locator('#justGotDigits').fill('4' + '1'.repeat(15)); // a well-known test number, built at runtime
  await options.locator('[data-testid="just-got-done"]').click();
  await expect(options.locator('.just-got [role="alert"]')).toContainText('more than 5 digits');
  await expect(options.locator('#justGotDigits')).toHaveValue('');
  expect((await storage(ext, 'last4')) ?? {}).toEqual({}); // no digits stored
  await options.locator('#justGotDigits').fill('1234');
  await options.locator('#justGotDigits').press('Escape'); // Esc finishes when the digits are fine
  await expect(options.locator('#catalog')).not.toBeVisible();
  file = (await storage(ext, 'cardsFile')) as typeof file;
  expect(file.cards[0]!.name).toBe('Reserve');
  expect(JSON.stringify(file)).not.toContain('1234');
  expect(await storage(ext, 'last4')).toEqual({ 'chase-sapphire-reserve': '1234' });
  await expect(options.locator('[data-testid="ending-chase-sapphire-reserve"]')).toHaveText(' ••1234');

  // The popup answers now.
  const again = await openPopup(ext, tabId);
  await expect(again.locator('#best')).toContainText('Reserve');
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('catalog: a question, the issuer filter chips, and Undo from "Just got this card?"', async () => {
  const ext = await launch(newProfile(), { cards: 'none' });
  const options = await openOptions(ext);
  await expect(options.locator('#noCards')).toBeVisible();
  await options.locator('#addCardEmpty').click();
  await options.locator('[data-filter="noAnnualFee"]').click();
  await expect(options.locator('[data-filter="noAnnualFee"]')).toHaveAttribute('aria-pressed', 'true');
  await expect(options.locator('#opt-chase-sapphire-reserve')).toHaveCount(0);
  await options.locator('#opt-bofa-customized-cash').click();
  const preview = options.locator('#catalogPreview');
  await expect(preview.locator('fieldset.question legend')).toContainText('3%');
  await preview.locator('[id$="choice-choice-dining"]').check();
  await preview.locator('#addToMyCards').click();
  const file = (await storage(ext, 'cardsFile')) as { cards: { catalogChoices?: Record<string, string[]>; rules: { category: string; rate: number }[] }[] };
  expect(file.cards[0]!.catalogChoices).toEqual({ choice: ['dining'] });
  expect(file.cards[0]!.rules).toContainEqual(expect.objectContaining({ category: 'restaurant', rate: 3 }));
  // A new rewards currency asks what it's worth.
  await expect(options.locator('.just-got legend').first()).toContainText('worth to you?');
  await options.locator('[data-testid="undo-add"]').click();
  await expect(options.locator('#justGotTitle')).toHaveCount(0);
  const after = (await storage(ext, 'cardsFile')) as { cards: unknown[]; pointValuesCents: Record<string, number> };
  expect(after.cards).toEqual([]);
  expect(after.pointValuesCents).toEqual({ cash: 1 });
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('catalog: Remove saves at once; Undo brings back the card, its last digits and cap switches', async () => {
  const ext = await launch(newProfile());
  const options = await openOptions(ext); // links the six cards to the catalog
  await ext.sw.evaluate(async () =>
    chrome.storage.local.set({ last4: { 'amex-gold': '0001' }, capState: { 'amex-gold': { restaurant: { reached: true } } } }),
  );
  await expect(options.locator('[data-testid="ending-amex-gold"]')).toHaveText(' ••0001');
  const before = { cardsFile: await storage(ext, 'cardsFile'), last4: await storage(ext, 'last4'), capState: await storage(ext, 'capState') };
  await options.locator('[data-testid="remove-amex-gold"]').click();
  await expect(options.locator('#status')).toContainText('Removed Amex Gold.');
  await expect(options.locator('li[data-card="amex-gold"]')).toHaveCount(0);
  expect(((await storage(ext, 'cardsFile')) as { cards: { id: string }[] }).cards.map((c) => c.id)).not.toContain('amex-gold');
  expect(await storage(ext, 'last4')).toEqual({});
  expect(await storage(ext, 'capState')).toEqual({});
  await options.locator('#undo').click();
  await expect(options.locator('li[data-card="amex-gold"]')).toHaveCount(1);
  expect({ cardsFile: await storage(ext, 'cardsFile'), last4: await storage(ext, 'last4'), capState: await storage(ext, 'capState') }).toEqual(before);
  await expect(options.locator('#cardList li.card-row').first()).toHaveAttribute('data-card', 'amex-gold');
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('catalog: an open editor with changes asks "Save or discard?" before Add, and a popup change never wipes it', async () => {
  const ext = await launch(newProfile());
  const options = await openOptions(ext);
  await editCard(options, 'amex-gold');
  await options.locator('[data-testid="name-amex-gold"]').fill('Gold, edited');
  // A change from the popup (a cap switch) redraws the page; the draft stays.
  await ext.sw.evaluate(async () => chrome.storage.local.set({ capState: { 'amex-gold': { restaurant: { reached: true } } } }));
  await expect(options.locator('#capall-amex-gold-restaurant')).toBeChecked();
  await expect(options.locator('[data-testid="name-amex-gold"]')).toHaveValue('Gold, edited');

  await options.locator('#addCard').click();
  await expect(options.locator('#unsavedText')).toHaveText('Save or discard your edits to Amex Gold?');
  await options.locator('#unsavedCancel').click();
  await expect(options.locator('#catalog')).not.toBeVisible();
  await expect(options.locator('[data-testid="name-amex-gold"]')).toHaveValue('Gold, edited');

  await options.locator('#addCard').click();
  await options.locator('#unsavedSave').click();
  await expect(options.locator('#catalog')).toBeVisible();
  await options.locator('#catalogClose').click();
  const file = (await storage(ext, 'cardsFile')) as { cards: { id: string; name: string; catalogEdited?: boolean }[] };
  const gold = file.cards.find((c) => c.id === 'amex-gold')!;
  expect(gold.name).toBe('Gold, edited');
  expect(gold.catalogEdited).toBeUndefined(); // a nickname is personal, not an edit
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('catalog: a card whose stored rules differ from the catalog waits for Review', async () => {
  const ext = await launch(newProfile(), { cards: 'none' });
  const older = structuredClone(FIXTURE_CARDS) as { cards: { id: string; rules: { category: string }[] }[] };
  const bce = older.cards.find((c) => c.id === 'amex-blue-cash-everyday')!;
  for (const r of bce.rules) if (r.category === 'gas') r.category = 'gas_ev';
  await ext.sw.evaluate(async (file) => chrome.storage.local.set({ cardsFile: file }), older);
  const options = await openOptions(ext);
  await expect(options.locator('[data-testid="tags-amex-blue-cash-everyday"]')).toContainText('Review');
  expect(await storage(ext, 'pendingReview')).toEqual(['amex-blue-cash-everyday']);
  await options.locator('#details-amex-blue-cash-everyday').click();
  const review = options.locator('#panel-amex-blue-cash-everyday [data-testid="review"]');
  await expect(review.locator('h3')).toHaveText('Your rules differ from the catalog');
  await review.locator('[data-testid="update-card"]').click();
  await expect(options.locator('#status')).toContainText('now uses the catalog');
  expect(await storage(ext, 'pendingReview')).toEqual([]);
  const file = (await storage(ext, 'cardsFile')) as { cards: { id: string; rules: { category: string }[] }[] };
  expect(file.cards.find((c) => c.id === 'amex-blue-cash-everyday')!.rules.map((r) => r.category)).toContain('gas');
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('catalog: one card at a time from the keyboard; a half-answered question says so; a point value typed before Add keeps the new currency', async () => {
  const ext = await launch(newProfile());
  const options = await openOptions(ext);
  await options.locator('[data-testid="pv-chase_ur"]').fill('1.6'); // not saved yet
  await options.locator('#addCard').click();
  const search = options.locator('#catalogSearch');
  await search.fill('U.S. Bank Cash+');
  await options.locator('#opt-usbank-cash-plus').click();
  await options.locator('#preview-usbank-cash-plus-choice-five-utilities').uncheck(); // one of two left
  await search.press('Enter');
  await expect(options.locator('#catalogStatus')).toHaveText('Finish the question about U.S. Bank Cash+ Visa Signature first, then press Enter again.');
  expect(((await storage(ext, 'cardsFile')) as { cards: unknown[] }).cards).toHaveLength(6);

  await search.fill('delta gold');
  await search.press('Enter');
  await expect(options.locator('#justGotTitle')).toBeVisible();
  await expect(options.locator('#catalogStatus')).toHaveText('Added Delta SkyMiles Gold American Express Card.'); // read out inside the dialog
  await expect(search).toBeDisabled();
  await search.dispatchEvent('keydown', { key: 'Enter' }); // a second Enter adds nothing
  const testNumber = '4' + '1'.repeat(15); // a well-known test number, built at runtime
  await options.locator('#justGotNickname').fill(testNumber);
  await options.locator('#justGotDigits').fill(testNumber);
  await options.locator('[data-testid="just-got-done"]').click();
  await expect(options.locator('.just-got [role="alert"]')).toContainText('That looks like a card number. Use a nickname such as "Gold"; card numbers are never stored.');
  await expect(options.locator('#justGotNickname')).toHaveValue(''); // both fields lose the number at once
  await expect(options.locator('#justGotDigits')).toHaveValue('');
  const ids = () => storage(ext, 'cardsFile').then((f) => (f as { cards: { catalogId?: string }[] }).cards.map((c) => c.catalogId));
  expect((await ids()).filter((id) => id === 'delta-gold')).toHaveLength(1);
  await options.locator('[data-testid="just-got-done"]').click();
  await expect(options.locator('#catalog')).not.toBeVisible();

  await expect(options.locator('[data-testid="pv-delta_skymiles"]')).toBeVisible();
  await expect(options.locator('[data-testid="pv-chase_ur"]')).toHaveValue('1.6');
  await options.locator('#savePoints').click();
  const values = ((await storage(ext, 'cardsFile')) as { pointValuesCents: Record<string, number> }).pointValuesCents;
  expect(values.chase_ur).toBe(1.6);
  expect(values.delta_skymiles).toBeGreaterThan(0);
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('catalog: the card a new one replaces turns off with Undo, and focus stays on the status line', async () => {
  const ext = await launch(newProfile());
  const options = await openOptions(ext);
  await options.locator('#addCard').click();
  await options.locator('#catalogSearch').fill('freedom flex');
  await options.locator('#catalogSearch').press('Enter');
  await options.locator('#justGotReplaces').selectOption('chase-freedom-unlimited');
  await options.locator('[data-testid="just-got-done"]').click();
  await expect(options.locator('#status')).toHaveText('Turned off Chase Freedom Unlimited. Undo'); // the iPhone's words
  const fu = () => storage(ext, 'cardsFile').then((f) => (f as { cards: { id: string; enabled?: boolean }[] }).cards.find((c) => c.id === 'chase-freedom-unlimited')!);
  expect((await fu()).enabled).toBe(false);
  await options.locator('#undo').click();
  await expect(options.locator('#status')).toHaveText('Undone.');
  await expect(options.locator('#status')).toBeFocused();
  await expect.poll(async () => (await fu()).enabled).toBeUndefined();
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('catalog: focus returns to Edit after Save or Cancel; an editor whose card is removed elsewhere closes with a message', async () => {
  const ext = await launch(newProfile());
  const options = await openOptions(ext);
  await editCard(options, 'amex-gold');
  await options.locator('[data-testid="name-amex-gold"]').fill('Gold');
  await options.locator('[data-testid="save-card"]').click();
  await expect(options.locator('#edit-amex-gold')).toBeFocused();
  await editCard(options, 'amex-gold');
  await options.locator('[data-testid="cancel-edit"]').click();
  await expect(options.locator('#edit-amex-gold')).toBeFocused();

  await editCard(options, 'amex-gold');
  await options.locator('[data-testid="name-amex-gold"]').fill('Gold, unsaved');
  await ext.sw.evaluate(async () => {
    const { cardsFile } = (await chrome.storage.local.get('cardsFile')) as { cardsFile: { cards: { id: string }[] } };
    await chrome.storage.local.set({ cardsFile: { ...cardsFile, cards: cardsFile.cards.filter((c) => c.id !== 'amex-gold') } });
  });
  await expect(options.locator('#status')).toHaveText('Gold was removed, so your unsaved edits to it were dropped.');
  await expect(options.locator('form[data-editor="amex-gold"]')).toHaveCount(0);
  await options.locator('#addCard').click();
  await expect(options.locator('#catalog')).toBeVisible(); // no "Save or discard?" for an editor nobody can see
  await expect(options.locator('#unsaved')).not.toBeVisible();
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});

test('popup: with every card turned off it says so and opens My cards, not the catalog', async () => {
  const ext = await launch(newProfile());
  await ext.sw.evaluate(async () => {
    const { cardsFile } = (await chrome.storage.local.get('cardsFile')) as { cardsFile: { cards: { enabled?: boolean }[] } };
    await chrome.storage.local.set({ cardsFile: { ...cardsFile, cards: cardsFile.cards.map((c) => ({ ...c, enabled: false })) } });
  });
  const page = await ext.ctx.newPage();
  await page.goto(PAGES.united!);
  const tabId = await tabIdFor(ext, PAGES.united!);
  const popup = await ext.ctx.newPage();
  await popup.goto(`chrome-extension://${ext.id}/popup/index.html?tab=${tabId}`);
  await expect(popup.locator('#no-cards')).toHaveText('All your cards are turned off. Turn one on to get answers.');
  await expect(popup.locator('#add-cards')).toHaveCount(0);
  const [options] = await Promise.all([ext.ctx.waitForEvent('page'), popup.locator('#open-cards').click()]);
  await options.waitForLoadState();
  expect(options.url()).toBe(`chrome-extension://${ext.id}/options/index.html`);
  await expect(options.locator('#catalog')).not.toBeVisible();
  assertNoExtensionNetwork(ext);
  await ext.ctx.close();
});
