// cards.json import and export. Export is a local file download made from a blob URL; no network.
import { migrateMerchants, validateCardsFile } from '../engine';
import type { CardsFile, ValidationResult } from '../engine';

/**
 * The exported file never carries last four digits unless the caller passes them in (the options
 * page does that only when "Include last four digits" is ticked).
 */
export function exportCardsJson(file: CardsFile, includeLast4?: Record<string, string>): string {
  const copy = JSON.parse(JSON.stringify(file)) as CardsFile;
  for (const c of copy.cards) {
    delete c.last4;
    const d = includeLast4?.[c.id];
    if (d && /^\d{4,5}$/.test(d)) c.last4 = d;
  }
  return JSON.stringify(copy, null, 2) + '\n';
}

/**
 * An export from a build before the catalog carries the merchant entries every
 * card file had then (one on "gas_ev", which no longer validates), so they are
 * brought up to date first, as CardsValidator.decode does on iPhone.
 */
export function importCardsJson(text: string): ValidationResult<CardsFile> {
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch (e) {
    return { ok: false, errors: [`Not valid JSON: ${(e as Error).message}`] };
  }
  const isFile = parsed !== null && typeof parsed === 'object' && !Array.isArray(parsed);
  return validateCardsFile(isFile ? migrateMerchants(parsed as CardsFile) : parsed);
}
