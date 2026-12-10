// A catalog entry's questions ("Which 3% category did you choose?", PRD 6.4)
// as radio buttons (pick one) or checkboxes (pick two or more). Same rules as
// optionSections in CardDetailView.swift.
import { addTarget, QUARTERS_KEY, resolveChoices, type CatalogEntry, type CatalogFile, type CatalogOption } from '../engine';
import { h } from '../shared/dom';

export type Answers = Record<string, string[]>;

export function isComplete(value: string[] | undefined, entry: CatalogEntry, optionId: string): boolean {
  const option = entry.options?.find((o) => o.id === optionId);
  return value !== undefined && option !== undefined && value.length === option.pick;
}

/** The answers with each unfinished pick-two answer left out (its default applies), or undefined when none are left. */
export function completeAnswers(raw: Answers, entry: CatalogEntry): Answers | undefined {
  const out = Object.fromEntries(Object.entries(raw).filter(([k, v]) => k === QUARTERS_KEY || isComplete(v, entry, k)));
  return Object.keys(out).length ? out : undefined;
}

export function hasIncomplete(raw: Answers, entry: CatalogEntry): boolean {
  return Object.entries(raw).some(([k, v]) => k !== QUARTERS_KEY && !isComplete(v, entry, k));
}

/**
 * What Add adds for a result, from the button or Enter: a discontinued card's
 * replacement (with no answers picked yet), else the entry with the answers
 * picked in its preview. Not ready while a pick-two question is half answered.
 */
export function addChoice(entry: CatalogEntry, answers: Answers, catalog: CatalogFile): { target: CatalogEntry; ready: boolean } {
  const target = addTarget(entry, catalog);
  return { target, ready: !hasIncomplete(target === entry ? answers : {}, target) };
}

export interface QuestionChange {
  /** Every answer picked on this screen so far, finished or not. */
  answers: Answers;
  /** The saved choices with this answer applied, once the changed question is finished; else null. */
  applied: Answers | null;
}

/** The input id for a choice, so a redraw can put focus back on it. */
export function choiceId(scope: string, option: CatalogOption, choiceIdValue: string): string {
  return `${scope}-choice-${option.id}-${choiceIdValue}`;
}

/**
 * One fieldset per question. `current`: the card's saved choices (empty
 * before Add). `only` limits the questions shown (those an update dropped).
 */
export function questionFields(
  entry: CatalogEntry,
  current: Answers,
  answers: Answers,
  scope: string,
  onChange: (change: QuestionChange) => void,
  only?: readonly string[],
): HTMLElement[] {
  const resolved = resolveChoices(entry, current).choices;
  return (entry.options ?? [])
    .filter((o) => !only || only.includes(o.id))
    .map((option) => {
      const picked = answers[option.id] ?? resolved[option.id] ?? option.default;
      const full = option.pick > 1 && picked.length >= option.pick;
      const set = h('fieldset', { class: 'question', 'data-option': option.id }, h('legend', {}, option.question));
      for (const choice of option.choices) {
        const on = picked.includes(choice.id);
        const input = h('input', {
          type: option.pick === 1 ? 'radio' : 'checkbox',
          name: `${scope}-${option.id}`,
          id: choiceId(scope, option, choice.id),
          checked: on,
          disabled: !on && full,
          onchange: () => {
            const chosen = option.pick === 1 ? [choice.id] : on ? picked.filter((c) => c !== choice.id) : [...picked, choice.id];
            const next = option.choices.map((c) => c.id).filter((c) => chosen.includes(c));
            const nextAnswers = { ...answers, [option.id]: next };
            onChange({ answers: nextAnswers, applied: next.length === option.pick ? { ...resolved, ...completeAnswers(nextAnswers, entry) } : null });
          },
        });
        set.append(h('label', {}, input, choice.label));
      }
      if (option.pick > 1) set.append(h('p', { class: 'muted small' }, `Pick ${option.pick}. ${picked.length} picked.`));
      return set;
    });
}
