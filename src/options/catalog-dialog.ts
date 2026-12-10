// "Add a card" (PRD 6.2, 6.4, 6.5): a dialog with a search box, filter chips,
// results on the left and the preview on the right. Works from the keyboard:
// arrows move, Enter adds, Esc closes. After Add, the same dialog asks
// "Just got this card?" (nickname, last digits, a card it replaces, the value
// of a new rewards currency). The card is already saved, so Done always works.
import {
  aliasMatch,
  CATALOG_FILTERS,
  dateText,
  earnSummary,
  feeText,
  instantiate,
  searchCatalog,
  statusText,
  type CatalogEntry,
  type CatalogFilter,
} from '../engine';
import { cardArt, entryArt } from '../shared/art';
import { h } from '../shared/dom';
import { setEnabled, undoAdd, type AddedCard } from '../shared/mycards';
import { looksLikeCardNumber } from '../engine/validate';
import { checkLastDigitsInput, NICKNAME_CARD_NUMBER } from '../shared/state';
import { centsText, currencyLabel, parseNumberInput } from '../shared/view';
import { walletOf, type Ctx } from './ctx';
import { addEntry, cardPanel, removeWithUndo, type PanelState } from './details';
import { cardFace } from './face';
import { addChoice } from './questions';

const FILTER_LABELS: Record<CatalogFilter, string> = {
  noAnnualFee: 'No annual fee',
  noForeignFee: 'No foreign fee',
  cash: 'Cash back',
  travel: 'Travel',
  airline: 'Airline',
  hotel: 'Hotel',
};

const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;

interface JustGot {
  added: AddedCard;
  nickname: string;
  digits: string;
  replaces: string;
  removeOld: boolean;
  pointValues: Record<string, number>;
  problem: string | null;
}

let ctx: Ctx;
let query = '';
let filters: CatalogFilter[] = [];
let activeId: string | null = null;
/** Answers picked in each entry's preview while the dialog is open. */
let panels = new Map<string, PanelState>();
let justGot: JustGot | null = null;

function results(): CatalogEntry[] {
  return searchCatalog(ctx.catalog, query, filters);
}

function panelState(id: string): PanelState {
  let st = panels.get(id);
  if (!st) panels.set(id, (st = { answers: {} }));
  return st;
}

export function initCatalogDialog(c: Ctx): void {
  ctx = c;
  const dialog = $<HTMLDialogElement>('catalog');
  const search = $<HTMLInputElement>('catalogSearch');
  search.oninput = () => {
    if (justGot) return; // the box is disabled while "Just got this card?" is up
    query = search.value;
    activeId = null;
    renderCatalog();
  };
  search.onkeydown = (e) => onSearchKey(e);
  $('catalogClose').onclick = () => void close();
  $('createCustom').onclick = () => {
    dialog.close();
    ctx.openEditor(null);
  };
  // Esc: closes the search; after Add it finishes "Just got this card?" when the digits are fine.
  dialog.addEventListener('cancel', (e) => {
    if (!justGot) return;
    e.preventDefault();
    void finishJustGot();
  });
  dialog.addEventListener('close', () => {
    justGot = null;
    panels = new Map();
  });
  const chips = $('catalogFilters');
  chips.replaceChildren(
    ...CATALOG_FILTERS.map((f) =>
      h('button', {
        type: 'button',
        class: 'chip',
        'aria-pressed': 'false',
        'data-filter': f,
        onclick: (e: Event) => {
          filters = filters.includes(f) ? filters.filter((x) => x !== f) : [...filters, f];
          (e.currentTarget as HTMLElement).setAttribute('aria-pressed', String(filters.includes(f)));
          activeId = null;
          renderCatalog();
        },
      }, FILTER_LABELS[f]),
    ),
  );
}

export function openCatalogDialog(): void {
  const dialog = $<HTMLDialogElement>('catalog');
  query = '';
  filters = [];
  activeId = null;
  justGot = null;
  panels = new Map();
  $<HTMLInputElement>('catalogSearch').value = '';
  for (const chip of $('catalogFilters').querySelectorAll('[aria-pressed]')) chip.setAttribute('aria-pressed', 'false');
  $('catalogUpdated').textContent = `Card catalog from ${dateText(ctx.catalog.updated)}. Card terms change; your card agreement wins.`;
  $('catalogStatus').textContent = '';
  if (!dialog.open) dialog.showModal();
  renderCatalog();
  $('catalogSearch').focus();
}

