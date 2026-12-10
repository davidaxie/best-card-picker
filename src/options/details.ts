// One card's details (PRD 6.3, 6.7, 6.8): a catalog entry's benefits before
// adding, or a card in My cards with Review, Update, quarters, caps, edit,
// turn off and remove. Same sections and words as CardDetailView.swift.
import {
  addTarget,
  capSwitches,
  capSwitchOn,
  changeLines,
  currentQuarters,
  dateText,
  earnLines,
  factsLine,
  findEntry,
  hasUpdate,
  instantiate,
  isStale,
  perkText,
  resolveChoices,
  setCapSwitch,
  sourceText,
  statusText,
  unconfirmedText,
  uniqueCardId,
  unscoredLines,
  wouldBePickFor,
  type Card,
  type CatalogEntry,
  type CatalogQuarter,
} from '../engine';
import { cardArt, entryArt } from '../shared/art';
import { h } from '../shared/dom';
import { addCard, applyCatalogTo, keepMineFor, needsReview, removeCards, restoreCards, setEnabled, setQuarter, type AddedCard } from '../shared/mycards';
import { saveState } from '../shared/state';
import { capDomKey, capSwitchText, centsText, currencyLabel, pickText } from '../shared/view';
import { engineOptions, walletOf, type Ctx } from './ctx';
import { cardFace } from './face';
import { completeAnswers, hasIncomplete, isComplete, questionFields, type Answers } from './questions';

export type Route = { kind: 'catalog'; entry: CatalogEntry } | { kind: 'mine'; cardId: string };

/** What the panel keeps between redraws: answers picked here, finished or not. */
export interface PanelState {
  answers: Answers;
}

export interface PanelHooks {
  /** Redraw this panel, then focus the element with this id. */
  redraw(focusId?: string): void;
  /** Catalog preview: called after Add. */
  onAdded?(added: AddedCard): void;
  /** A card in My cards: called after Remove. */
  onRemoved?(): void;
}

function section(title: string | null, ...children: (Node | string | null | false | undefined)[]): HTMLElement {
  return h('section', { class: 'detail' }, title ? h('h3', {}, title) : null, ...children);
}

function bullets(items: string[]): HTMLUListElement {
  return h('ul', { class: 'bullets' }, ...items.map((t) => h('li', {}, t)));
}

/** "Change category" is offered while the card has the catalog's rules; otherwise Update or Reset comes first. */
function changeable(ctx: Ctx, card: Card): boolean {
  return card.catalogEdited !== true && !hasUpdate(card, ctx.catalog) && !needsReview(ctx.state, card.id);
}

export function cardPanel(ctx: Ctx, route: Route, st: PanelState, hooks: PanelHooks): HTMLElement {
  const today = ctx.today();
  const file = ctx.state.cardsFile;
  const mine = route.kind === 'mine' ? file.cards.find((c) => c.id === route.cardId) : undefined;
  const entry = route.kind === 'catalog' ? route.entry : findEntry(ctx.catalog, mine?.catalogId);
  if (route.kind === 'mine' && !mine) return h('p', { class: 'muted' }, 'Card removed.');
  // Before Add the card gets the id it would have, so "would be your pick" counts it next to a copy already held.
  const card: Card = mine ?? { id: uniqueCardId(entry!.catalogId, file.cards.map((c) => c.id)), ...instantiate(entry!, completeAnswers(st.answers, entry!)) };
  const scope = mine ? `card-${mine.id}` : `preview-${entry!.catalogId}`;

  const panel = h('div', { class: 'panel', 'data-panel': mine ? mine.id : entry!.catalogId });
  panel.append(header(ctx, card, mine, entry, today));
  if (mine && entry) panel.append(...prompts(ctx, mine, entry, st, scope, hooks, today));
  if (!mine && entry && addTarget(entry, ctx.catalog) === entry) {
    panel.append(...questionFields(entry, {}, st.answers, scope, (c) => {
      st.answers = c.answers;
      hooks.redraw(document.activeElement?.id);
    }));
  }
  if (mine && entry && changeable(ctx, mine)) {
    panel.append(...questionFields(entry, mine.catalogChoices ?? {}, st.answers, scope, (c) => {
      st.answers = c.answers;
      if (!c.applied) return hooks.redraw(document.activeElement?.id);
      st.answers = {};
      const focus = document.activeElement?.id;
      void ctx.saveWallet(applyCatalogTo(walletOf(ctx.state), mine.id, ctx.catalog, c.applied)).then(() => {
        ctx.status(`Saved ${mine.name}.`);
        hooks.redraw(focus);
      });
    }));
  }
  if (entry && currentQuarters(entry, today).length) panel.append(quarters(ctx, mine, entry, today, hooks));
  panel.append(earnSection(ctx, card, today), pickSection(ctx, card, mine, today));
  if (entry) panel.append(...aboutSections(entry, card, today));
  if (mine) panel.append(yourCard(ctx, mine, entry, hooks));
  if (entry) panel.append(sourceSection(entry, today));
  if (!mine && entry) panel.append(addBar(ctx, entry, st, hooks));
  return panel;
}

