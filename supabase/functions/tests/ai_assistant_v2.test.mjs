// Run: node --test supabase/functions/tests/ai_assistant_v2.test.mjs
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { scoreSamples } from '../ai-assistant-v2/groq.ts';
import {
  askJson, buildCandidates, converse, DATA_MARK, Health, parseData, repairData, ReplySplitter,
} from '../ai-assistant-v2/gemini.ts';
import {
  buildSnapshot, Codes, resolveActions, resolveData, runTool, shiftMonth,
} from '../ai-assistant-v2/ledger.ts';

const enc = new TextEncoder();
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const chunk = (...parts) => ({ candidates: [{ content: { role: 'model', parts } }] });

/** SSE response cut into awkward 7-byte pieces to prove border handling. */
function sse(chunks, { gapMs = 0, breakAfter } = {}) {
  return new Response(new ReadableStream({
    async start(c) {
      let i = 0;
      for (const ch of chunks) {
        const bytes = enc.encode(`data: ${JSON.stringify(ch)}\r\n\r\n`);
        for (let k = 0; k < bytes.length; k += 7) c.enqueue(bytes.slice(k, k + 7));
        if (++i === breakAfter) { await sleep(20); return c.error(new Error('connection reset')); }
        if (gapMs) await sleep(gapMs);
      }
      c.close();
    },
  }), { status: 200 });
}

function run(fetchFn, extra = {}) {
  const attempts = [];
  const seen = { text: '', resets: 0 };
  const health = extra.health ?? new Health();
  return converse({
    system: 'S', contents: [{ role: 'user', parts: [{ text: 'q' }] }], tools: [],
    models: ['gemini-3.5-flash-lite', 'gemini-2.5-flash-lite'],
    keys: [{ id: 'k1', apiKey: 'AAAA' }],
    caller: { fetchFn, health, attempts },
    runTool: async () => ({ ok: 1 }),
    onDelta: (t) => { seen.text += t; },
    onReset: () => { seen.text = ''; seen.resets++; },
    onTools: () => {},
    hedgeMs: 40, firstChunkMs: 300, stallMs: 150, totalMs: 2000, maxToolRounds: 2,
    ...extra,
  }).then((r) => ({ r, seen, attempts, health }), (e) => { e.attempts = attempts; throw e; });
}
const modelOf = (url) => /models\/([^:]+):/.exec(url)[1];

test('splits text from DATA even when the marker is cut in pieces', () => {
  const s = new ReplySplitter();
  let out = '';
  for (const ch of `খরচ ## ৳৫০০\n${DATA_MARK}{"a":"}###"}`) out += s.push(ch);
  out += s.finish();
  assert.equal(out, 'খরচ ## ৳৫০০\n');
  assert.deepEqual(parseData('```json\n' + s.data + '\n```'), { a: '}###' });
  const t = new ReplySplitter();
  assert.equal(t.push('ends with ##') + t.finish(), 'ends with ##');
  assert.equal(parseData('{"a":'), null);
});

test('streams a normal answer', async () => {
  const { r, seen } = await run(async () => sse([chunk({ text: 'এই মাসে ' }), chunk({ text: `৳৫০০${DATA_MARK}{"follow_ups":["x"]}` })]));
  assert.equal(seen.text, 'এই মাসে ৳৫০০');
  assert.deepEqual(r.data, { follow_ups: ['x'] });
});

test('a silent model is overtaken by the backup, not waited for', async () => {
  const t0 = Date.now();
  let aborted = false;
  const { r } = await run((url, init) => {
    if (modelOf(url) === 'gemini-3.5-flash-lite') {
      return new Promise((_, rej) => init.signal.addEventListener('abort', () => { aborted = true; rej(new Error('aborted')); }));
    }
    return Promise.resolve(sse([chunk({ text: 'ok' })]));
  });
  assert.equal(r.model, 'gemini-2.5-flash-lite');
  assert.ok(Date.now() - t0 < 250);
  assert.ok(aborted);
});

test('a refused model hands over at once and is avoided next time', async () => {
  const calls = [];
  const f = async (url) => {
    calls.push(modelOf(url));
    return modelOf(url) === 'gemini-3.5-flash-lite'
      ? new Response('overloaded', { status: 503 })
      : sse([chunk({ text: 'ok' })]);
  };
  const { health, attempts } = await run(f, { hedgeMs: 5000 });
  assert.equal(attempts[0].status, 503);
  assert.equal(attempts[0].detail, 'overloaded');
  calls.length = 0;
  await run(f, { health });
  assert.deepEqual(calls, ['gemini-2.5-flash-lite']);
});

