import test, { beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { handle, mintInstallToken } from '../src/handler.mjs';
import { loadStore, saveStore } from '../src/store.mjs';
import { enqueueJob, pairStart, pairComplete, pairRemove, listJobs, runWorker, workerTick } from '../src/sync.mjs';
import { syncErase } from '../src/shared.mjs';
import { researchTick, cancelResearch } from '../src/research.mjs';

const original = globalThis.fetch;
let folder, now, calls;
const ok = () => Response.json({ query: { search: [
  { title: 'Roman bridge', pageid: 111, snippet: '<b>Stone</b> arches', url: 'https://elsewhere.invalid/' },
  { title: 'Duplicate', pageid: 111 }, { title: 'No ID' },
] } });
const request = (extra = {}) => ({
  kind: 'research', consent: 'public-wikipedia', requestId: 'topic-check-01',
  payload: {query: 'Roman bridges', runAt: now, draft: 'never transfer'}, ...extra,
});
const job = () => listJobs('owner').jobs[0];
const tool = async (name, args) => JSON.parse((await handle({
  method: 'POST', url: '/v1/tool', headers: { authorization: 'Bearer ' + mintInstallToken('owner') },
  body: { tool: name, args },
})).body);

beforeEach(() => {
  now = Date.now();
  calls = [];
  folder = mkdtempSync(join(tmpdir(), 'creator-research-'));
  process.env.GATEWAY_DATA_DIR = folder;
  process.env.GATEWAY_RESEARCH = '1';
  process.env.GATEWAY_WORKER = '1';
  process.env.EXA_API_KEY = 'test-unused';
  globalThis.fetch = async (url, opts) => { calls.push({url,opts}); return ok(); };
});
afterEach(() => {
  globalThis.fetch = original;
  rmSync(folder, {recursive:true,force:true});
});

test('authenticated queue to persistent result, consent and fixed endpoint only', async () => {
  process.env.GATEWAY_RESEARCH = '0';
  assert.equal((await tool('job_enqueue',request())).ok,false);
  process.env.GATEWAY_RESEARCH = '1';
  assert.equal((await tool('job_enqueue',request({ consent: '' }))).ok,false);
  assert.equal((await tool('job_enqueue',request({payload:{query:'token=secret',runAt:now}}))).ok,false);
  const first = await tool('job_enqueue',request());
  assert.equal(first.ok,true);
  assert.equal(first.jobStatus,'queued');
  assert.equal((await tool('job_enqueue',request())).id,first.id);
  assert.equal((await tool('job_enqueue',request({payload:{query:'Other',runAt:now}}))).ok,false);
  assert.equal(workerTick().ran,0);
  assert.equal((await runWorker()).ran,1);
  assert.equal((await runWorker()).ran,0);
  assert.equal(calls.length,1);
  assert.equal(new URL(calls[0].url).origin,'https://en.wikipedia.org');
  assert.equal(new URL(calls[0].url).searchParams.get('srsearch'),'Roman bridges');
  assert.equal(calls[0].opts.redirect,'error');
  const rows = (await tool('job_list',{})).jobs;
  assert.equal(rows.length,1);
  assert.equal(rows[0].status,'completed');
  assert.equal(rows[0].result.untrusted,true);
  assert.deepEqual(rows[0].result.results,[{title:'Roman bridge',url:'https://en.wikipedia.org/?curid=111',excerpt:'Stone arches'}]);
  assert.doesNotMatch(JSON.stringify([rows,calls]),/never transfer|test-unused/);
});

test('scheduling, duplicate ticks, unlink and private device scope', async () => {
  const due = now + 3600000;
  const args = request({payload:{query:'Roman roads',runAt:due}});
  const queued = enqueueJob(args,'owner');
  assert.equal(await researchTick({now}),0);
  const pair = pairStart({},'owner');
  pairComplete({code:pair.code},'phone');
  assert.equal(listJobs('phone').jobs.length,0);
  assert.equal(enqueueJob(args,'phone').ok,false);
  assert.equal(cancelResearch('phone',queued.id).ok,false);
  assert.equal(listJobs('other').jobs.length,0);
  await Promise.all([researchTick({now:due}),researchTick({now:due})]);
  assert.equal(calls.length,1);
  pairRemove('owner');
  assert.equal(job(),undefined);
});

test('cancel and erase during network I/O cannot resurrect results', async () => {
  for (const erase of [false,true]) {
    let finish;
    globalThis.fetch = () => new Promise(resolve => {finish=resolve;});
    const id = enqueueJob(request(),'owner').id;
    const flight = researchTick({now});
    assert.equal(job().status,'running');
    if (erase) syncErase('owner');
    else assert.equal((await tool('research_cancel',{id})).ok,true);
    finish(ok());
    await flight;
    if (erase) assert.equal(job(),undefined);
    else {
      assert.equal(job().status,'cancelled');
      assert.equal(job().result,undefined);
      syncErase('owner');
    }
  }
});

test('recover interrupted lease once, cap retries, never manufacture evidence', async () => {
  enqueueJob(request(),'owner');
  const store = loadStore();
  Object.assign(store.jobs[0],{status:'running',attempts:1,leaseUntil:now+500});
  saveStore(store);
  assert.equal(await researchTick({now}),0);
  assert.equal(await researchTick({now:now+600}),1);
  assert.equal(job().attempts,2);
  assert.equal(job().status,'completed');
  syncErase('owner');
  globalThis.fetch = async () => new Response('temporarily down',{status:503});
  enqueueJob(request(),'owner');
  await researchTick({now});
  assert.equal(job().status,'queued');
  assert.equal(await researchTick({now:now+50000}),0);
  await researchTick({now:now+60001});
  assert.equal(job().status,'failed');
  assert.equal(job().result.results,undefined);
  assert.equal(await researchTick({now:now+120000}),0);
  await researchTick({now:now+8*86400000});
  assert.equal(job(),undefined);
});

test('no backlog burst, late work expires and briefs never evict pending research', async () => {
  for(let n=0;n<6;n++) {
    assert.equal(enqueueJob(request({requestId:'topic-check-'+n}),'owner').ok,n<5);
  }
  const store=loadStore();
  for(let i=0;i<201;i++) store.jobs.push({kind:'brief',status:'queued',installId:'b'});
  saveStore(store);
  assert.equal(workerTick().ran,201);
  assert.equal(listJobs('owner').jobs.length,5);
  await researchTick({now});
  assert.equal(calls.length,1);
  await researchTick({now:now+3600001});
  assert.equal(calls.length,1);
  assert.equal(listJobs('owner').jobs.filter(j=>j.status==='failed').length,4);
});
