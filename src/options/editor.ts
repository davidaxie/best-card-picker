// The per-card editor (PRD 6.1, 6.7), with its own Save and Cancel. Edits
// stay in a draft until Save, so Add, Remove and changes from the popup never
// wipe them. Same fields as CardEditor.swift; the card id is never edited.
import { NETWORKS, datesText, isCashCurrency, networkName, validateCardsFile } from '../engine';
import type { Card, CapPeriod, Category, PerkPreference, Rule } from '../engine';
import { h } from '../shared/dom';
import { saveCard } from '../shared/mycards';
import { checkLastDigitsInput } from '../shared/state';
import { blankNumberErrors, CATEGORY_OPTIONS, currencyLabel, parseNumberInput } from '../shared/view';
import { walletOf, type Ctx } from './ctx';

export interface EditorState {
  /** The card as it was when the editor opened (a new custom card: its blank start). */
  original: Card;
  originalLast4: string;
  draft: Card;
  last4: string;
  isNew: boolean;
  errors: string[];
}

function clone<T>(x: T): T {
  return JSON.parse(JSON.stringify(x)) as T;
}

export function openEditorState(ctx: Ctx, card: Card, isNew: boolean): EditorState {
  const last4 = ctx.state.last4[card.id] ?? '';
  return { original: clone(card), originalLast4: last4, draft: clone(card), last4, isNew, errors: [] };
}

export function editorDirty(ed: EditorState): boolean {
  return JSON.stringify(ed.draft) !== JSON.stringify(ed.original) || ed.last4.trim() !== ed.originalLast4;
}

/** Checks and saves the draft. False (with ed.errors filled) when something must be fixed first. */
export async function saveEditor(ctx: Ctx, ed: EditorState): Promise<boolean> {
  // Checked on the draft: a JSON copy would turn a blank (NaN) into null.
  const errors = blankNumberErrors([ed.draft]);
  if (ed.draft.rules.some((r) => !Number.isFinite(r.rate) || (r.capUsdPerYear !== undefined && !Number.isFinite(r.capUsdPerYear)))) {
    errors.push('Every rate and cap must be a number.');
  }
  const digits = checkLastDigitsInput(ed.last4);
  if (digits.error) {
    errors.push(`${ed.draft.name || 'This card'}: ${digits.error}`);
    ed.last4 = ''; // a pasted card number leaves the page at once
  }
  const wallet = saveCard(walletOf(ctx.state), { ...clone(ed.draft), name: ed.draft.name.trim() }, digits.digits, ctx.catalog, ed.original);
  if (!errors.length) {
    const result = validateCardsFile({ ...wallet.cardsFile, updated: ctx.today() });
    errors.push(...result.errors);
  }
  ed.errors = errors;
  if (errors.length) return false;
  await ctx.saveWallet({ ...wallet, cardsFile: { ...wallet.cardsFile, updated: ctx.today() } });
  return true;
}

// ---------- Fields ----------

function field(label: string, input: HTMLElement, hint?: string): HTMLLabelElement {
  return h('label', { class: 'field' }, h('span', {}, label), input, hint ? h('span', { class: 'muted small' }, hint) : null);
}

function numberInput(value: number | undefined, set: (v: number | undefined) => void, attrs: Record<string, string> = {}): HTMLInputElement {
  const input = h('input', {
    type: 'number',
    value: value === undefined || Number.isNaN(value) ? '' : String(value),
    oninput: () => set(input.value.trim() === '' ? undefined : parseNumberInput(input.value)),
    ...attrs,
  });
  return input;
}

function categorySelect(value: Category, onChange: (c: Category) => void, attrs: Record<string, string> = {}): HTMLSelectElement {
  const sel = h('select', { onchange: () => onChange(sel.value as Category), ...attrs });
  for (const c of CATEGORY_OPTIONS) sel.append(h('option', { value: c.id, selected: c.id === value }, c.label));
  return sel;
}

const PERIODS: { id: CapPeriod; label: string }[] = [
  { id: 'year', label: 'Every year' },
  { id: 'quarter', label: 'Every quarter' },
  { id: 'month', label: 'Every month' },
];