test('429 on one model still tries the other model on the same key', async () => {
  const { r } = await run(async (url) => (modelOf(url) === 'gemini-3.5-flash-lite' ? new Response('quota', { status: 429 }) : sse([chunk({ text: 'ok' })])));
  assert.equal(r.text, 'ok');
});

test('fails cleanly with reasons when everything is down', async () => {
  await assert.rejects(run(async () => new Response('down', { status: 503 })), (e) => e.status === 503 && e.attempts.length === 2);
});

test('retries without thinkingConfig when a model rejects it', async () => {
  const bodies = [];
  await run(async (_u, init) => {
    const b = JSON.parse(init.body);
    bodies.push(b);
    return b.generationConfig.thinkingConfig ? new Response('bad', { status: 400 }) : sse([chunk({ text: 'ok' })]);
  });
  assert.equal(bodies.length, 2);
});

test('a connection lost midway resets the text and starts over', async () => {
  const { seen, r } = await run(async (url) => (modelOf(url) === 'gemini-3.5-flash-lite'
    ? sse([chunk({ text: 'অর্ধেক' }), chunk({ text: '...' })], { breakAfter: 1, gapMs: 5 })
    : sse([chunk({ text: 'পুরো উত্তর' })])), { hedgeMs: 1000 });
  assert.equal(seen.text, 'পুরো উত্তর');
  assert.equal(seen.resets, 1);
  assert.equal(r.model, 'gemini-2.5-flash-lite');
});

test('runs tools in parallel and returns thought signatures untouched', async () => {
  const bodies = [];
  const tools = [];
  const { r, seen } = await run(async (_u, init) => {
    bodies.push(JSON.parse(init.body));
    return bodies.length === 1
      ? sse([chunk({ functionCall: { id: 'a', name: 't1', args: { x: 1 } }, thoughtSignature: 'SIG' }, { functionCall: { name: 't2' } })])
      : sse([chunk({ text: 'উত্তর' })]);
  }, { runTool: async (c) => { tools.push(c); if (c.name === 't2') throw new Error('boom'); return { v: 9 }; } });
  assert.equal(seen.text, 'উত্তর');
  assert.deepEqual(r.tools, ['t1', 't2']);
  assert.deepEqual(tools[1].args, {});
  const c = bodies[1].contents;
  assert.equal(c[1].parts[0].thoughtSignature, 'SIG');
  assert.deepEqual(c[2].parts[0].functionResponse, { id: 'a', name: 't1', response: { result: { v: 9 } } });
  assert.equal(c[2].parts[1].functionResponse.response.result.error, 'boom');
});

test('tool loop is bounded', async () => {
  let n = 0;
  const { r } = await run(async (_u, init) => {
    n++;
    return JSON.parse(init.body).toolConfig.functionCallingConfig.mode === 'NONE'
      ? sse([chunk({ text: 'শেষ' })]) : sse([chunk({ functionCall: { name: 't' } })]);
  });
  assert.equal(n, 3);
  assert.equal(r.text, 'শেষ');
});

test('repairs a missing DATA block with the winning key', async () => {
  let key;
  const d = await repairData(
    { text: 'a', data: null, model: 'm', key: { id: 'k2', apiKey: 'BBBB' }, tools: [], contents: [] }, 'S',
    async (_u, init) => { key = init.headers['x-goog-api-key']; return Response.json(chunk({ text: '{"actions":[]}' })); }, 500);
  assert.deepEqual(d, { actions: [] });
  assert.equal(key, 'BBBB');
});

test('two keys: every model gets a chance on both', () => {
  const c = buildCandidates(['a', 'b'], [{ id: '1', apiKey: 'x' }, { id: '2', apiKey: 'y' }], new Health());
  assert.deepEqual(c.map((x) => x.model + x.key.id), ['a1', 'b2', 'a2', 'b1']);
});

