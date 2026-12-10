// Drawn card faces (PRD 8.6): two gradient colours, a text colour, the issuer,
// the card's name and its network as plain words. No issuer artwork or logos.
// Same rules as CardArt in the iPhone app (CardPickerCore/CardArt.swift);
// ios/scripts/parity/app.test.ts dumps these for the Swift tests.
import { findEntry, networkName, type CatalogEntry, type CatalogFile } from '../engine';
import type { Card, Network } from '../engine';

export interface CardArt {
  color: string;
  color2: string;
  text: string;
  issuer: string | null;
  name: string;
  network: Network;
}

/** Base colour of a custom card that has no badge colour. */
export const CUSTOM_COLOR = '#4A5568';
const DARK_TEXT = '#1A1A1A';
const LIGHT_TEXT = '#FFFFFF';

/** A catalog entry, before it is added. */
export function entryArt(entry: CatalogEntry): CardArt {
  return { ...entry.art, issuer: entry.issuer, name: entry.card.name, network: entry.card.network };
}

/**
 * A card in My cards, under its own nickname. A custom card's badge colour
 * becomes a gradient, with dark or light text, whichever reads better.
 */
export function cardArt(card: Pick<Card, 'name' | 'network' | 'color' | 'catalogId'>, catalog: CatalogFile | null): CardArt {
  const entry = catalog ? findEntry(catalog, card.catalogId) : undefined;
  if (entry) return { ...entryArt(entry), name: card.name, network: card.network };
  const base = parseHex(card.color) ?? parseHex(CUSTOM_COLOR)!;
  return {
    color: toHex(base),
    color2: toHex(darkened(base, 0.3)),
    text: prefersDarkText(base) ? DARK_TEXT : LIGHT_TEXT,
    issuer: null,
    name: card.name,
    network: card.network,
  };
}

/** "VISA", "MASTERCARD", "AMERICAN EXPRESS", "DISCOVER". */
export function networkText(art: CardArt): string {
  return networkName(art.network).toUpperCase();
}

/** What a screen reader reads: "Chase Sapphire Reserve, Visa" (PRD 12). */
export function artLabel(art: CardArt): string {
  return `${art.name}, ${networkName(art.network)}`;
}

// ---------- Colour ----------

/** sRGB channels, 0...1. */
export interface Rgb {
  r: number;
  g: number;
  b: number;
}

export function parseHex(hex: string | undefined | null): Rgb | null {
  const m = /^#([0-9a-fA-F]{6})$/.exec(hex?.trim() ?? '');
  if (!m) return null;
  const v = parseInt(m[1]!, 16);
  return { r: ((v >> 16) & 0xff) / 255, g: ((v >> 8) & 0xff) / 255, b: (v & 0xff) / 255 };
}

export function toHex(c: Rgb): string {
  const byte = (x: number) => Math.round(Math.min(Math.max(x, 0), 1) * 255).toString(16).toUpperCase().padStart(2, '0');
  return `#${byte(c.r)}${byte(c.g)}${byte(c.b)}`;
}

/** Mixed toward black by `amount` (0...1). */
export function darkened(c: Rgb, amount: number): Rgb {
  return { r: c.r * (1 - amount), g: c.g * (1 - amount), b: c.b * (1 - amount) };
}

/** WCAG relative luminance. */
export function luminance(c: Rgb): number {
  const linear = (x: number) => (x <= 0.03928 ? x / 12.92 : ((x + 0.055) / 1.055) ** 2.4);
  return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b);
}

/** WCAG contrast ratio between two colours. */
export function contrast(a: Rgb, b: Rgb): number {
  const [hi, lo] = [luminance(a), luminance(b)].sort((x, y) => y - x) as [number, number];
  return (hi + 0.05) / (lo + 0.05);
}

/** Dark text (#1A1A1A) has more contrast than white on this colour. */
export function prefersDarkText(c: Rgb): boolean {
  const onWhite = 1.05 / (luminance(c) + 0.05);
  const onDark = (luminance(c) + 0.05) / (luminance(parseHex(DARK_TEXT)!) + 0.05);
  return onDark > onWhite;
}
