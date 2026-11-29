// WebP images are accepted when their bytes really are WebP.
import './setup-env.js';
import { describe, expect, it } from 'vitest';

const { inspectBytes } = await import('../../src/services/attachment.service.js');

function webp(): Buffer {
  const body = Buffer.concat([Buffer.from('WEBPVP8 '), Buffer.alloc(64, 1)]);
  const size = Buffer.alloc(4);
  size.writeUInt32LE(body.length);
  return Buffer.concat([Buffer.from('RIFF'), size, body]);
}

describe('WebP uploads', () => {
  it('accepts real WebP bytes', async () => {
    const r = await inspectBytes(webp(), 'image/webp', { maxBytes: 10_000_000, maxPdfPages: 50 });
    expect(r.outcome).toBe('ready');
    expect(r.verifiedMime).toBe('image/webp');
  });
  it('refuses a file that only claims to be WebP', async () => {
    const r = await inspectBytes(Buffer.from('<html><script>x</script></html>'), 'image/webp', { maxBytes: 10_000_000, maxPdfPages: 50 });
    expect(r.outcome).not.toBe('ready');
  });
});
