// Options page: My cards (add from the catalog, edit, remove with Undo,
// review and update), point values, caps, per-site choices, import/export,
// remove all, clear, pause. Everything stays in chrome.storage.local.
import { capSwitches, capSwitchOn, dateText, earnSummary, hasUpdate, linkCatalog, setCapSwitch, type Card, type CardsFile, type Category } from '../engine';
import { cardArt } from '../shared/art';
import { BUNDLED_CATALOG } from '../shared/catalog';
import { h } from '../shared/dom';
import { exportCardsJson, importCardsJson } from '../shared/io';
import { cardsWithUpdates, needsReview, newCustomCard, setEnabled } from '../shared/mycards';
import { clearAllData, loadState, saveState, splitLast4, todayString, type StoredState } from '../shared/state';
import { ADD_CARDS_MESSAGE, capDomKey, capSwitchText, categoryInSentence, currencyLabel, parseNumberInput, PURCHASE_CATEGORY_OPTIONS } from '../shared/view';
import { catalogDialogOpen, initCatalogDialog, openCatalogDialog, renderCatalog } from './catalog-dialog';
import { walletOf, type Ctx, type StatusOptions } from './ctx';
import { cardPanel, removeWithUndo, type PanelState } from './details';
import { editorDirty, editorForm, openEditorState, saveEditor, type EditorState } from './editor';
import { cardFace } from './face';

const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;
const catalog = BUNDLED_CATALOG;

let state: StoredState;
/** The card whose details are open under its row. */
let openCardId: string | null = null;
const panelStates = new Map<string, PanelState>();
let editor: EditorState | null = null;
let editorEl: HTMLElement | null = null;
/** Point values being edited; null while they match what's saved. */
let pointDraft: Record<string, number> | null = null;
let statusTimer: ReturnType<typeof setTimeout> | undefined;

const ctx: Ctx = {
  get state() {
    return state;
  },
  set state(s: StoredState) {
    state = s;
  },
  catalog,
  today: () => todayString(),
  async saveWallet(w) {
    await saveState(w);
    state = { ...state, ...w };
    render();
  },
  status,
  render,
  settleEditor,
  openEditor: (card) => void openEditor(card),
  openCatalog: () => void openCatalog(),
};

// ---------- Status line, with Undo ----------

function status(message: string, opts: StatusOptions = {}): void {
  const el = $('status');
  clearTimeout(statusTimer);
  el.className = opts.error ? 'error' : '';
  el.replaceChildren(message);
  // A modal dialog makes the page behind it inert, so its status line isn't read out: repeat it inside.
  if (catalogDialogOpen()) $('catalogStatus').textContent = message;
  if (!opts.undo) return;
  const undo = opts.undo;
  const button = h('button', {
    type: 'button',
    class: 'link',
    id: 'undo',
    onclick: async () => {
      clearTimeout(statusTimer);
      el.replaceChildren('Undone.');
      // The button is gone: keep keyboard focus on the line that says what happened.
      el.focus();
      await undo();
    },
  }, 'Undo');
  el.append(' ', button);
  statusTimer = setTimeout(() => button.remove(), (opts.seconds ?? 10) * 1000);
}

// ---------- Card editor ----------

function panelState(id: string): PanelState {
  let st = panelStates.get(id);
  if (!st) panelStates.set(id, (st = { answers: {} }));
  return st;
}

function redrawEditor(): void {
  if (!editor) {
    editorEl = null;
    return render();
  }
  const id = editor.isNew ? null : editor.original.id;
  editorEl = editorForm(ctx, editor, redrawEditor, () => {
    const savedId = editor?.draft.id ?? id;
    editor = null;
    editorEl = null;
    render();
    // The form is gone: focus goes back to the card's Edit button, else Add a card.
    (document.getElementById(`edit-${savedId}`) ?? $('addCard')).focus();
  });
  render();
}

async function openEditor(card: Card | null): Promise<void> {
  if (!(await settleEditor())) return;
  editor = openEditorState(ctx, card ?? newCustomCard(state.cardsFile), card === null);
  openCardId = null;
  redrawEditor();
  $('edit-name')?.focus();
}

