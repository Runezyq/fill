'use strict';

// Alternate whole-token counts and USD rates per million tokens.
// Multiply integers first so a half cent rounds once, after summing all rows.
function estimateCost(values) {
  if (!Array.isArray(values) || values.length !== 6) throw new TypeError('Expected three pairs');
  const parsed = values.map((raw, i) => {
    const s = String(raw).trim();
    if (i % 2 === 0) return /^\d{1,12}$/.test(s) ? BigInt(s) : null;
    if (!/^(?:\d{1,6}(?:\.\d{1,6})?|\.\d{1,6})$/.test(s)) return null;
    const [whole, decimal = ''] = s.split('.');
    return BigInt(whole || '0') * 1000000n + BigInt(decimal.padEnd(6, '0'));
  });
  const invalid = parsed.map(n => n === null);
  if (invalid.some(Boolean)) return { invalid, label: '—', shares: [0, 0, 0] };
  const rows = [0, 2, 4].map(i => parsed[i] * parsed[i+1]);
  const total = rows.reduce((a, b) => a + b, 0n);
  const shares = rows.map(n => total ? Number(n) / Number(total) * 100 : 0);
  const cent = 10000000000n;
  const cents = (total + cent / 2n) / cent;
  const label = total > 0n && total < cent ? '< $0.01' :
    '$' + (cents / 100n).toLocaleString('en-US') + '.' + String(cents % 100n).padStart(2, '0');
  return { invalid, label, shares };
}

if (typeof module !== 'undefined') module.exports = estimateCost;
