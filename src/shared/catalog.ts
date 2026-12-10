// The card catalog bundled with the extension (data/catalog.json). Updates ride
// on extension updates; nothing is fetched.
import catalogData from '../../data/catalog.json';
import type { CatalogFile } from '../engine';

export const BUNDLED_CATALOG = catalogData as unknown as CatalogFile;
