// Unit tests of discovery with a fake network (fake fetch with realistic
// timings): candidate order, the fast race (known address, mDNS name,
// live-subnet detection by timing), proof checks, concurrency bound, cancel.
// The real server is covered by e2e.mjs.
//   node extension/test/discovery_test.mjs
import {
  COMMON_SUBNETS, FAST, PORTS, PROTOCOL_VERSION, b64uDecode, b64uEncode, createPairing, discover, discoveryRound, findPhone,
  gatewayCandidates, mdnsHostname, mdnsLabel, probeAddressProof, probeProof,
} from '../src/protocol.js';

let failed = false;
const ok = (c, msg) => { console.log(`  ${c ? 'ok ' : 'FAIL'} ${msg}`); if (!c) failed = true; };
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const pairing = await createPairing('Test');
const other = await createPairing('Other');

// ---- candidate order (fallback rounds)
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
  const live = discoveryRound([], 0, ['10.20.30']).map((c) => c.address);
  ok(live.indexOf('10.20.30.9:47123') < live.indexOf('192.168.1.1:47123'), 'live subnets are swept early in fallback rounds');
  const gw = gatewayCandidates(['10.5.6.7:47124']);
  ok(gw[0].address === '10.5.6.1:47124' && gw.some((g) => g.address === '192.168.200.1:47123') &&
    gw.some((g) => g.address === '192.168.178.254:47123'), `gateway list: known /24 first, then common and 192.168.x (${gw.length})`);
}

// ---- mDNS name
{
  const label = await mdnsLabel(pairing);
  ok(/^[0-9a-f]{16}$/.test(label) && label !== await mdnsLabel(other), `label is 16 hex, per pairing (${label})`);
  const a = mdnsHostname(label), b = mdnsHostname(label);
  ok(new RegExp(`^${label}-[a-z0-9]{6}\\.local$`).test(a) && a !== b, `fresh suffix per lookup (${a}, ${b})`);
  ok(!/vauleto/i.test(a), 'name does not say "Vauleto"');
  ok(await mdnsLabel(pairing, 1000) !== await mdnsLabel(pairing, 1001), 'label changes every hour');
}

// ---- a fake LAN
/**
 * @param {object} net
 *   phone: "ip:port" of the phone (null: not running), phoneRtt
 *   mdns: { delay, answers } how the OS resolves our names (answers=false: NXDOMAIN after delay)
 *   live: { "a.b.c.1:port": msToRefuse } gateways that exist (refuse quickly)
 *   impostors: Set of "ip:port" answering with a wrong proof
 *   badAddressProof: phone reports h with a wrong hp
 */
function fakeNet(net) {
  const log = [];
  let inFlight = 0;
  let maxInFlight = 0;
  const hang = (signal) => new Promise((_, reject) => {
    signal.addEventListener('abort', () => reject(new DOMException('aborted', 'AbortError')));
  });
  const wait = (ms, signal) => new Promise((resolve, reject) => {
    const t = setTimeout(resolve, ms);
    signal.addEventListener('abort', () => { clearTimeout(t); reject(new DOMException('aborted', 'AbortError')); });
  });
  const reply = async (u, secret, reportAs) => {
    const nonce = b64uDecode(u.searchParams.get('n'), 16);
    const p = await probeProof(secret, nonce);
    const hp = await probeAddressProof(net.badAddressProof ? b64uDecode(other.secret, 32) : secret, nonce, reportAs);
    return new Response(JSON.stringify({ v: PROTOCOL_VERSION, p: b64uEncode(p), h: reportAs, hp: b64uEncode(hp) }), { status: 200 });
  };
  const fetchImpl = async (url, { signal }) => {
    const u = new URL(url);
    log.push({ host: u.host, t: Date.now() });
    inFlight++;
    maxInFlight = Math.max(maxInFlight, inFlight);
    try {
      const secret = b64uDecode(pairing.secret, 32);
      if (u.hostname.endsWith('.local')) {
        await wait(net.mdns?.delay ?? 30, signal);
        const label = await mdnsLabel(pairing);
        if (!net.mdns?.answers || !net.phone || !u.hostname.startsWith(`${label}-`)) throw new TypeError('ERR_NAME_NOT_RESOLVED');
        if (u.port !== net.phone.split(':')[1]) throw new TypeError('ERR_CONNECTION_REFUSED');
        await wait(net.phoneRtt ?? 15, signal);
        return reply(u, secret, net.phone);
      }
      if (net.impostors?.has(u.host)) {
        await wait(5, signal);
        return new Response(JSON.stringify({ v: PROTOCOL_VERSION, p: b64uEncode(new Uint8Array(32)) }), { status: 200 });
      }
      if (u.host === net.phone) {
        await wait(net.phoneRtt ?? 15, signal);
        return reply(u, secret, net.phone);
      }
      const refuse = net.live?.[u.host];
      if (refuse !== undefined) {
        await wait(refuse, signal);
        throw new TypeError('ERR_CONNECTION_REFUSED');
      }
      return await hang(signal); // absent host / absent subnet: times out
    } finally {
      inFlight--;
    }
  };
  return { fetchImpl, log, max: () => maxInFlight };
}