function ruleRow(card: Card, rule: Rule, i: number, redraw: () => void): HTMLTableRowElement {
  const unit = isCashCurrency(card.currency) ? '%' : 'x';
  const period = h('select', {
    'aria-label': 'Cap resets',
    disabled: rule.capUsdPerYear === undefined,
    onchange: () => {
      if (period.value === 'year') delete rule.capPeriod;
      else rule.capPeriod = period.value as CapPeriod;
    },
  });
  for (const p of PERIODS) period.append(h('option', { value: p.id, selected: p.id === (rule.capPeriod ?? 'year') }, p.label));
  const dates = datesText(rule);
  const flag = (key: 'usOnly' | 'verify', label: string) => {
    const box = h('input', { type: 'checkbox', 'aria-label': label, checked: rule[key] === true, onchange: () => (box.checked ? (rule[key] = true) : delete rule[key]) });
    return box;
  };
  return h(
    'tr',
    {},
    h('td', {}, categorySelect(rule.category, (c) => (rule.category = c), { 'aria-label': 'Category' }), dates ? h('div', { class: 'muted small' }, `Applies ${dates}`) : null),
    h('td', {}, numberInput(rule.rate, (v) => (rule.rate = v ?? NaN), { step: '0.5', min: '0', 'aria-label': `Rate (${unit})`, 'data-testid': `rate-${card.id}-${rule.category}` })),
    h('td', {}, numberInput(rule.capUsdPerYear, (v) => {
      // Blank keeps the period and group while the amount is retyped; saveCard drops them if it is still blank.
      if (v === undefined) delete rule.capUsdPerYear;
      else rule.capUsdPerYear = v;
      period.disabled = v === undefined;
    }, { step: '500', min: '0', placeholder: 'none', 'aria-label': 'Cap ($, blank for none)' })),
    h('td', {}, period),
    h('td', {}, flag('usOnly', 'US only')),
    h('td', {}, flag('verify', 'Marked verify')),
    h('td', {}, h('button', { type: 'button', class: 'small', onclick: () => { card.rules.splice(i, 1); redraw(); } }, 'Remove')),
  );
}

function perkRow(card: Card, perk: PerkPreference, i: number, redraw: () => void): HTMLElement {
  const reason = h('input', { type: 'text', value: perk.reason, placeholder: 'Why (e.g. free checked bag)', 'aria-label': 'Why', oninput: () => (perk.reason = reason.value) });
  return h(
    'div',
    { class: 'row' },
    categorySelect(perk.category, (c) => (perk.category = c), { 'aria-label': 'Ranks first for' }),
    reason,
    h('button', {
      type: 'button',
      class: 'small',
      onclick: () => {
        card.preferredFor!.splice(i, 1);
        if (!card.preferredFor!.length) delete card.preferredFor;
        redraw();
      },
    }, 'Remove'),
  );
}