/** Asks the unsaved-edits dialog. */
function askUnsaved(name: string): Promise<'save' | 'discard' | 'cancel'> {
  const dialog = $<HTMLDialogElement>('unsaved');
  $('unsavedText').textContent = `Save or discard your edits to ${name}?`;
  return new Promise((resolve) => {
    const done = (answer: 'save' | 'discard' | 'cancel') => {
      dialog.onclose = null;
      dialog.close();
      resolve(answer);
    };
    $('unsavedSave').onclick = () => done('save');
    $('unsavedDiscard').onclick = () => done('discard');
    $('unsavedCancel').onclick = () => done('cancel');
    dialog.onclose = () => resolve('cancel'); // Esc
    dialog.showModal();
    $('unsavedSave').focus();
  });
}

async function settleEditor(): Promise<boolean> {
  if (!editor || !editorDirty(editor)) return true;
  const answer = await askUnsaved(editor.original.name || 'this card');
  if (answer === 'cancel') return false;
  if (answer === 'save' && !(await saveEditor(ctx, editor))) {
    status('Not saved: fix the errors listed in the editor.', { error: true });
    redrawEditor();
    return false;
  }
  editor = null;
  redrawEditor();
  return true;
}

async function openCatalog(): Promise<void> {
  if (!(await settleEditor())) return;
  openCatalogDialog();
}

// ---------- My cards ----------

function tags(card: Card): string[] {
  const out: string[] = [];
  if (hasUpdate(card, catalog)) out.push('Update');
  if (needsReview(state, card.id)) out.push('Review');
  else if (card.catalogEdited) out.push('Edited by you');
  if (!card.catalogId) out.push('Custom');
  if (card.enabled === false) out.push('Off');
  return out;
}

async function moveCard(index: number, by: -1 | 1): Promise<void> {
  const cards = [...state.cardsFile.cards];
  const [card] = cards.splice(index, 1);
  cards.splice(index + by, 0, card!);
  await ctx.saveWallet({ ...walletOf(state), cardsFile: { ...state.cardsFile, cards } });
  status(`Moved ${card!.name} ${by < 0 ? 'up' : 'down'}. Card order breaks the last tie.`);
}

function cardRow(card: Card, index: number, count: number): HTMLLIElement {
  const id = card.id;
  const open = openCardId === id;
  const last4 = state.last4[id];
  const rowTags = tags(card);
  const small = (label: string, attrs: Record<string, string | boolean | EventListener>) => h('button', { type: 'button', class: 'small', ...attrs }, label);
  const li = h(
    'li',
    { class: 'card-row', 'data-card': id },
    h(
      'div',
      { class: 'row-main' },
      cardFace(cardArt(card, catalog), 'small'),
      h(
        'div',
        { class: 'row-text' },
        h('strong', {}, card.name, last4 ? h('span', { class: 'muted', 'data-testid': `ending-${id}` }, ` ••${last4}`) : null),
        h('span', { class: 'muted small' }, earnSummary(card, todayString())),
        rowTags.length ? h('span', { class: 'tags', 'data-testid': `tags-${id}` }, rowTags.join(' · ')) : null,
        needsReview(state, id) && !open
          ? h(
              'span',
              { class: 'small' },
              'Your rules differ from the catalog. ',
              h('button', { type: 'button', class: 'link', 'data-testid': `review-${id}`, onclick: () => ((openCardId = id), render()) }, 'Review them'),
            )
          : null,
      ),
      h(
        'div',
        { class: 'row-actions' },
        small(open ? 'Hide details' : 'Details', {
          id: `details-${id}`,
          'aria-expanded': String(open),
          'aria-controls': `panel-${id}`,
          onclick: () => {
            openCardId = open ? null : id;
            render();
          },
        }),
        small('Edit', { id: `edit-${id}`, 'data-testid': `edit-${id}`, onclick: () => void openEditor(card) }),
        small(card.enabled === false ? 'Turn on' : 'Turn off', {
          id: `toggle-${id}`,
          'data-testid': `toggle-${id}`,
          onclick: async () => {
            const on = card.enabled === false;
            await ctx.saveWallet(setEnabled(walletOf(state), id, on));
            status(on ? `${card.name} turned on.` : `${card.name} turned off: it won't be picked.`);
          },
        }),
        small('Remove', {
          id: `remove-${id}`,
          'data-testid': `remove-${id}`,
          class: 'small danger',
          onclick: async () => {
            if (!(await settleEditor())) return;
            if (editor && !editor.isNew && editor.original.id === id) editor = null;
            await removeWithUndo(ctx, [id], `Removed ${card.name}.`);
            $('addCard').focus();
          },
        }),
        small('↑', { 'aria-label': `Move ${card.name} up`, disabled: index === 0, onclick: () => void moveCard(index, -1) }),
        small('↓', { 'aria-label': `Move ${card.name} down`, disabled: index === count - 1, onclick: () => void moveCard(index, 1) }),
      ),
    ),
  );
  if (editor && !editor.isNew && editor.original.id === id && editorEl) li.append(editorEl);
  else if (open) {
    const panel = cardPanel(ctx, { kind: 'mine', cardId: id }, panelState(id), {
      redraw: () => render(),
      onRemoved: () => {
        openCardId = null;
        $('addCard').focus();
      },
    });
    panel.id = `panel-${id}`;
    li.append(panel);
  }
  return li;
}