async function race(net, o = {}) {
  const f = fakeNet(net);
  const ctl = new AbortController();
  const stop = setTimeout(() => ctl.abort(), o.limitMs || 8000);
  let info = null;
  let foundMs = null;
  const lives = [];
  const t0 = Date.now();
  const found = await findPhone({
    pairing, known: o.known || [], signal: ctl.signal, fetchImpl: f.fetchImpl,
    onFound: (i) => { info = i; foundMs = Date.now() - t0; }, onLiveSubnet: (p, ms) => lives.push({ p, ms }), timing: o.timing, ...o.extra,
  });
  clearTimeout(stop);
  ctl.abort();
  await sleep(20);
  return { found, info, foundMs, ms: Date.now() - t0, lives, log: f.log, max: f.max() };
}

// Reconnect: the remembered address answers at once.
{
  const r = await race({ phone: '192.168.1.77:47123', mdns: { answers: true, delay: 300 } }, { known: ['192.168.1.77:47123'] });
  // Measured when the phone is found, and against the 300 ms mDNS answer it
  // has to beat: a fixed 150 ms on the whole run failed on slow CI runners.
  ok(r.found === '192.168.1.77:47123' && r.info.lane === 'known' && r.foundMs < 300,
    `reconnect: known address wins in ${r.foundMs} ms, before mDNS (lane ${r.info?.lane})`);
  ok(r.log.some((l) => l.host.endsWith('.local:47123')), 'mDNS raced in parallel from the start');
}

// First contact on an unusual subnet: the mDNS name finds it.
{
  const r = await race({ phone: '10.114.213.50:47123', mdns: { answers: true, delay: 40 } });
  ok(r.found === '10.114.213.50:47123' && r.info.lane === 'mdns' && r.ms < 300,
    `first contact via mDNS in ${r.ms} ms, connects to the address the phone vouched for (${r.found})`);
  const names = r.log.filter((l) => l.host.endsWith('.local:47123')).map((l) => l.host);
  ok(names.length >= 1 && r.log[0].host.endsWith('.local:47123') || r.log.slice(0, 6).some((l) => l.host.endsWith('.local:47123')),
    'mDNS name is among the very first probes');
  ok(!r.log.some((l) => /^192\.168\.1\.\d+:/.test(l.host) && !l.host.startsWith('192.168.1.1:') && !l.host.startsWith('192.168.1.254:')),
    'no subnet was swept (no live gateway)');
}

// Phone on a fallback port: all ports are tried on the name.
{
  const r = await race({ phone: '10.1.2.3:47125', mdns: { answers: true, delay: 30 } });
  ok(r.found === '10.1.2.3:47125' && r.info.lane === 'mdns', `mDNS finds a phone on port 47125 (${r.ms} ms)`);
}

// mDNS reply with a forged address proof: the name is used, not the address.
{
  const r = await race({ phone: '10.1.2.3:47123', mdns: { answers: true, delay: 30 }, badAddressProof: true });
  ok(r.info?.lane === 'mdns' && r.found.endsWith('.local:47123') && !r.info.ip,
    `unauthenticated address ignored, connects by name (${r.found})`);
}

// No mDNS (resolver fails): the live gateway gives the subnet away.
{
  const live = { '192.168.50.1:47123': 4 };
  const r = await race({ phone: '192.168.50.77:47123', mdns: { answers: false, delay: 20 }, live, phoneRtt: 40 });
  ok(r.found === '192.168.50.77:47123' && r.info.lane === 'subnet' && r.ms < 600,
    `live subnet found by timing and swept: phone in ${r.ms} ms`);
  ok(r.lives.length === 1 && r.lives[0].p === '192.168.50' && r.lives[0].ms < 200,
    `only 192.168.50 marked live (${JSON.stringify(r.lives)})`);
  const swept = new Set(r.log.map((l) => l.host.split('.').slice(0, 3).join('.')).filter((p) => /^\d/.test(p)));
  const deadSwept = r.log.filter((l) => /^192\.168\.(?!50\.)\d+\.(?!1:|254:)\d+:/.test(l.host));
  ok(deadSwept.length === 0, `dead subnets not swept (${swept.size} prefixes touched only at their gateway)`);
  ok(r.max <= FAST.concurrency + FAST.gatewayConcurrency + 10 && r.max < 256, `in-flight probes stay under Chrome's 256 sockets (max ${r.max})`);
}