/** The editor form. `onClose` runs after Save or Cancel. */
export function editorForm(ctx: Ctx, ed: EditorState, redraw: () => void, onClose: () => void): HTMLElement {
  const card = ed.draft;
  const id = ed.original.id;
  const name = h('input', { type: 'text', id: 'edit-name', value: card.name, required: true, 'data-testid': `name-${id}`, oninput: () => (card.name = name.value) });
  const badge = h('input', {
    type: 'text',
    id: 'edit-badge',
    value: card.shortCode ?? '',
    maxlength: '4',
    oninput: () => (badge.value.trim() ? (card.shortCode = badge.value.trim().toUpperCase()) : delete card.shortCode),
  });
  // No maxlength: a pasted card number must be refused at Save, not cut to its first 5 digits.
  const last4 = h('input', { type: 'text', id: 'edit-last4', value: ed.last4, inputmode: 'numeric', autocomplete: 'off', 'data-testid': `last4-${id}`, oninput: () => (ed.last4 = last4.value) });
  const color = h('input', { type: 'color', id: 'edit-color', value: card.color ?? '#4A5568', oninput: () => (card.color = color.value.toUpperCase()) });
  const enabled = h('input', { type: 'checkbox', id: 'edit-enabled', checked: card.enabled !== false, onchange: () => (enabled.checked ? delete card.enabled : (card.enabled = false)) });
  const network = h('select', { id: 'edit-network', onchange: () => (card.network = network.value as Card['network']) });
  for (const n of NETWORKS) network.append(h('option', { value: n, selected: n === card.network }, networkName(n)));
  const currencies = [...new Set([...Object.keys(ctx.state.cardsFile.pointValuesCents), ...Object.keys(ctx.catalog.currencies), card.currency])];
  const currency = h('select', { id: 'edit-currency', onchange: () => { card.currency = currency.value; redraw(); } });
  for (const c of currencies) currency.append(h('option', { value: c, selected: c === card.currency }, currencyLabel(c, ctx.catalog)));
  const unit = isCashCurrency(card.currency) ? '%' : 'x';

  const rules = h('tbody');
  card.rules.forEach((r, i) => rules.append(ruleRow(card, r, i, redraw)));
  const save = h('button', {
    type: 'button',
    class: 'primary',
    'data-testid': 'save-card',
    onclick: async () => {
      if (await saveEditor(ctx, ed)) {
        ctx.status(ed.isNew ? `Added ${card.name.trim()}.` : `Saved ${card.name.trim()}. The next answer uses these rules.`);
        onClose();
      } else {
        ctx.status('Not saved: fix the errors listed in the editor.', { error: true });
        redraw();
      }
    },
  }, 'Save');
  const cancel = h('button', { type: 'button', 'data-testid': 'cancel-edit', onclick: onClose }, 'Cancel');

  return h(
    'form',
    { class: 'editor', 'data-editor': id, 'aria-label': ed.isNew ? 'New custom card' : `Edit ${ed.original.name}`, onsubmit: (e: Event) => e.preventDefault() },
    h('h3', {}, ed.isNew ? 'New custom card' : `Edit ${ed.original.name}`),
    h('fieldset', {}, h('legend', {}, 'Card'),
      h('div', { class: 'fields' },
        field('Nickname', name),
        field('Badge code (e.g. GOLD)', badge),
        field('Last 4 or 5 digits (optional)', last4, 'Stays in this browser. Never the full card number.'),
        field('Colour (custom cards)', color),
      ),
      h('label', {}, enabled, 'Use this card'),
    ),
    h('fieldset', {}, h('legend', {}, 'Earning'),
      h('div', { class: 'fields' },
        field('Network', network),
        field('Currency', currency),
        field(`Base rate (${unit})`, numberInput(card.baseRate, (v) => (card.baseRate = v ?? NaN), { step: '0.5', min: '0', id: 'edit-base', 'data-testid': `base-${id}` })),
        field('Foreign fee (%)', numberInput(card.foreignFeePct, (v) => (card.foreignFeePct = v ?? NaN), { step: '0.1', min: '0', id: 'edit-fee' })),
      ),
    ),
    h('fieldset', {}, h('legend', {}, 'Bonus rules'),
      card.rules.length
        ? h('table', {}, h('thead', {}, h('tr', {}, h('th', {}, 'Category'), h('th', {}, `Rate (${unit})`), h('th', {}, 'Cap ($)'), h('th', {}, 'Cap resets'), h('th', {}, 'US only'), h('th', {}, 'Verify'), h('th', {}))), rules)
        : h('p', { class: 'muted small' }, 'No bonus rules: everything earns the base rate.'),
      h('button', { type: 'button', class: 'small', onclick: () => { card.rules.push({ category: 'restaurant', rate: 2 }); redraw(); } }, 'Add rule'),
    ),
    h('fieldset', {}, h('legend', {}, 'Perk preference'),
      ...(card.preferredFor ?? []).map((p, i) => perkRow(card, p, i, redraw)),
      h('button', { type: 'button', class: 'small', onclick: () => { (card.preferredFor ??= []).push({ category: 'airline_direct', reason: '' }); redraw(); } }, 'Add perk preference'),
      h('p', { class: 'muted small' }, 'This card ranks first in these categories even if another card earns more points.'),
    ),
    card.note ? h('p', { class: 'muted small' }, card.note) : null,
    ed.errors.length ? h('ul', { class: 'errors', id: 'editorErrors', role: 'alert' }, ...ed.errors.map((e) => h('li', {}, e))) : null,
    h('div', { class: 'row' }, save, cancel),
  );
}