function renderCards(): void {
  const cards = state.cardsFile.cards;
  if (editor && !editor.isNew && !cards.some((c) => c.id === editor!.original.id)) {
    // Removed meanwhile (another tab, the popup, or Undo of its Add): its row is gone, so the editor can't stay.
    if (editorDirty(editor)) status(`${editor.original.name} was removed, so your unsaved edits to it were dropped.`, { error: true });
    editor = null;
    editorEl = null;
  }
  if (openCardId && !cards.some((c) => c.id === openCardId)) openCardId = null;
  const updates = cardsWithUpdates(state.cardsFile, catalog).length;
  $('updatesNote').textContent = updates ? (updates === 1 ? '1 card has new rules.' : `${updates} cards have new rules.`) : '';
  $('noCards').hidden = cards.length > 0;
  $('newCardEditor').replaceChildren(...(editor?.isNew && editorEl ? [editorEl] : []));
  $('cardList').replaceChildren(...cards.map((c, i) => cardRow(c, i, cards.length)));
  $('removeAll').toggleAttribute('disabled', cards.length === 0);
}

// ---------- General ----------

function renderGeneral(): void {
  const paused = $<HTMLInputElement>('paused');
  const cash = $<HTMLInputElement>('preferCash');
  paused.checked = state.settings.paused;
  cash.checked = state.settings.preferCashOnTie;
  paused.onchange = async () => {
    await chrome.runtime.sendMessage({ type: 'setSettings', patch: { paused: paused.checked } });
    status(paused.checked ? 'Paused: no badge and no outline.' : 'Resumed.');
  };
  cash.onchange = async () => {
    await chrome.runtime.sendMessage({ type: 'setSettings', patch: { preferCashOnTie: cash.checked } });
    status('Tie preference saved.');
  };
}

// ---------- Point values (their own Save) ----------

/**
 * The saved point values with unsaved edits on top. The draft holds only the
 * values typed, so a currency added meanwhile (a new card) is shown and kept.
 */
function pointValuesShown(): Record<string, number> {
  return Object.fromEntries(Object.entries(state.cardsFile.pointValuesCents).map(([c, v]) => [c, pointDraft && c in pointDraft ? pointDraft[c]! : v]));
}

function renderPoints(): void {
  const values = pointValuesShown();
  $('pointValues').replaceChildren(
    ...Object.entries(values).map(([currency, value]) => {
      const input = h('input', {
        type: 'number',
        step: '0.05',
        min: '0',
        id: `pv-${currency}`,
        value: Number.isFinite(value) ? String(value) : '',
        'data-testid': `pv-${currency}`,
        oninput: () => {
          pointDraft = { ...pointDraft, [currency]: parseNumberInput(input.value) };
          $('pointButtons').hidden = false;
        },
      });
      return h('label', {}, h('span', {}, currencyLabel(currency, catalog)), input, h('span', { class: 'muted small' }, '¢'));
    }),
  );
  $('pointButtons').hidden = pointDraft === null;
}