const entry = { id: 'e-1', date: '2026-12-20', kind: 'EXPENSE', amount_paisa: 50000, from_id: 'w-1', to_id: 'x-1', from: 'Cash', to: 'বাজার', member: 'A', member_id: 'm-1', note: 'মাছ', simple: true };
function context(over = {}) {
  const calls = [];
  const ctx = {
    familyId: 'f', today: '2026-12-22', codes: new Codes(),
    rpc: async (name, params) => { calls.push([name, params]); return over[name]; },
    select: async (t) => over[t] ?? [],
  };
  const { full: snap, short } = buildSnapshot(ctx, {
    usedNames: new Set(['বাজার']), question: over.question ?? '',
    accounts: [
      { id: 'w-1', name: 'Cash', account_type: 'ASSET', subtype: 'CASH', owner_member_id: 'm-1' },
      { id: 'w-2', name: 'Bank', account_type: 'ASSET', subtype: 'BANK' },
      { id: 'x-1', name: 'বাজার', account_type: 'EXPENSE', subtype: 'CATEGORY' },
      { id: 'i-1', name: 'বেতন', account_type: 'INCOME', subtype: 'CATEGORY' },
    ],
    members: [{ id: 'm-1', display_name: 'A' }], callerId: 'm-1',
    dash: { month_expense_paisa: 50050, accounts: [{ id: 'w-1', balance_paisa: 100000 }], spending_by_category: [{ name: 'বাজার', amount_paisa: 40000 }, { name: 'ওষুধ', amount_paisa: 10050 }] },
    prev: {}, budgets: { categories: [{ name: 'বাজার', budget_paisa: 900000, spent_paisa: 1 }] },
    recent: { entries: [entry] }, dues: [], goals: [{ id: 'g-1', title: 'হজ্ব' }],
  });
  return { ctx, snap, short, calls };
}

test('snapshot shows balances, budgets and codes in taka', () => {
  const { snap } = context();
  assert.match(snap, /W1=Cash\(CASH,MINE,1000\)/);
  assert.match(snap, /W2=Bank\(BANK,JOINT\)/);
  assert.match(snap, /expense 500\.5/);
  assert.match(snap, /\["বাজার",9000,0\.01\]/);
  assert.match(snap, /"code":"T1"/);
});

test('search tool converts taka and codes, and reuses entry codes', async () => {
  const { ctx, calls } = context({ assistant_search_entries: { count: 1, expense_paisa: 50000, entries: [entry] } });
  const r = await runTool(ctx, 'search_entries', { account_codes: ['e1'], min_taka: 12.5, limit: 999 });
  assert.equal(calls[0][1].p_min_paisa, 1250);
  assert.deepEqual(calls[0][1].p_account_ids, ['x-1']);
  assert.equal(calls[0][1].p_limit, 30);
  assert.equal(r.entries[0].code, 'T1');
  await assert.rejects(runTool(ctx, 'search_entries', { account_codes: ['E9'] }), /Unknown account/);
  await assert.rejects(runTool(ctx, 'search_entries', { from: '2026-13-01' }), /YYYY-MM-DD/);
});

test('actions: ids resolved, wrong or invented codes dropped', () => {
  const { ctx } = context();
  const { actions, dropped } = resolveActions(ctx, [
    { type: 'TRANSACTION', kind: 'EXPENSE', taka: 350.5, wallet: 'W1', category: 'E1' },
    { type: 'TRANSACTION', kind: 'EXPENSE', taka: 0 },
    { type: 'EDIT_ENTRY', entry: 'T1', taka: 700 },
    { type: 'VOID_ENTRY', entry: 'T77' },
    { type: 'VOID_ENTRY', entry: 't1' },
    { type: 'SET_BUDGET', category: 'W1', taka: 5 },
    { type: 'SET_BUDGET', category: 'E1', taka: 0 },
    { type: 'GOAL_SAVE', goal: 'G1', taka: 100, wallet: 'W1' },
    { type: 'RECURRING_BILL', title: 'নেট', taka: 1000, due_day: 45 },
    { type: 'DELETE_FAMILY' }, null,
  ]);
  assert.equal(dropped, 6);
  assert.deepEqual(actions.map((a) => a.action_type), ['TRANSACTION', 'EDIT_ENTRY', 'VOID_ENTRY', 'SET_BUDGET', 'GOAL_SAVE']);
  assert.equal(actions[0].amount_paisa, 35050);
  const edit = actions[1];
  assert.equal(edit.entry_id, 'e-1');
  assert.equal(edit.amount_paisa, 70000);
  assert.equal(edit.category_id, 'x-1');
  assert.equal(edit.from_account_id, 'w-1');
  assert.equal(edit.note, 'মাছ');
  assert.equal(edit.original.amount_paisa, 50000);
});

test('chart and entries come from real data only', () => {
  const { ctx } = context();
  const d = resolveData(ctx, { chart: { ref: 'R1', title: 'x' }, entries: ['T1', 'T1', 'T9'], follow_ups: ['a', '', 'b', 'c', 'd'] });
  assert.equal(d.chart.points[0].value_paisa, 40000);
  assert.equal(d.entries.length, 1);
  assert.deepEqual(d.follow_ups, ['a', 'b', 'c']);
  assert.equal(resolveData(ctx, { chart: { ref: 'R9' } }).chart, null);
  assert.deepEqual(resolveData(ctx, null).actions, []);
});

const GROQ = { key: { id: 'groq', apiKey: 'gsk_x', provider: 'GROQ' }, first: false };
const isGroq = (url) => String(url).includes('api.groq.com');
const oa = (delta) => ({ choices: [{ delta }] });

