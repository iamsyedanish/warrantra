/**
 * Fonts for generated PDFs (assets/fonts). The built-in PDF fonts have no usable
 * € and only Western European letters, so:
 * - Roboto (Apache 2.0) for Latin, Greek and Cyrillic: everything by default.
 * - Noto Sans SC (OFL) for Chinese and Japanese, Noto Sans KR (OFL, Hangul only)
 *   for Korean. A string that needs one is drawn in it whole (both also have
 *   basic Latin), in Regular: there is no bold cut, to keep the files small.
 * Anything none of them has is spelled without accents, or shown as "?" rather
 * than as empty boxes.
 */
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import type PDFKit from 'pdfkit';

type Font = { hasGlyphForCodePoint: (cp: number) => boolean; ascent: number; unitsPerEm: number };
type Face = { name: string; data: Buffer; has: (cp: number) => boolean; ascent: number };

// fontkit comes with pdfkit; used here only to ask which letters a font has.
const fontkit = createRequire(import.meta.url)('fontkit') as { create: (b: Buffer) => Font };
const faces = new Map<string, Face | null>();

function face(name: string, file: string): Face | null {
  if (!faces.has(name)) {
    try {
      const data = readFileSync(new URL(`../../assets/fonts/${file}`, import.meta.url));
      const font = fontkit.create(data);
      faces.set(name, { name, data, has: (cp) => font.hasGlyphForCodePoint(cp), ascent: font.ascent / font.unitsPerEm });
    } catch {
      faces.set(name, null); // missing file: those letters become "?"
    }
  }
  return faces.get(name)!;
}

const roboto = () => face('Body', 'Roboto-Regular.ttf')!;
const robotoBold = () => face('Bold', 'Roboto-Bold.ttf')!;
const cjk = () => face('CJK', 'NotoSansSC-Regular.ttf');
const hangul = () => face('Hangul', 'NotoSansKR-Hangul.ttf');

const isHangul = (cp: number) => (cp >= 0xac00 && cp <= 0xd7af) || (cp >= 0x1100 && cp <= 0x11ff) || (cp >= 0x3130 && cp <= 0x318f);
const isCjk = (cp: number) =>
  (cp >= 0x3000 && cp <= 0x30ff) || (cp >= 0x31f0 && cp <= 0x31ff) || (cp >= 0x3400 && cp <= 0x4dbf) ||
  (cp >= 0x4e00 && cp <= 0x9fff) || (cp >= 0xf900 && cp <= 0xfaff) || (cp >= 0xff00 && cp <= 0xffef);

/** The font a string needs besides Roboto, with any letter it lacks as "?". */
export function pickFont(s: string): { face: Face; text: string } | null {
  const body = roboto();
  let needs: 'cjk' | 'hangul' | null = null;
  for (const ch of s) {
    const cp = ch.codePointAt(0)!;
    if (body.has(cp)) continue;
    if (isHangul(cp)) needs = 'hangul';
    else if (isCjk(cp) && !needs) needs = 'cjk';
  }
  const f = needs === 'hangul' ? hangul() : needs === 'cjk' ? cjk() : null;
  if (!f) return null;
  return { face: f, text: [...s].map((ch) => (ch === '\n' || f.has(ch.codePointAt(0)!) ? ch : '?')).join('') };
}

/**
 * Registers "Body" and "Bold" (Roboto) on a pdfkit document, and makes text
 * drawn or measured in them switch to the CJK or Hangul font when it needs one.
 */
export function usePdfFonts(doc: PDFKit.PDFDocument): void {
  doc.registerFont('Body', roboto().data);
  doc.registerFont('Bold', robotoBold().data);
  const registered = new Set<string>();
  const setFont = doc.font.bind(doc) as (name: string) => PDFKit.PDFDocument;
  let current = 'Body';
  doc.font = ((src: unknown, ...rest: unknown[]) => {
    if (typeof src === 'string') current = src;
    return (setFont as (...a: unknown[]) => PDFKit.PDFDocument)(src, ...rest);
  }) as typeof doc.font;

  for (const method of ['text', 'heightOfString', 'widthOfString'] as const) {
    const original = (doc[method] as (...a: unknown[]) => unknown).bind(doc);
    (doc as unknown as Record<string, unknown>)[method] = (s: unknown, ...rest: unknown[]) => {
      // Only Body/Bold fall back; inside a switch (current is the CJK font) the
      // line wrapper's own measuring passes straight through.
      if (typeof s !== 'string' || (current !== 'Body' && current !== 'Bold')) return original(s, ...rest);
      const pick = pickFont(s);
      if (!pick) return original(s, ...rest);
      if (!registered.has(pick.face.name)) {
        doc.registerFont(pick.face.name, pick.face.data);
        registered.add(pick.face.name);
      }
      const prev = current;
      setFont(pick.face.name);
      current = pick.face.name;
      // Sit on Roboto's baseline, so a CJK value lines up with the label before it.
      if (method === 'text') rest = onRobotoBaseline(rest, roboto().ascent * ((doc as unknown as { _fontSize: number })._fontSize ?? 12));
      try {
        return original(pick.text, ...rest);
      } finally {
        setFont(prev);
        current = prev;
      }
    };
  }
  doc.font('Body');
}

/** text(s, [x, y,] options): the same, with options.baseline set unless given. */
function onRobotoBaseline(rest: unknown[], ascent: number): unknown[] {
  const last = rest[rest.length - 1];
  const opts = last && typeof last === 'object' ? (last as Record<string, unknown>) : null;
  if (opts?.baseline != null) return rest;
  const withBaseline = { ...(opts ?? {}), baseline: -ascent };
  return opts ? [...rest.slice(0, -1), withBaseline] : [...rest, withBaseline];
}

/** Text the PDF fonts can draw: other letters lose their accents, or become "?". */
export function pdfText(s: string): string {
  const body = roboto();
  let out = '';
  for (const ch of s.replace(/[\r\t]+/g, ' ')) {
    const cp = ch.codePointAt(0)!;
    if (ch === '\n' || body.has(cp) || isHangul(cp) || isCjk(cp)) { out += ch; continue; }
    const plain = ch.normalize('NFKD').replace(/[̀-ͯ]/g, '');
    out += plain && [...plain].every((c) => body.has(c.codePointAt(0)!)) ? plain : '?';
  }
  return out;
}
