import './setup-env.js';
import { describe, expect, it } from 'vitest';
import { brandedHtml } from '../../src/lib/email-html.js';

describe('branded email', () => {
  it('has the logo and button and escapes everything', () => {
    const h = brandedHtml({ heading: 'Hi <b>', paragraphs: ['a & b'], button: { label: 'Go', url: 'https://api.warrantra.com/x?token=a&b=1' } });
    expect(h).toContain('https://api.warrantra.com/brand/logo.png');
    expect(h).toContain('Hi &lt;b&gt;');
    expect(h).toContain('a &amp; b');
    expect(h).toContain('href="https://api.warrantra.com/x?token=a&amp;b=1"');
  });
  it('drops a button that is not https', () => {
    expect(brandedHtml({ heading: 'x', paragraphs: [], button: { label: 'Go', url: 'javascript:alert(1)' } })).not.toContain('javascript:');
  });
});
