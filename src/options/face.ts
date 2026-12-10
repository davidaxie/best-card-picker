// A drawn card face (PRD 8): the card's colours, issuer, name and network in
// text. No images, so nothing is fetched and nothing can be copied from a
// real card. Same design as CardFace.swift on the iPhone.
import { artLabel, networkText, type CardArt } from '../shared/art';
import { h } from '../shared/dom';

export function cardFace(art: CardArt, size: 'small' | 'full'): HTMLElement {
  const face = h(
    'div',
    { class: `face ${size}`, role: 'img', 'aria-label': artLabel(art) },
    art.issuer ? h('span', { class: 'issuer', 'aria-hidden': 'true' }, art.issuer) : null,
    h('span', { class: 'name', 'aria-hidden': 'true' }, art.name),
    h('span', { class: 'network', 'aria-hidden': 'true' }, networkText(art)),
  );
  // CSSOM, not a style attribute: works under any extension style policy.
  face.style.setProperty('--face1', art.color);
  face.style.setProperty('--face2', art.color2);
  face.style.setProperty('--face-text', art.text);
  return face;
}