export function catalogDialogOpen(): boolean {
  return $<HTMLDialogElement>('catalog').open;
}

async function close(): Promise<void> {
  if (justGot && !(await finishJustGot())) return;
  $<HTMLDialogElement>('catalog').close();
}

// ---------- Search and results ----------

function onSearchKey(e: KeyboardEvent): void {
  if (justGot) return; // one card at a time: finish "Just got this card?" first
  const list = results();
  if (!list.length) return;
  const i = list.findIndex((x) => x.catalogId === activeId);
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
    e.preventDefault();
    const next = e.key === 'ArrowDown' ? Math.min(i + 1, list.length - 1) : Math.max(i - 1, 0);
    activeId = list[next]!.catalogId;
    renderCatalog();
    $(`opt-${activeId}`)?.scrollIntoView({ block: 'nearest' });
  } else if (e.key === 'Enter') {
    e.preventDefault();
    const entry = list[Math.max(i, 0)]!;
    activeId = entry.catalogId;
    // The same card the Add button adds: a discontinued card's replacement.
    const st = panelState(entry.catalogId);
    const add = addChoice(entry, st.answers, ctx.catalog);
    if (!add.ready) {
      renderCatalog();
      ctx.status(`Finish the question about ${entry.card.name} first, then press Enter again.`, { error: true });
      return;
    }
    void addEntry(ctx, add.target, add.target === entry ? st : { answers: {} }, { onAdded });
  }
}

function resultRow(entry: CatalogEntry): HTMLElement {
  const held = ctx.state.cardsFile.cards.some((c) => c.catalogId === entry.catalogId);
  const alias = aliasMatch(entry, query);
  const status = statusText(entry, ctx.catalog);
  return h(
    'li',
    {
      role: 'option',
      id: `opt-${entry.catalogId}`,
      'aria-selected': String(entry.catalogId === activeId),
      'data-catalog': entry.catalogId,
      onclick: () => {
        activeId = entry.catalogId;
        renderCatalog();
      },
    },
    cardFace(entryArt(entry), 'small'),
    h(
      'span',
      { class: 'result-text' },
      h('strong', {}, entry.card.name),
      h('span', { class: 'muted small' }, `${entry.issuer} · ${feeText(entry)}`),
      h('span', { class: 'small' }, earnSummary(instantiate(entry), ctx.today())),
      alias ? h('span', { class: 'muted small' }, `Matches “${alias}”`) : null,
      status ? h('span', { class: 'warn-text small' }, status) : null,
    ),
    held ? h('span', { class: 'ok-text', 'aria-label': 'In My cards', title: 'In My cards' }, '✓') : null,
  );
}

/** Results grouped by issuer while browsing (PRD 6.2); a flat list while searching. */
function renderResults(list: CatalogEntry[]): void {
  const box = $('catalogResults');
  const search = $('catalogSearch');
  if (!list.length) {
    box.replaceChildren(h('li', { role: 'presentation', class: 'muted' }, 'No cards match. Try fewer words or filters.'));
    search.removeAttribute('aria-activedescendant');
    return;
  }
  if (query.trim()) {
    box.replaceChildren(...list.map(resultRow));
  } else {
    const groups = new Map<string, CatalogEntry[]>();
    for (const e of list) groups.set(e.issuer, [...(groups.get(e.issuer) ?? []), e]);
    box.replaceChildren(
      ...[...groups].map(([issuer, entries]) =>
        h('li', { role: 'presentation' }, h('ul', { role: 'group', 'aria-label': issuer }, h('li', { role: 'presentation', class: 'group-label' }, issuer), ...entries.map(resultRow))),
      ),
    );
  }
  if (activeId) search.setAttribute('aria-activedescendant', `opt-${activeId}`);
  else search.removeAttribute('aria-activedescendant');
}

