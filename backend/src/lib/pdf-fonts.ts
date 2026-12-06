/**
 * Roboto (Apache 2.0, assets/fonts) for generated PDFs: the built-in PDF fonts
 * have no usable € and only Western European letters. Roboto covers Latin,
 * Greek and Cyrillic; anything else (e.g. Chinese) is spelled without accents
 * or shown as "?" rather than as empty boxes.
 */
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import type PDFKit from 'pdfkit';

const file = (name: string) => readFileSync(new URL(`../../assets/fonts/${name}`, import.meta.url));
let cache: { regular: Buffer; bold: Buffer; has: (cp: number) => boolean } | null = null;

function fonts() {
  if (!cache) {
    const regular = file('Roboto-Regular.ttf');
    const bold = file('Roboto-Bold.ttf');
    // fontkit comes with pdfkit; used here only to ask which letters Roboto has.
    const fontkit = createRequire(import.meta.url)('fontkit') as { create: (b: Buffer) => { hasGlyphForCodePoint: (cp: number) => boolean } };
    const font = fontkit.create(regular);
    cache = { regular, bold, has: (cp) => font.hasGlyphForCodePoint(cp) };
  }
  return cache;
}

/** Registers "Body" and "Bold" on a pdfkit document. */
export function useRoboto(doc: PDFKit.PDFDocument): void {
  const f = fonts();
  doc.registerFont('Body', f.regular);
  doc.registerFont('Bold', f.bold);
  doc.font('Body');
}

/** Text Roboto can draw: other letters lose their accents, or become "?". */
export function robotoText(s: string): string {
  const { has } = fonts();
  let out = '';
  for (const ch of s.replace(/[\r\t]+/g, ' ')) {
    const cp = ch.codePointAt(0)!;
    if (ch === '\n' || has(cp)) { out += ch; continue; }
    const plain = ch.normalize('NFKD').replace(/[̀-ͯ]/g, '');
    out += plain && [...plain].every((c) => has(c.codePointAt(0)!)) ? plain : '?';
  }
  return out;
}
