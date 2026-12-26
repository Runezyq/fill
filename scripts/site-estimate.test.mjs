import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';

// The site loads this as a classic script. A parent package can opt into ESM
// on a developer's machine, which changes require() but not the actual page.
const script = new URL('../site/estimate.js', import.meta.url);
const page = {};
runInNewContext(readFileSync(script, 'utf8'), page, {filename: 'estimate.js'});
const estimate = values => structuredClone(page.estimateCost(values));

test('calculator uses the same three row order and rates as the page', () => {
  const page = readFileSync(new URL('../site/index.html', import.meta.url), 'utf8');
  const estIdx = page.search(/src="estimate\.js(?:\?[^"]*)?"/);
  const mainIdx = page.search(/src="main\.js(?:\?[^"]*)?"/);
  assert.ok(estIdx >= 0 && mainIdx > estIdx);
  // The water-level demo has its own numeric input outside the price grid.
  const grid = page.match(/<div class="bill-grid">([\s\S]*?)<\/div>/)?.[1];
  assert.ok(grid);
  assert.equal((grid.match(/<input /g) ?? []).length, 6);
  const inputs = [...grid.matchAll(/<input id="([^"]+)"[^>]*value="([\d.]+)"/g)];
  assert.deepEqual(inputs.map(m => m[1]), ['qty0','price0','qty1','price1','qty2','price2']);
  const {label, shares} = estimate(inputs.map(m => m[2]));
  assert.equal(label, '$3.20');
  assert.deepEqual(shares, [50, 6.25, 43.75]);
  assert.ok(page.includes('>' + label + '</output>'));
});

test('round once across uncached input, cached input and output', () => {
  assert.equal(estimate(['5000','1','5000','.50','7500','1']).label, '$0.02');
  assert.equal(estimate(['1','0.000001','0','0','0','0']).label, '< $0.01');
  assert.equal(estimate(['1000000','10.005','0','0','0','0']).label, '$10.01');
  const zero = estimate(['0','5','1','0','0','0.50']);
  assert.deepEqual(zero.shares, [0,0,0]);
  assert.equal(zero.label, '$0.00');
  assert.equal(estimate(['999999999999','999999.999999','0','0','0','0']).label, '$999,999,999,998.00');
});

test('missing, negative, invalid, or oversized values never appear as a zero-cost call', () => {
  assert.throws(() => estimate([]), {name: 'TypeError', message: 'Expected three pairs'});
  for (const [i, error] of [[0,''],[1,'-1'],[2,'100.1'],[3,'1e4'],[4,'1000000000000'],[5,'1.2345678'],[1,'Infinity'],[5,'NaN']]) {
    const values = Array(6).fill('999');
    values[i] = error;
    const {invalid, label, shares} = estimate(values);
    assert.deepEqual(invalid, values.map((_, j) => i === j));
    assert.equal(label, '—');
    assert.deepEqual(shares, [0,0,0]);
  }
});
