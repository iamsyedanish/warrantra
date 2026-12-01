/**
 * Warrantra's email layout (same look as the Supabase auth emails): logo, white
 * card, purple button. Every value is escaped; links must be https.
 */
const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

export interface BrandedEmail {
  heading: string;
  paragraphs: string[];
  button?: { label: string; url: string };
  /** A code to copy (invitations), shown large. */
  code?: string;
  foot?: string[];
}

export function brandedHtml(e: BrandedEmail, logoUrl = 'https://api.warrantra.com/brand/logo.png'): string {
  const p = (t: string, style: string) => `<p style="${style}">${esc(t).replace(/\n/g, '<br>')}</p>`;
  const button = e.button && /^https:\/\//.test(e.button.url)
    ? `<a href="${esc(e.button.url)}" style="display:inline-block;background:#6650C6;color:#ffffff;text-decoration:none;font-weight:600;font-size:15px;padding:13px 22px;border-radius:12px">${esc(e.button.label)}</a>`
    : '';
  const code = e.code
    ? `<div style="display:inline-block;background:#F1EEFC;color:#3F2F96;font-family:Menlo,Consolas,monospace;font-size:20px;font-weight:700;letter-spacing:2px;padding:12px 18px;border-radius:12px;word-break:break-all">${esc(e.code)}</div>`
    : '';
  return `<div style="background:#F6F5FB;padding:32px 16px;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Arial,sans-serif;color:#1B1830">
  <div style="max-width:460px;margin:0 auto;background:#ffffff;border:1px solid #E3E0EE;border-radius:20px;padding:32px 28px">
    <div style="font-weight:600;font-size:16px;margin-bottom:20px"><img src="${esc(logoUrl)}" width="32" height="32" alt="" style="vertical-align:-10px;margin-right:8px;border:0">Warrantra</div>
    <h1 style="font-size:22px;line-height:1.3;margin:0 0 10px">${esc(e.heading)}</h1>
    ${e.paragraphs.map((t) => p(t, 'font-size:15px;line-height:1.55;color:#5E5A73;margin:0 0 16px')).join('\n    ')}
    ${code ? `<div style="margin:8px 0 20px">${code}</div>` : ''}
    ${button ? `<div style="margin:8px 0 4px">${button}</div>` : ''}
    ${(e.foot ?? []).map((t) => p(t, 'font-size:13px;line-height:1.5;color:#5E5A73;margin:20px 0 0')).join('\n    ')}
  </div>
  <p style="max-width:460px;margin:16px auto 0;font-size:12px;color:#8C88A3;text-align:center">Warrantra keeps your receipts, warranties and deadlines in one place.</p>
</div>`;
}