/** Redraws the results and the right-hand pane, keeping focus where it was. */
export function renderCatalog(focusId?: string): void {
  if (!catalogDialogOpen()) return;
  const keep = focusId ?? document.activeElement?.id;
  const pane = $('catalogPreview');
  $<HTMLInputElement>('catalogSearch').disabled = justGot !== null;
  if (justGot) {
    pane.replaceChildren(justGotPanel(justGot));
  } else {
    const list = results();
    if (activeId && !list.some((e) => e.catalogId === activeId)) activeId = null;
    renderResults(list);
    const entry = list.find((e) => e.catalogId === activeId);
    pane.replaceChildren(
      entry
        ? cardPanel(ctx, { kind: 'catalog', entry }, panelState(entry.catalogId), { redraw: (f) => renderCatalog(f), onAdded })
        : h('p', { class: 'muted' }, 'Pick a card to see what it earns and where it would be your pick. Arrow keys move; Enter adds.'),
    );
  }
  if (keep && document.getElementById(keep) && document.activeElement?.id !== keep) document.getElementById(keep)!.focus();
}

// ---------- Just got this card? ----------

function onAdded(added: AddedCard): void {
  ctx.status(`Added ${added.card.name}.`, { undo: () => ctx.saveWallet(undoAdd(walletOf(ctx.state), added)), seconds: 8 });
  const pointValues: Record<string, number> = {};
  for (const c of promptedCurrencies(added)) pointValues[c] = ctx.state.cardsFile.pointValuesCents[c] ?? ctx.catalog.currencies[c]?.defaultCents ?? 1;
  justGot = { added, nickname: added.card.name, digits: '', replaces: '', removeOld: false, pointValues, problem: null };
  renderCatalog('justGotNickname');
}

/** New currencies worth asking about: everything but plain cash back. */
function promptedCurrencies(added: AddedCard): string[] {
  return added.addedCurrencies.filter((c) => c !== 'cash' || ctx.catalog.currencies[c]?.tiers !== undefined);
}

function pointValueField(jg: JustGot, currency: string): HTMLElement {
  const info = ctx.catalog.currencies[currency];
  const label = info?.label ?? currencyLabel(currency, ctx.catalog);
  const used = centsText(info?.defaultCents ?? 1);
  const set = h('fieldset', { class: 'question' }, h('legend', {}, `What's ${label} worth to you?`));
  if (info?.tiers) {
    for (const t of info.tiers) {
      const radio = h('input', {
        type: 'radio',
        name: `tier-${currency}`,
        checked: jg.pointValues[currency] === t.cents,
        onchange: () => (jg.pointValues[currency] = t.cents),
      });
      set.append(h('label', {}, radio, `${t.label}, ${centsText(t.cents)}¢`));
    }
  } else {
    const input = h('input', {
      type: 'number',
      min: '0',
      step: '0.05',
      value: String(jg.pointValues[currency]),
      'data-testid': `pv-new-${currency}`,
      oninput: () => (jg.pointValues[currency] = parseNumberInput(input.value)),
    });
    set.append(h('label', {}, 'Cents each', input));
  }
  const why = info?.estimate ? `We used ${used}¢ each (estimate).` : `We used ${used}¢ each, the issuer's cash value.`;
  set.append(h('p', { class: 'muted small' }, [why, info?.note].filter(Boolean).join(' ') + ' This value drives every pick; change it any time under Point values.'));
  return set;
}

