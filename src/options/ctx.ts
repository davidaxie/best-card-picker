// What the options page's parts share: the saved state, the catalog, saving
// and the status line. options.ts owns the one instance.
import type { Card, CatalogFile, EngineOptions } from '../engine';
import type { Wallet } from '../shared/mycards';
import type { StoredState } from '../shared/state';

export interface StatusOptions {
  error?: boolean;
  /** Shows an Undo button for `seconds` (default 10). */
  undo?: () => Promise<void>;
  seconds?: number;
}

export interface Ctx {
  /** The state as last loaded or saved. */
  state: StoredState;
  readonly catalog: CatalogFile;
  /** Today in this browser's time zone, YYYY-MM-DD. */
  today(): string;
  /** Saves My cards' part of the state and redraws. */
  saveWallet(w: Wallet): Promise<void>;
  status(message: string, opts?: StatusOptions): void;
  render(): void;
  /**
   * Before Add or Remove: with a card editor open and changed, asks "Save or
   * discard your edits?". True when it's fine to go on.
   */
  settleEditor(): Promise<boolean>;
  /** Opens the editor for a card in My cards, or for a new custom card (null). */
  openEditor(card: Card | null): void;
  /** Opens the Add a card dialog. */
  openCatalog(): void;
}

export function walletOf(s: StoredState): Wallet {
  return { cardsFile: s.cardsFile, capState: s.capState, last4: s.last4, pendingReview: s.pendingReview };
}

/** The engine options the extension's answers use. */
export function engineOptions(s: StoredState): EngineOptions {
  return { preferCashOnTie: s.settings.preferCashOnTie, capState: s.capState };
}