// ---------- Header ----------

function header(ctx: Ctx, card: Card, mine: Card | undefined, entry: CatalogEntry | undefined, today: string): HTMLElement {
  const art = mine ? cardArt(mine, ctx.catalog) : entryArt(entry!);
  const status = entry ? statusText(entry, ctx.catalog) : null;
  const unconfirmed = unconfirmedText(entry?.verify);
  const held = !mine && entry && ctx.state.cardsFile.cards.some((c) => c.catalogId === entry.catalogId);
  return h(
    'header',
    { class: 'detail-head' },
    cardFace(art, 'full'),
    h('p', { class: 'facts', 'data-testid': 'card-facts' }, factsLine(card, entry, today)),
    status ? h('p', { class: 'warn-text' }, status) : null,
    unconfirmed ? h('p', { class: 'muted small' }, unconfirmed) : null,
    held ? h('p', { class: 'ok-text' }, '✓ In My cards. Adding it again makes a second copy.') : null,
  );
}

// ---------- Review and Update ----------

function prompts(ctx: Ctx, card: Card, entry: CatalogEntry, st: PanelState, scope: string, hooks: PanelHooks, today: string): HTMLElement[] {
  const review = needsReview(ctx.state, card.id);
  const update = hasUpdate(card, ctx.catalog);
  if (!review && !update) return [];
  const invalid = resolveChoices(entry, card.catalogChoices).invalid;
  const choices = completeAnswers({ ...card.catalogChoices, ...st.answers }, entry);
  const lines = changeLines(card, instantiate(entry, choices), ctx.catalog, entry, today);
  const apply = h('button', {
    type: 'button',
    class: 'primary',
    'data-testid': 'update-card',
    disabled: !invalid.every((id) => isComplete(st.answers[id], entry, id)),
    onclick: async () => {
      st.answers = {};
      await ctx.saveWallet(applyCatalogTo(walletOf(ctx.state), card.id, ctx.catalog, choices));
      ctx.status(review ? `${card.name} now uses the catalog's rules.` : `Updated ${card.name}.`);
    },
  }, review ? 'Use catalog rules' : 'Update card');
  const keep = h('button', {
    type: 'button',
    'data-testid': 'keep-mine',
    onclick: async () => {
      await ctx.saveWallet(keepMineFor(walletOf(ctx.state), card.id, ctx.catalog));
      ctx.status(`Kept your rules for ${card.name}.`);
    },
  }, 'Keep mine');
  const box = section(
    review ? 'Your rules differ from the catalog' : `New rules (${entry.issuer}, checked ${dateText(entry.source.checkedOn)})`,
    lines.length ? bullets(lines) : h('p', {}, "Only the card's details changed; it earns the same."),
    update && card.catalogEdited ? h('p', { class: 'warn-text' }, "You changed this card's rules. Updating replaces them with the catalog's.") : null,
    h('div', { class: 'row' }, apply, keep),
    review ? h('p', { class: 'muted small' }, "Card Picker can't tell whether you changed this card or the catalog has newer rules. Updates are never applied without asking.") : null,
  );
  box.classList.add('prompt');
  box.setAttribute('data-testid', review ? 'review' : 'update');
  const out = [box];
  if (invalid.length) {
    out.push(...questionFields(entry, card.catalogChoices ?? {}, st.answers, scope, (c) => {
      st.answers = c.answers;
      hooks.redraw(document.activeElement?.id);
    }, invalid));
  }
  return out;
}

// ---------- Quarters ----------

function quarterText(q: CatalogQuarter): HTMLElement {
  return h(
    'span',
    { class: 'quarter' },
    h('strong', {}, q.label),
    h('span', {}, q.text),
    q.activateBy ? h('span', { class: 'muted small' }, `Activate by ${dateText(q.activateBy)}`) : null,
  );
}

