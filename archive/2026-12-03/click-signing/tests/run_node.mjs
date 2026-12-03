// Runs the portable controls using actual Node WebCrypto, NOT a real browser.
const nodes={act:{click(){this.onclick()}},result:{textContent:'RUNNING'}};
globalThis.document={getElementById:id=>nodes[id]};
await import('./browser.mjs');
console.log(nodes.result.textContent);
if(!/PASS \d+ assertions/.test(nodes.result.textContent)||nodes.result.textContent.includes('FAIL'))process.exit(1);
