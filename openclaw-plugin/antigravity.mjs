// OpenClaw launches this local CLI adapter once per user-approved turn.
// Only the official agy program sees its Google login. No OAuth forwarding.
import { spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { isAbsolute } from 'node:path';
import { pathToFileURL } from 'node:url';

const idPattern = /^[\w.-]{2,100}$/;
const allowedEfforts = new Set(['low', 'medium', 'high']);

/**
 * Extract an optional validated `<!--ca-effort:low|medium|high-->` header sent
 * by Creator Agent's Auto thinking router and strip it before reaching agy.exe.
 */
export function parseEffortPrefix(rawPrompt) {
  const m = String(rawPrompt ?? '').match(/^\s*<!--ca-effort:(low|medium|high)-->\s*/i);
  if (!m) return { effort: undefined, prompt: String(rawPrompt ?? '') };
  const effort = m[1].toLowerCase();
  return {
    effort: allowedEfforts.has(effort) ? effort : undefined,
    prompt: String(rawPrompt).slice(m[0].length),
  };
}

export function invocation(argv, env, effortOverride) {
  const exe = argv[0];
  const option = (key) => argv.includes(key) ? argv[argv.indexOf(key)+1] : undefined;
  const model = option('--model');
  const session = option('--conversation');
  if (!exe || !isAbsolute(exe) || !model || !idPattern.test(model) || model.startsWith('-') ||
      (argv.includes('--conversation') && !/^[\w-]{8,128}$/.test(session ?? ''))) throw Error('Invalid model or session.');
  const clean = Object.fromEntries(Object.entries(env).filter(([k]) =>
      /^(?:PATH|PATHEXT|SYSTEMROOT|WINDIR|COMSPEC|PROGRAMDATA|PROGRAMFILES(?:\(X86\))?|USERPROFILE|HOMEDRIVE|HOMEPATH|APPDATA|LOCALAPPDATA|TEMP|TMP|USERNAME|USERDOMAIN|COMPUTERNAME|LANG|OS|SYSTEMDRIVE|PROCESSOR_ARCHITECTURE)$/i.test(k)));
  const deny = ['command','unsandboxed','read_file','write_file','mcp','read_url','execute_url'].map(n => n+'(*)');
  const args = ['--mode','plan','--disable-slash-commands','--settings',JSON.stringify({permissions:{deny}}),
    '--input-format','stream-json','--output-format','stream-json','--model',model];
  if (typeof effortOverride === 'string' && allowedEfforts.has(effortOverride)) {
    args.push('--effort', effortOverride);
  }
  if (session) args.push('--conversation', session);
  return {exe, args, clean};
}

export async function run() {
  let rawPrompt = '';
  process.stdin.setEncoding('utf8');
  for await (const part of process.stdin) {
    rawPrompt += part;
    if (rawPrompt.length > 300000) throw Error();
  }
  if (!rawPrompt.trim()) throw Error();
  const { effort, prompt } = parseEffortPrefix(rawPrompt);
  const {exe,args,clean} = invocation(process.argv.slice(2),process.env,effort);
  const child = spawn(exe, args, {env:clean, windowsHide:true, shell:false, stdio:['pipe','pipe','ignore']});
  const done = new Promise(resolve => {
    child.once('error',()=>resolve(-1));
    child.once('close',resolve);
  });
  const stop = () => child.kill();
  const timeout = setTimeout(stop, 150000);
  process.once('SIGTERM', stop);
  process.once('SIGINT', stop);
  child.stdin.on('error',stop);
  const isResume = args.includes('--conversation');
  const banner = isResume
    ? 'Creator Agent studio (OpenClaw). Use ```creator-tool```/```creator-action``` only when tools or workspace updates are needed. Cite verified facts only.'
    : 'Creator Agent studio (OpenClaw). Direct shell/publish tools are disabled; emit ```creator-tool```/```creator-action``` blocks when Workspace context enables them. Use verified facts only.';
  child.stdin.end(JSON.stringify({event:'user',message:{content: banner + '\n\n' + prompt}})+'\n');
  let response, conversation;
  try {
    for await (const line of createInterface({input: child.stdout,crlfDelay:Infinity})) {
      if (!line.trim()) continue;
      let item;
      try {item = JSON.parse(line);} catch {continue;}
      if (item.event==='init' || item.event==='result') {
        conversation = item.conversation_id ?? item.result?.conversation_id ?? conversation;
      }
      if (item.event === 'result' && !/error|fail|cancel/i.test(item.result?.status ?? '')) response = item.result?.response;
    }
    if (await done !== 0 || typeof response!=='string' || !response.trim()) throw Error();
    const output={response:response.trim()};
    if (/^[\w-]{8,128}$/.test(conversation ?? '')) output.session_id=conversation;
    process.stdout.write(JSON.stringify(output)+'\n');
  } finally {
    clearTimeout(timeout);
    if (child.exitCode===null) stop();
  }
}
if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  run().catch(()=>{
    console.error('Antigravity could not complete this request. Check the Google sign-in, selected model and plan limits in Models.');
    process.exitCode=1;
  });
}
