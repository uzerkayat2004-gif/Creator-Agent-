"""Stand-in for the Google and ChatGPT programs, used by engine_test.dart."""
import json
import os
import sys
import time
import urllib.request

args = sys.argv[1:]
log = os.environ['FAKE_PROVIDER_LOG']


def note(kind, **data):
    with open(log, 'a', encoding='utf8') as f:
        f.write(json.dumps({'kind': kind, 'pid': os.getpid(), **data}) + '\n')


def say(item):
    print(json.dumps(item), flush=True)


def use_tool(text):
    """Calls a tool over MCP the way each real program is configured to."""
    if 'exec' in args:
        url = next(a for a in args if a.startswith('mcp_servers.creator.url=')).split('=', 1)[1].strip('"')
        auth = 'Bearer ' + os.environ['CREATOR_TOOLS_KEY']
    else:
        with open('.agents/mcp_config.json', encoding='utf8') as f:
            server = json.load(f)['mcpServers']['creator']
        url, auth = server['serverUrl'], server['headers']['Authorization']
    name = text.split('use tool ')[1].split()[0]
    body = {'jsonrpc': '2.0', 'id': 1, 'method': 'tools/call', 'params': {'name': name, 'arguments': {}}}
    request = urllib.request.Request(url, json.dumps(body).encode(),
                                     {'Authorization': auth, 'Content-Type': 'application/json'})
    with urllib.request.urlopen(request, timeout=10) as reply:
        return json.load(reply)['result']['content'][0]['text']


note('start', args=args)
if 'exec' in args:
    prompt = sys.stdin.read()
    note('prompt', text=prompt)
    say({'type': 'thread.started', 'thread_id': 'codex-thread-1'})
    if 'signed out' in prompt:
        say({'type': 'turn.failed', 'error': {'message': 'Not logged in. Run codex login'}})
        sys.exit(1)
    answer = use_tool(prompt) if 'use tool' in prompt else 'Hello from ChatGPT'
    say({'type': 'item.completed', 'item': {'type': 'agent_message', 'text': answer}})
    say({'type': 'turn.completed'})
    sys.exit(0)

chat = args[args.index('--conversation') + 1] if '--conversation' in args else 'google-chat-1'
if chat == 'lost-conversation':
    sys.stderr.write('conversation lost-conversation not found\n')
    sys.exit(1)
say({'event': 'init', 'conversation_id': chat})
turn = 0
for line in sys.stdin:
    text = json.loads(line)['message']['content']
    note('prompt', text=text)
    turn += 1
    if 'crash' in text:
        sys.exit(3)
    if 'wait' in text:
        time.sleep(60)
    if 'quota' in text:
        say({'event': 'result', 'result': {'status': 'ERROR', 'error': 'RESOURCE_EXHAUSTED quota'}})
        continue
    if 'use tool' in text:
        say({'event': 'result', 'result': {'conversation_id': chat, 'status': 'SUCCESS', 'response': use_tool(text)}})
        continue
    say({'event': 'step_update', 'step_update': {'step_index': 1, 'text_delta': 'Let me look. '}})
    say({'event': 'step_update', 'step_update': {'step_index': 3, 'text_delta': 'Reply '}})
    time.sleep(0.15)
    say({'event': 'step_update', 'step_update': {'step_index': 3, 'text_delta': str(turn)}})
    say({'event': 'result', 'result': {'conversation_id': chat, 'status': 'SUCCESS', 'response': f'Reply {turn}'}})