test('backup order: second by default, first when chosen', () => {
  const order = (first) => buildCandidates(['a', 'b'], [{ id: '1', apiKey: 'x' }], new Health(), 0, { ...GROQ, first }).map((c) => c.model);
  assert.deepEqual(order(false), ['a', 'openai/gpt-oss-120b', 'b', 'openai/gpt-oss-20b']);
  assert.deepEqual(order(true), ['openai/gpt-oss-120b', 'a', 'b', 'openai/gpt-oss-20b']);
  assert.equal(buildCandidates([], [], new Health(), 0, GROQ).length, 2);
});

test('Groq answers when Gemini is silent, with the short system text', async () => {
  let sent;
  const { r, attempts } = await run((url, init) => {
    if (!isGroq(url)) return new Promise((_, rej) => init.signal.addEventListener('abort', () => rej(new Error('x'))));
    sent = { auth: init.headers.Authorization, ...JSON.parse(init.body) };
    return Promise.resolve(sse([oa({ role: 'assistant', content: '' }), oa({ content: 'হ্যাঁ ' }), oa({ content: `ঠিক${DATA_MARK}{"follow_ups":["ক"]}` })]));
  }, { backup: GROQ, compactSystem: 'SHORT', tools: [{ functionDeclarations: [{ name: 't', description: 'd', parameters: { type: 'OBJECT', properties: { type: { type: 'STRING' } } } }] }] });
  assert.equal(r.text, 'হ্যাঁ ঠিক');
  assert.deepEqual(r.data, { follow_ups: ['ক'] });
  assert.equal(sent.auth, 'Bearer gsk_x');
  assert.deepEqual(sent.messages[0], { role: 'system', content: 'SHORT' });
  assert.deepEqual(sent.tools[0].function.parameters, { type: 'object', properties: { type: { type: 'string' } } });
  assert.ok(attempts.some((a) => a.key === 2 && a.outcome === 'first_token'));
});

test('Groq tool calls in fragments, then Gemini can finish the same talk', async () => {
  const bodies = [];
  const { r } = await run(async (url, init) => {
    const b = JSON.parse(init.body);
    bodies.push([isGroq(url), b]);
    if (isGroq(url)) {
      return b.messages.length > 2 ? new Response('too large', { status: 413 }) : sse([
        oa({ tool_calls: [{ index: 0, id: 'z', function: { name: 'one', arguments: '{"a"' } }] }),
        oa({ tool_calls: [{ index: 0, function: { arguments: ':1}' } }, { index: 1, function: { name: 'two', arguments: '' } }] }),
      ]);
    }
    return sse([chunk({ text: 'শেষ' })]);
  }, { backup: { ...GROQ, first: true }, hedgeMs: 1000, runTool: async (c) => c });
  assert.equal(r.text, 'শেষ');
  const again = bodies[1][1].messages;
  assert.deepEqual(again[2].tool_calls.map((c) => c.id), ['call_1_0', 'call_1_1']);
  assert.equal(again[3].tool_call_id, 'call_1_0');
  assert.equal(again[3].content, '{"name":"one","args":{"a":1}}');
  const gem = bodies.at(-1)[1].contents;
  assert.equal(gem[1].parts[0].thoughtSignature, 'skip_thought_signature_validator');
});

test('repair and speed test speak to Groq in its own format', async () => {
  const f = async (url, init) => {
    assert.ok(isGroq(url));
    assert.equal(JSON.parse(init.body).response_format.type, 'json_object');
    return Response.json({ choices: [{ message: { content: '{"items":[{"taka":2500,"kind":"EXPENSE"},{"taka":1,"kind":"INCOME"}]}' } }] });
  };
  const d = await askJson('openai/gpt-oss-120b', GROQ.key, 'S', [{ role: 'user', parts: [{ text: 'q' }] }], f, 500);
  assert.equal(scoreSamples(d), 1);
  assert.equal(scoreSamples(null), 0);
  await assert.rejects(askJson('m', GROQ.key, 'S', [], async () => new Response('bad key', { status: 401 }), 500), (e) => e.status === 401);
});

test('short list keeps used and mentioned categories, same codes', () => {
  assert.match(context().short, /E1=বাজার/);
  assert.doesNotMatch(context().short, /I1=বেতন/);
  assert.match(context({ question: 'বেতনের টাকা পেলাম' }).short, /I1=বেতন/);
  assert.match(context().snap, /I1=বেতন/);
});

test('months roll over the year', () => {
  assert.equal(shiftMonth('2027-01', -1), '2026-12');
  assert.equal(shiftMonth('2026-12', 1), '2027-01');
});
