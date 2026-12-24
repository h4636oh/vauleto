// Unit tests of discovery (candidate order, concurrency bound, proof check,
// cancel) with a fake fetch. The real server is covered by e2e.mjs.
//   node extension/test/discovery_test.mjs
import {
  COMMON_SUBNETS, PORTS, b64uDecode, b64uEncode, createPairing, discover, discoveryRound, findPhone, probeProof,
} from '../src/protocol.js';

let failed = false;
const ok = (c, msg) => { console.log(`  ${c ? 'ok ' : 'FAIL'} ${msg}`); if (!c) failed = true; };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const pairing = await createPairing('Test');

// ---- candidate order
{
  const r = discoveryRound(['192.168.7.40:47125', '10.9.8.7:47123'], 0).map((c) => c.address);
  ok(r[0] === '192.168.7.40:47125' && r[1] === '10.9.8.7:47123', 'last known addresses first');
  ok(PORTS.every((p) => r.slice(0, 12).includes(`192.168.7.40:${p}`)), 'then every port of known hosts');
  const sub = r.indexOf('192.168.7.1:47125');
  ok(sub > 0 && sub < r.indexOf('10.9.8.1:47123') && r.indexOf('10.9.8.1:47123') < r.indexOf('192.168.1.1:47123'),
    'then the /24 of each known address (its port), before common subnets');
  ok(r.indexOf('192.168.1.1:47123') < r.indexOf('192.168.0.1:47123'), 'then 192.168.1 and 192.168.0');
  ok(new Set(r).size === r.length, `no duplicates (${r.length} candidates)`);
  const all = new Set();
  for (let i = 0; i < 4; i++) for (const c of discoveryRound([], i)) all.add(c.address);
  ok(COMMON_SUBNETS.every((s) => all.has(`${s}.1:47123`) && all.has(`${s}.254:47123`)), 'four rounds cover every common subnet');
  ok(all.has('192.168.137.1:47123'), 'and the 192.168.x.1 hotspot gateways');
  const first = discoveryRound(['192.168.7.40:47125'], 0);
  ok(first[0].timeoutMs > first.at(-1).timeoutMs, 'known address gets a longer timeout');
}

// ---- concurrency bound, proof check, first hit wins
{
  let inFlight = 0;
  let maxInFlight = 0;
  let calls = 0;
  const phone = '192.168.1.77:47123';
  const fakeFetch = async (url, { signal }) => {
    calls++;
    inFlight++;
    maxInFlight = Math.max(maxInFlight, inFlight);
    try {
      const u = new URL(url);
      const addr = u.host;
      if (addr === '192.168.1.5:47123') { // impostor: answers with a wrong proof
        return new Response(JSON.stringify({ v: 1, p: b64uEncode(new Uint8Array(32)) }), { status: 200 });
      }
      if (addr === phone) {
        const p = await probeProof(b64uDecode(pairing.secret, 32), b64uDecode(u.searchParams.get('n'), 16));
        return new Response(JSON.stringify({ v: 1, p: b64uEncode(p) }), { status: 200 });
      }
      await new Promise((_, reject) => {
        const t = setTimeout(() => reject(new TypeError('timeout')), 30);
        signal.addEventListener('abort', () => { clearTimeout(t); reject(new DOMException('aborted', 'AbortError')); });
      });
    } finally {
      inFlight--;
    }
  };
  const found = await discover({ pairing, candidates: discoveryRound([], 0), fetchImpl: fakeFetch, concurrency: 64 });
  ok(found === phone, `found ${found} (impostor with a wrong proof skipped)`);
  ok(maxInFlight <= 64 && maxInFlight > 32, `at most 64 probes in flight (max ${maxInFlight})`);
  ok(calls < 400, `stopped soon after the hit (${calls} probes)`);

  const ctl = new AbortController();
  const t0 = Date.now();
  setTimeout(() => ctl.abort(), 150);
  const none = await findPhone({ pairing, candidates: ['10.0.0.1:47123'], fetchImpl: fakeFetch, signal: ctl.signal, pauseMs: 20 });
  ok(none === null && Date.now() - t0 < 1000, 'cancel ends the search loop');
  await sleep(10);
}

console.log(failed ? 'DISCOVERY FAIL' : 'DISCOVERY PASS');
process.exit(failed ? 1 : 0);