function quarters(ctx: Ctx, mine: Card | undefined, entry: CatalogEntry, today: string, hooks: PanelHooks): HTMLElement {
  const items = currentQuarters(entry, today).map((q) => {
    if (!mine) return h('div', {}, quarterText(q));
    const box = h('input', {
      type: 'checkbox',
      id: `quarter-${mine.id}-${q.id}`,
      checked: mine.catalogChoices?.quarters?.includes(q.id) === true,
      onchange: async () => {
        await ctx.saveWallet(setQuarter(walletOf(ctx.state), mine.id, q.id, box.checked, ctx.catalog));
        ctx.status(box.checked ? `${q.label} turned on.` : `${q.label} turned off.`);
        hooks.redraw(box.id);
      },
    });
    return h('label', { class: 'top' }, box, quarterText(q));
  });
  return section(
    'Rotating 5% categories',
    ...items,
    h('p', { class: 'muted small' }, mine
      ? 'Turn on each quarter you activated with the issuer. Card Picker counts the 5% only for those, and only in their dates.'
      : 'After adding, turn on each quarter you activate with the issuer. Card Picker counts the 5% only for those quarters.'),
  );
}

// ---------- Earning ----------

function earnSection(ctx: Ctx, card: Card, today: string): HTMLElement {
  const held = ctx.state.cardsFile.pointValuesCents[card.currency];
  const cents = held ?? ctx.catalog.currencies[card.currency]?.defaultCents ?? 1;
  const rows = earnLines(card, cents, today).map((line) =>
    h(
      'tr',
      {},
      h('th', { scope: 'row', class: 'rate' }, line.rateText),
      h(
        'td',
        {},
        line.label,
        line.detail ? h('div', { class: 'muted small' }, line.detail) : null,
        line.note ? h('div', { class: 'muted small' }, line.note) : null,
        line.verify ? h('div', { class: 'warn-text small' }, 'Not confirmed with the issuer') : null,
      ),
      h('td', { class: 'value' }, `~${centsText(line.centsPerDollar)}¢ / $1`),
    ),
  );
  return section(
    `Earns (${currencyLabel(card.currency, ctx.catalog)}, ${centsText(cents)}¢ each${held === undefined ? ', estimate' : ''})`,
    h('table', { class: 'earn' }, h('tbody', {}, ...rows)),
    ...(card.preferredFor ?? []).map((p) => h('p', {}, `★ ${perkText(p)}`)),
  );
}

function pickSection(ctx: Ctx, card: Card, mine: Card | undefined, today: string): HTMLElement {
  const file = ctx.state.cardsFile;
  const options = engineOptions(ctx.state);
  if (file.pointValuesCents[card.currency] === undefined) {
    // A currency you don't hold yet counts at the catalog default (the "estimate" above).
    options.pointValuesCents = { [card.currency]: ctx.catalog.currencies[card.currency]?.defaultCents ?? 1 };
  }
  const picks = wouldBePickFor(file, card, options, today);
  const others = file.cards.some((c) => c.id !== card.id && c.enabled !== false);
  return section(
    null,
    h('p', { 'data-testid': 'would-be-pick' }, pickText(picks, others, mine !== undefined, mine !== undefined && mine.enabled !== false)),
    h('p', { class: 'muted small' }, "US purchases, in store (online for online-only categories), today's rules and your point values."),
  );
}

function aboutSections(entry: CatalogEntry, card: Card, today: string): HTMLElement[] {
  const out: HTMLElement[] = [];
  const unscored = unscoredLines(entry, card.catalogChoices, today);
  if (unscored.length) out.push(section('Not counted by Card Picker', bullets(unscored)));
  if (entry.perks?.length) out.push(section('Perks', bullets(entry.perks)));
  return out;
}

// ---------- Your card ----------

function capRows(ctx: Ctx, card: Card): HTMLElement[] {
  return capSwitches(card, ctx.today()).map((sw) => {
    const text = capSwitchText(card, sw, false);
    const box = h('input', {
      type: 'checkbox',
      id: `cap-${card.id}-${capDomKey(sw)}`,
      checked: capSwitchOn(ctx.state.capState, sw),
      onchange: async () => {
        const capState = setCapSwitch(ctx.state.capState, sw, { reached: box.checked }, ctx.today());
        await saveState({ capState });
        ctx.state = { ...ctx.state, capState };
        ctx.status(box.checked ? 'Cap marked reached: its bonus stops counting.' : 'Cap cleared.');
        ctx.render();
      },
    });
    return h('label', { class: 'top' }, box, h('span', {}, `${text.title} cap reached`, h('span', { class: 'muted small block' }, text.detail)));
  });
}

