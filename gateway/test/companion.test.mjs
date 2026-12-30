import test from 'node:test';
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { once } from 'node:events';

// A real server with disposable state. No network beyond loopback except
// when explicitly requesting the synthetic Wikipedia test.
test('Companion survives an interrupted delivery with one result and one decision', {timeout:45000}, async t => {
  const folder = mkdtempSync(join(tmpdir(),'creator-companion-'));
  const live = process.env.CA5_PUBLIC_LOOKUP === '1';
  let server, base;
  async function stop() {
    if (server && server.exitCode == null && server.signalCode == null) {
      const closed = once(server,'exit');
      server.kill();
      await closed;
    }
  }
  t.after(async () => {
    await stop();
    rmSync(folder, {recursive:true,force:true});
  });
  async function start() {
    const fixture = live ? '' : `
      globalThis.fetch = async url => {
        const u = new URL(url);
        if (u.origin !== 'https://en.wikipedia.org' || u.searchParams.get('srsearch') !== 'Roman bridges') throw new Error('Unexpected lookup');
        return Response.json({query:{search:[{title:'Roman bridge',pageid:111,snippet:'An example'}]}});
      };`;
    server = spawn(process.execPath,['--input-type=module','-e',
      fixture + 'await import(' + JSON.stringify(new URL('../src/companion.mjs', import.meta.url).href) + ');'],
      {windowsHide:true,env:{...process.env,GATEWAY_DATA_DIR:folder,PORT:'0',HOST:'0.0.0.0'}});
    const [line] = await once(server.stdout,'data',{signal:AbortSignal.timeout(10000)});
    base = line.toString().trim().split(' ').at(-1);
    assert.match(base,/^http:\/\/127\.0\.0\.1:\d+$/);
  }
  async function post(path, body, token) {
    const response = await fetch(base+path, {method:'POST',headers:{
      'content-type':'application/json',...(token ? {authorization:'Bearer '+token} : {}),
    },body:JSON.stringify(body),signal:AbortSignal.timeout(5000)});
    return response.json();
  }
  async function device() {
    const {token} = await post('/v1/install',{});
    assert.ok(token);
    return (tool,args={},requestId) => post('/v1/tool',{tool,args,requestId},token);
  }
  await start();
  const pc = await device(), phone = await device();
  const {code} = await pc('pair_start');
  assert.equal((await phone('pair_complete',{code})).ok,true);
  assert.equal((await pc('research_phone',{enabled:true})).phoneResearch,true);
  const pending = {'approval/one':{base:0,data:{revision:1,status:'pending'}}};
  await pc('sync_exchange',{push:pending});
  // Until the reconnect check below only the phone contacts the companion.
  const topic = {kind:'research',fromPhone:true,consent:'public-wikipedia',
    requestId:'public-lookup-01',payload:{query:'Roman bridges',runAt:Date.now()+1000}};
  const decision = {push:{'decision/one':{base:0,data:{revision:1,approved:true}}}};
  const submitted = await phone('job_enqueue',topic);
  assert.equal(submitted.ok,true);
  const initial = await phone('sync_exchange',decision);
  assert.ok(initial.accepted['decision/one']);
  await stop();
  await start();
  assert.equal((await phone('job_enqueue',topic)).id,submitted.id);
  const retry = await phone('sync_exchange',decision);
  assert.deepEqual(retry.accepted,initial.accepted);
  assert.equal(retry.cursor,initial.cursor);
  let result;
  for (let attempt=0;attempt<95;attempt++) {
    const {jobs} = await phone('job_list',{},'read-jobs-after-restart');
    assert.equal(jobs.length,1);
    result=jobs[0];
    if (result.status === 'completed') break;
    await new Promise(resolve=>setTimeout(resolve,250));
  }
  assert.equal(result.id,submitted.id);
  assert.equal(result.status,'completed');
  assert.equal(result.attempts,1);
  assert.ok(result.result.results.length > 0);
  t.diagnostic((live ? 'live' : 'fixture')+' source leads = '+result.result.results.length);
  const returned = await pc('sync_exchange',{});
  assert.deepEqual(Object.keys(returned.changes).sort(),['approval/one','decision/one']);
  assert.equal(returned.changes['decision/one'].data.approved,true);
  assert.equal((await pc('job_list')).jobs.length,1);
  assert.equal((await pc('research_phone',{enabled:false})).phoneResearch,false);
  assert.deepEqual((await phone('job_list',{},'read-jobs-after-restart')).jobs,[]);
  assert.equal((await phone('job_enqueue',topic)).ok,false);
});
