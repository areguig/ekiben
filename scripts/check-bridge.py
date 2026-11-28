#!/usr/bin/env python3
"""Exercise a real stdio bridge against a running, isolated Ekiben instance. No token argument."""
import argparse
import json
import queue
import subprocess
import threading
import time

parser = argparse.ArgumentParser()
parser.add_argument('--helper', required=True)
parser.add_argument('--ekiben-home', required=True)
parser.add_argument('--port', required=True, type=int)
parser.add_argument('--idle-seconds', type=int, default=0)
args = parser.parse_args()
process = subprocess.Popen([args.helper, 'mcp', '--home=' + args.ekiben_home, '--port=' + str(args.port)],
                           stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
messages = queue.Queue()
def read():
    for line in process.stdout:
        try: messages.put(json.loads(line))
        except Exception: messages.put({'invalid_stdout': True})
    messages.put({'closed': True})
threading.Thread(target=read, daemon=True).start()
def send(value):
    process.stdin.write(json.dumps(value) + '\n'); process.stdin.flush()
def rpc(number, method, params):
    send({'jsonrpc': '2.0', 'id': number, 'method': method, 'params': params})
    deadline = time.monotonic() + 15
    while True:
        result = messages.get(timeout=max(0.01, deadline - time.monotonic()))
        assert not result.get('invalid_stdout'), 'Bridge wrote non-JSON data to stdout'
        assert not result.get('closed'), 'Bridge closed unexpectedly'
        if result.get('id') == number:
            assert 'error' not in result, str(result)
            return result['result']
try:
    initialized = rpc(1, 'initialize', {'protocolVersion': '2025-11-25', 'capabilities': {}, 'clientInfo': {'name': 'stdio-e2e', 'version': '1'}})
    assert initialized['serverInfo']['name'] == 'ekiben'
    send({'jsonrpc': '2.0', 'method': 'notifications/initialized'})
    listing = rpc(2, 'tools/list', {})
    assert {'report', 'list_inbox', 'guide', 'add_widget'} <= {tool['name'] for tool in listing['tools']}
    result = rpc(3, 'tools/call', {'name': 'report', 'arguments': {'title': 'Bridge complete', 'source': 'stdio-e2e', 'dedupKey': 'bridge-test'}})
    assert not result.get('isError'), str(result)
    receipt = json.loads(result['content'][0]['text'])
    assert receipt['item']['report']['title'] == 'Bridge complete'
    if args.idle_seconds:
        def cpu(value):
            total = 0
            for part in value.replace('-', ':').split(':'): total = total * 60 + float(part)
            return total
        def stat():
            used, rss = subprocess.check_output(['ps', '-p', str(process.pid), '-o', 'time=,rss='], text=True).split()
            return cpu(used), int(rss) / 1024
        before, rss = stat(); started = time.monotonic()
        time.sleep(args.idle_seconds)
        after, end_rss = stat(); elapsed = time.monotonic() - started
        print(json.dumps({'bridge_pid': process.pid, 'idle_seconds': elapsed, 'main_cpu_percent_one_core': 100 * (after-before)/elapsed, 'rss_mib_before': rss, 'rss_mib_after': end_rss}))
    process.stdin.close()
    process.wait(timeout=10)
    assert process.returncode == 0, 'Bridge did not exit cleanly at stdin EOF'
    print('Stdio bridge initialize/list/report/EOF checks passed.')
finally:
    if process.poll() is None: process.kill(); process.wait()
