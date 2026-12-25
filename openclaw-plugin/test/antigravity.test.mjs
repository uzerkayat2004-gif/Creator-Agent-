import {test} from 'node:test';
import assert from 'node:assert/strict';
import {resolve} from 'node:path';
import {invocation, parseEffortPrefix} from '../antigravity.mjs';

test('Google tool keeps its own sign-in and receives no billing or Gateway keys',()=>{
  const {clean,args}=invocation([resolve('agy.exe'),'--model','gemini-helium-low','--conversation','abc12345'],{
    LOCALAPPDATA:'example',GOOGLE_API_KEY:'fixture',GEMINI_API_KEY:'fixture',
    OPENCLAW_GATEWAY_TOKEN:'fixture',CREATOR_AGENT_BRIDGE_TOKEN:'fixture',NODE_OPTIONS:'fixture'
  });
  assert.deepEqual(clean,{LOCALAPPDATA:'example'});
  assert.deepEqual(args.slice(-2),['--conversation','abc12345']);
  assert.ok(!args.includes('--dangerously-skip-permissions'));
  const denied=JSON.parse(args[args.indexOf('--settings')+1]).permissions.deny;
  for(const name of ['command','read_file','write_file','mcp'])assert.ok(denied.includes(name+'(*)'));
});
test('parseEffortPrefix allowlists low/medium/high and strips header safely',()=>{
  assert.deepEqual(parseEffortPrefix('<!--ca-effort:low-->\nhi there'),{effort:'low',prompt:'hi there'});
  assert.deepEqual(parseEffortPrefix('<!--ca-effort:high-->  research'),{effort:'high',prompt:'research'});
  assert.deepEqual(parseEffortPrefix('<!--ca-effort:max-hack-->hello'),{effort:undefined,prompt:'<!--ca-effort:max-hack-->hello'});
  const {args}=invocation([resolve('agy.exe'),'--model','gemini-helium-high'],{},'low');
  const idx=args.indexOf('--effort');
  assert.ok(idx>=0 && args[idx+1]==='low');
});
test('Reject invalid model, paths and session references',()=>{
  for(const args of [
    ['agy.exe','--model','demo'],
    [resolve('agy.exe'),'--model','--continue'],
    [resolve('agy.exe'),'--model','demo','--conversation','../../external'],
  ])assert.throws(()=>invocation(args,{}));
});