// Several live-looking subnets: fastest first, capped.
{
  const live = { '192.168.50.1:47123': 3, '10.0.0.1:47123': 30, '172.20.10.1:47123': 50, '192.168.9.1:47123': 60,
    '192.168.8.1:47123': 70 };
  const r = await race({ phone: '10.0.0.200:47123', mdns: { answers: false }, live });
  ok(r.found === '10.0.0.200:47123' && r.info.lane === 'subnet', `phone found in the second-fastest live subnet (${r.ms} ms)`);
  ok(r.lives.map((l) => l.p).join() === '192.168.50,10.0.0,172.20.10',
    `fastest first; much slower ones (60, 70 ms vs 3 ms) left to the fallback (${r.lives.map((l) => l.p)})`);
}

// A firewall that rejects everything at once tells nothing: no sweep.
{
  const live = {};
  for (const g of gatewayCandidates([])) live[g.address] = 2;
  const r = await race({ phone: null, mdns: { answers: false }, live }, { limitMs: 600 });
  ok(r.found === null && r.lives.length === 0, `all gateways failing fast is ignored (no sweep, ${r.log.length} probes)`);
}

// Phone running a hotspot is the gateway itself.
{
  const r = await race({ phone: '192.168.43.1:47123', mdns: { answers: false } });
  ok(r.found === '192.168.43.1:47123' && r.info.lane === 'gateway' && r.ms < 200, `hotspot phone found as a gateway in ${r.ms} ms`);
}

// An impostor in the live subnet (answers without the proof) is skipped.
{
  const live = { '192.168.50.1:47123': 4 };
  const impostors = new Set(['192.168.50.2:47123', '192.168.50.3:47123']);
  const r = await race({ phone: '192.168.50.90:47123', mdns: { answers: false }, live, impostors });
  ok(r.found === '192.168.50.90:47123', 'impostors with a wrong proof skipped');
}

// Nobody holding this pairing anywhere: nothing found, search stops on cancel.
{
  const r = await race({ phone: null, mdns: { answers: false }, live: { '192.168.1.1:47123': 3 } }, { limitMs: 1500 });
  ok(r.found === null && r.ms < 1700, `no phone: nothing found, stops when cancelled (${r.ms} ms, ${r.log.length} probes)`);
}

// Phone starts answering later (pairing just scanned): the mDNS loop picks it up.
{
  const net = { phone: null, mdns: { answers: true, delay: 30 } };
  setTimeout(() => (net.phone = '10.7.7.7:47123'), 700);
  const r = await race(net);
  ok(r.found === '10.7.7.7:47123' && r.info.lane === 'mdns' && r.ms < 700 + FAST.mdnsEveryMs + 300,
    `phone that appears after 700 ms found ${r.ms - 700} ms later via a fresh mDNS name`);
}

// ---- old-style list (tests / manual): concurrency bound, proof check, first hit wins
{
  const f = fakeNet({ phone: '192.168.1.77:47123', impostors: new Set(['192.168.1.5:47123']) });
  const found = await discover({ pairing, candidates: discoveryRound([], 0), fetchImpl: f.fetchImpl, concurrency: 64 });
  ok(found === '192.168.1.77:47123', `discover(): found ${found} (impostor with a wrong proof skipped)`);
  ok(f.max() <= 64 && f.max() > 32, `discover(): at most 64 probes in flight (max ${f.max()})`);

  const ctl = new AbortController();
  const t0 = Date.now();
  setTimeout(() => ctl.abort(), 150);
  const none = await findPhone({ pairing, candidates: ['10.0.0.1:47123'], fetchImpl: f.fetchImpl, signal: ctl.signal, pauseMs: 20 });
  ok(none === null && Date.now() - t0 < 1000, 'cancel ends the search loop');
  await sleep(10);
}

console.log(failed ? 'DISCOVERY FAIL' : 'DISCOVERY PASS');
process.exit(failed ? 1 : 0);