/** Remove now, with Undo in the status line for 10 seconds (PRD 6.6). */
export async function removeWithUndo(ctx: Ctx, ids: string[], message: string): Promise<void> {
  const { wallet, removed } = removeCards(walletOf(ctx.state), ids);
  await ctx.saveWallet(wallet);
  ctx.status(message, { undo: () => ctx.saveWallet(restoreCards(walletOf(ctx.state), removed)) });
}

function yourCard(ctx: Ctx, card: Card, entry: CatalogEntry | undefined, hooks: PanelHooks): HTMLElement {
  const last4 = ctx.state.last4[card.id];
  const edited = card.catalogEdited === true && entry !== undefined;
  // With Review or Update showing, those buttons replace Reset.
  const offerReset = edited && !needsReview(ctx.state, card.id) && !hasUpdate(card, ctx.catalog);
  const on = card.enabled !== false;
  const use = h('input', {
    type: 'checkbox',
    id: `use-${card.id}`,
    checked: on,
    onchange: async () => {
      await ctx.saveWallet(setEnabled(walletOf(ctx.state), card.id, use.checked));
      ctx.status(use.checked ? `${card.name} turned on.` : `${card.name} turned off: it won't be picked.`);
      hooks.redraw(use.id);
    },
  });
  return section(
    'Your card',
    h('dl', { class: 'facts-list' },
      h('dt', {}, 'Nickname'), h('dd', {}, card.name),
      last4 ? h('dt', {}, 'Ending') : null, last4 ? h('dd', { 'data-testid': 'card-ending' }, `••${last4}`) : null,
      offerReset ? h('dt', {}, 'Rules') : null, offerReset ? h('dd', { 'data-testid': 'edited-by-you' }, 'Edited by you') : null,
    ),
    h('div', { class: 'row' },
      offerReset
        ? h('button', {
          type: 'button',
          'data-testid': 'reset-card',
          onclick: async () => {
            await ctx.saveWallet(applyCatalogTo(walletOf(ctx.state), card.id, ctx.catalog, card.catalogChoices));
            ctx.status(`${card.name} has the catalog's rules again.`);
          },
        }, 'Reset to catalog rules')
        : null,
      h('button', { type: 'button', 'data-testid': `edit-rules-${card.id}`, onclick: () => ctx.openEditor(card) }, 'Edit rules'),
    ),
    h('label', {}, use, 'Use this card'),
    ...capRows(ctx, card),
    h('div', { class: 'row' },
      h('button', {
        type: 'button',
        class: 'danger',
        'data-testid': `remove-card-${card.id}`,
        onclick: async () => {
          if (!(await ctx.settleEditor())) return;
          await removeWithUndo(ctx, [card.id], `Removed ${card.name}.`);
          hooks.onRemoved?.();
        },
      }, 'Remove from My cards'),
    ),
    edited ? h('p', { class: 'muted small' }, "Reset restores the catalog's rules and keeps your nickname and last digits.") : null,
  );
}

// ---------- Source ----------

function sourceSection(entry: CatalogEntry, today: string): HTMLElement {
  return section(
    null,
    isStale(entry, today) ? h('p', { class: 'warn-text', 'data-testid': 'stale-rules' }, '⏱ These rules may be out of date.') : null,
    h('p', { class: 'muted small' }, sourceText(entry)),
    // A plain link: opens a tab only when clicked. Nothing is fetched by the extension.
    h('a', { href: entry.source.url, target: '_blank', rel: 'noopener noreferrer', 'data-testid': 'issuer-link' }, 'Open issuer page ↗'),
  );
}

// ---------- Add ----------

function addBar(ctx: Ctx, entry: CatalogEntry, st: PanelState, hooks: PanelHooks): HTMLElement {
  const target = addTarget(entry, ctx.catalog);
  return h('div', { class: 'add-bar' }, h('button', {
    type: 'button',
    class: 'primary',
    id: 'addToMyCards',
    disabled: target === entry && hasIncomplete(st.answers, entry),
    onclick: () => void addEntry(ctx, target, target === entry ? st : { answers: {} }, hooks),
  }, target === entry ? 'Add to My cards' : `Add ${target.card.name} instead`));
}

/** Add with the answers picked so far (PRD 6.4): saved at once, with Undo. */
export async function addEntry(ctx: Ctx, entry: CatalogEntry, st: PanelState, hooks: Pick<PanelHooks, 'onAdded'>): Promise<void> {
  if (hasIncomplete(st.answers, entry)) return;
  const { wallet, added } = addCard(walletOf(ctx.state), entry, completeAnswers(st.answers, entry), ctx.catalog, ctx.today());
  st.answers = {};
  await ctx.saveWallet(wallet);
  hooks.onAdded?.(added);
}