function justGotPanel(jg: JustGot): HTMLElement {
  const card = ctx.state.cardsFile.cards.find((c) => c.id === jg.added.card.id);
  if (!card) return h('p', { class: 'muted' }, 'The card was removed.');
  const others = ctx.state.cardsFile.cards.filter((c) => c.id !== card.id);
  const nickname = h('input', { type: 'text', id: 'justGotNickname', value: jg.nickname, oninput: () => (jg.nickname = nickname.value) });
  const digits = h('input', {
    type: 'text',
    id: 'justGotDigits',
    value: jg.digits,
    inputmode: 'numeric',
    autocomplete: 'off',
    'aria-describedby': 'justGotDigitsHint',
    oninput: () => (jg.digits = digits.value),
  });
  const replaces = h('select', {
    id: 'justGotReplaces',
    onchange: () => {
      jg.replaces = replaces.value;
      renderCatalog(replaces.id);
    },
  }, h('option', { value: '', selected: jg.replaces === '' }, 'No'), ...others.map((c) => h('option', { value: c.id, selected: c.id === jg.replaces }, c.name)));
  const oldChoice = (remove: boolean, label: string) =>
    h('label', {}, h('input', { type: 'radio', name: 'justGotOld', checked: jg.removeOld === remove, onchange: () => (jg.removeOld = remove) }), label);
  return h(
    'form',
    { class: 'just-got', 'aria-labelledby': 'justGotTitle', onsubmit: (e: Event) => { e.preventDefault(); void finishJustGot(); } },
    h('h3', { id: 'justGotTitle' }, 'Just got this card?'),
    cardFace(cardArt(card, ctx.catalog), 'full'),
    h('p', { class: 'row' }, 'Added to My cards.', h('button', { type: 'button', 'data-testid': 'undo-add', onclick: () => void undoJustGot() }, 'Undo')),
    ...promptedCurrencies(jg.added).map((c) => pointValueField(jg, c)),
    h('fieldset', { class: 'question' }, h('legend', {}, 'Your card'),
      h('label', { class: 'field' }, h('span', {}, 'Nickname'), nickname),
      h('label', { class: 'field' }, h('span', {}, 'Last 4 or 5 digits (optional)'), digits),
      h('p', { class: 'muted small', id: 'justGotDigitsHint' }, 'Only the last digits are stored, in this browser, never the card number.'),
      jg.problem ? h('p', { class: 'errors', role: 'alert' }, jg.problem) : null,
    ),
    others.length
      ? h('fieldset', { class: 'question' }, h('legend', {}, 'Does this replace one of your cards?'),
        h('label', { class: 'field' }, h('span', {}, 'Replaces'), replaces),
        jg.replaces ? h('div', { class: 'row' }, oldChoice(false, 'Turn it off'), oldChoice(true, 'Remove it')) : null,
        h('p', { class: 'muted small' }, 'For a product change, such as Freedom to Freedom Flex. You can undo it.'))
      : null,
    h('div', { class: 'row' }, h('button', { type: 'submit', class: 'primary', 'data-testid': 'just-got-done' }, 'Done')),
  );
}

async function undoJustGot(): Promise<void> {
  if (!justGot) return;
  const added = justGot.added;
  justGot = null;
  await ctx.saveWallet(undoAdd(walletOf(ctx.state), added));
  ctx.status(`${added.card.name} wasn't added.`);
  renderCatalog('catalogSearch');
}

/** Saves the answers and closes. False when the last digits must be fixed first. */
async function finishJustGot(): Promise<boolean> {
  const jg = justGot;
  if (!jg) return true;
  // Both fields are checked at once, so a pasted card number leaves every field it is in.
  const check = checkLastDigitsInput(jg.digits);
  const badName = looksLikeCardNumber(jg.nickname);
  if (check.error || badName) {
    if (badName) jg.nickname = '';
    if (check.error) jg.digits = '';
    jg.problem = [badName ? NICKNAME_CARD_NUMBER : '', check.error ?? ''].filter(Boolean).join(' ');
    renderCatalog(badName ? 'justGotNickname' : 'justGotDigits');
    return false;
  }
  const id = jg.added.card.id;
  let w = walletOf(ctx.state);
  if (!w.cardsFile.cards.some((c) => c.id === id)) {
    // Undone from the status line meanwhile: nothing left to save.
    justGot = null;
    $<HTMLDialogElement>('catalog').close();
    return true;
  }
  const name = jg.nickname.trim();
  const pointValuesCents = { ...w.cardsFile.pointValuesCents };
  for (const [c, v] of Object.entries(jg.pointValues)) if (Number.isFinite(v) && v >= 0) pointValuesCents[c] = v;
  const cards = w.cardsFile.cards.map((c) => (c.id === id && name ? { ...c, name } : c));
  const last4 = { ...w.last4 };
  if (check.digits) last4[id] = check.digits;
  w = { ...w, cardsFile: { ...w.cardsFile, cards, pointValuesCents }, last4 };
  const old = jg.replaces ? w.cardsFile.cards.find((c) => c.id === jg.replaces) : undefined;
  const turnOff = old && !jg.removeOld && old.enabled !== false;
  if (turnOff) w = setEnabled(w, old.id, false);
  justGot = null;
  await ctx.saveWallet(w);
  $<HTMLDialogElement>('catalog').close();
  if (old && jg.removeOld) await removeWithUndo(ctx, [old.id], `Removed ${old.name}.`);
  else if (turnOff) {
    // Same words as the iPhone; Undo turns the old card back on.
    ctx.status(`Turned off ${old.name}.`, {
      undo: () => ctx.saveWallet(setEnabled(walletOf(ctx.state), old.id, true)),
    });
  }
  return true;
}