async function savePoints(): Promise<void> {
  if (!pointDraft) return;
  const values = pointValuesShown();
  const bad = Object.entries(values).filter(([, v]) => !Number.isFinite(v) || v < 0);
  $('pointErrors').replaceChildren(...bad.map(([c]) => h('li', {}, `${currencyLabel(c, catalog)}: enter a value of 0 or more.`)));
  if (bad.length) return status('Point values not saved: fix the errors listed.', { error: true });
  const cardsFile: CardsFile = { ...state.cardsFile, pointValuesCents: values, updated: todayString() };
  pointDraft = null;
  await ctx.saveWallet({ ...walletOf(state), cardsFile });
  status('Point values saved. Every pick uses them.');
}

// ---------- Caps ----------

function renderCaps(): void {
  const rows: HTMLElement[] = [];
  for (const card of state.cardsFile.cards) {
    for (const sw of capSwitches(card, todayString())) {
      const text = capSwitchText(card, sw, true);
      const entry = state.capState[card.id]?.[sw.key] ?? {};
      const update = async (patch: { reached?: boolean; usedUsd?: number | null }, message: string) => {
        const capState = setCapSwitch(state.capState, sw, patch, todayString());
        await saveState({ capState });
        state = { ...state, capState };
        status(message);
        render();
      };
      const reached = h('input', {
        type: 'checkbox',
        id: `capall-${card.id}-${capDomKey(sw)}`,
        checked: capSwitchOn(state.capState, sw),
        onchange: () => void update({ reached: reached.checked }, reached.checked ? 'Cap marked reached: its bonus stops counting.' : 'Cap cleared.'),
      });
      const used = h('input', {
        type: 'number',
        min: '0',
        step: '100',
        id: `capused-${card.id}-${capDomKey(sw)}`,
        'aria-label': `${text.title}: spent so far ($)`,
        placeholder: 'spent so far',
        value: entry.usedUsd !== undefined ? String(entry.usedUsd) : '',
        onchange: () => {
          const v = parseNumberInput(used.value);
          void update({ usedUsd: Number.isFinite(v) && v >= 0 ? v : null }, 'Spending so far saved.');
        },
      });
      rows.push(h('div', { class: 'cap-row' }, h('label', { class: 'top' }, reached, h('span', {}, `${text.title} cap reached`, h('span', { class: 'muted small block' }, text.detail))), used));
    }
  }
  $('capList').replaceChildren(...(rows.length ? rows : [h('p', { class: 'muted' }, 'No capped rules.')]));
}

// ---------- Per-site choices ----------

function categorySelect(value: Category, onChange: (c: Category) => void): HTMLSelectElement {
  const options = PURCHASE_CATEGORY_OPTIONS.some((c) => c.id === value) ? PURCHASE_CATEGORY_OPTIONS : [{ id: value, label: categoryInSentence(value) }, ...PURCHASE_CATEGORY_OPTIONS];
  const sel = h('select', { onchange: () => onChange(sel.value as Category) });
  for (const c of options) sel.append(h('option', { value: c.id, selected: c.id === value }, c.label));
  return sel;
}

function renderSites(): void {
  const box = $('siteList');
  const cats = Object.entries(state.siteCategories).sort(([a], [b]) => a.localeCompare(b));
  const foreign = Object.entries(state.siteForeign).sort(([a], [b]) => a.localeCompare(b));
  if (!cats.length && !foreign.length) {
    box.replaceChildren(h('p', { class: 'muted' }, 'No per-site choices yet. Pick a category in the toolbar popup to add one.'));
    return;
  }
  const remove = (fn: () => void) =>
    h('button', {
      type: 'button',
      class: 'small',
      onclick: async () => {
        fn();
        await saveState({ siteCategories: state.siteCategories, siteForeign: state.siteForeign });
        render();
        status('Removed.');
      },
    }, 'Remove');
  const body = h('tbody');
  for (const [domain, cat] of cats) {
    const sel = categorySelect(cat, async (c) => {
      state = { ...state, siteCategories: { ...state.siteCategories, [domain]: c } };
      await saveState({ siteCategories: state.siteCategories });
      status(`${domain} saved as ${categoryInSentence(c)}.`);
    });
    body.append(h('tr', { 'data-site': domain }, h('td', {}, domain), h('td', {}, sel), h('td', {}, remove(() => delete state.siteCategories[domain]))));
  }
  for (const [domain, value] of foreign) {
    body.append(h('tr', {}, h('td', {}, domain), h('td', {}, value ? 'Always foreign' : 'Never foreign'), h('td', {}, remove(() => delete state.siteForeign[domain]))));
  }
  box.replaceChildren(h('table', {}, h('thead', {}, h('tr', {}, h('th', {}, 'Site'), h('th', {}, 'Choice'), h('th', {}))), body));
}

// ---------- Import, export, remove all, clear ----------

function exportCards(): void {
  const withDigits = $<HTMLInputElement>('exportLast4').checked;
  const blob = new Blob([exportCardsJson(state.cardsFile, withDigits ? state.last4 : undefined)], { type: 'application/json' });
  const url = URL.createObjectURL(blob);
  const a = h('a', { href: url, download: 'cards.json' });
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
  status(withDigits ? 'Exported cards.json, including last four digits. Keep that file private.' : 'Exported cards.json (no last four digits).');
}

async function importCards(input: HTMLInputElement): Promise<void> {
  const file = input.files?.[0];
  if (!file) return;
  const result = importCardsJson(await file.text());
  input.value = '';
  if (!result.ok || !result.value) {
    $('importErrors').replaceChildren(...result.errors.map((e) => h('li', {}, e)));
    return status('Import failed: the file did not pass validation. Nothing changed.', { error: true });
  }
  $('importErrors').replaceChildren();
  // Digits in an imported file move to their own storage key, never into cardsFile.
  const split = splitLast4(result.value);
  const link = linkCatalog(split.cardsFile, catalog);
  const ids = new Set(link.file.cards.map((c) => c.id));
  const last4 = Object.fromEntries(Object.entries({ ...state.last4, ...split.last4 }).filter(([id]) => ids.has(id)));
  const pendingReview = link.linked.filter((l) => l.differs).map((l) => l.cardId);
  editor = null;
  editorEl = null;
  pointDraft = null;
  await ctx.saveWallet({ cardsFile: link.file, capState: state.capState, last4, pendingReview });
  const n = link.file.cards.length;
  status(`Imported ${n} card${n === 1 ? '' : 's'}.` + (pendingReview.length ? ` ${pendingReview.length} differ from the catalog: open each to review.` : ''));
}

function wireData(): void {
  $('export').onclick = exportCards;
  const input = $<HTMLInputElement>('import');
  input.onchange = () => void importCards(input);
  $('removeAll').onclick = async () => {
    if (!state.cardsFile.cards.length || !(await settleEditor())) return;
    if (!confirm('Remove all your cards? You can undo this for a few seconds.')) return;
    editor = null;
    editorEl = null;
    await removeWithUndo(ctx, state.cardsFile.cards.map((c) => c.id), 'Removed all your cards.');
  };
  $('clear').onclick = async () => {
    if (!confirm('Clear per-site choices, cap toggles, settings and saved last digits? Your cards are kept.')) return;
    await clearAllData(false);
    state = await loadState();
    render();
    status('All per-site data, settings and last four digits cleared.');
  };
  $('addCard').onclick = () => void openCatalog();
  $('addCardEmpty').onclick = () => void openCatalog();
  $('savePoints').onclick = () => void savePoints();
  $('discardPoints').onclick = () => {
    pointDraft = null;
    $('pointErrors').replaceChildren();
    render();
    status('Point value edits discarded.');
  };
  $('catalogDate').textContent = `Card catalog from ${dateText(catalog.updated)}.`;
}

// ---------- Drawing ----------

function render(): void {
  const focus = document.activeElement?.id;
  renderGeneral();
  renderCards();
  renderPoints();
  renderCaps();
  renderSites();
  if (catalogDialogOpen()) renderCatalog();
  if (focus && document.activeElement?.id !== focus) document.getElementById(focus)?.focus();
}

// Keep in step with changes from the popup or another options tab. An open
// editor keeps its draft, and point values being edited stay.
chrome.storage.onChanged.addListener((_changes, area) => {
  if (area !== 'local') return;
  void loadState().then((s) => {
    state = s;
    render();
  });
});

void (async () => {
  state = await loadState();
  $('noCardsText').textContent = ADD_CARDS_MESSAGE;
  initCatalogDialog(ctx);
  wireData();
  render();
  if (location.hash === '#add') {
    history.replaceState(null, '', location.pathname);
    openCatalogDialog();
  }
})();
