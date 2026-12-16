#!/usr/bin/env python3
"""Validate Flux's own Cua Driver navigation in a disposable Brave profile with local fixtures."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time

root = Path(__file__).resolve().parents[3]
app = root / 'DerivedData/Build/Products/Debug/Flux.app/Contents/MacOS/Flux'
brave = '/Applications/Brave Browser.app/Contents/MacOS/Brave Browser'


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--articles', nargs='+', choices=['codex', 'claude'],
                    help='test follow-up questions on a synthetic article using the selected subscriptions')
options = parser.parse_args()


def page(label):
    body = '<title>FluxQA '+label+'</title><style>body{font:22px -apple-system;margin:48px 12%}p{min-height:100px}</style>'
    if label == 'first':
        body += '<a href="second.html">Abrir matéria</a>'
    if options.articles:
        body += ('<article><p>Esta matéria descreve uma experiência fictícia em um laboratório de robótica de Belém.</p>'
                 '<p>A Siri recebeu um modo chamado Tucano-QZ731 para organizar coleções de minerais por cor '
                 'usando uma câmera offline. Os cientistas fizeram a experiência apenas em Belém.</p></article>')
    body += '<p>Page '+label+' — local scroll test</p>'
    return body + ''.join(f'<p>Paragraph number {i}, on the {label} page, for measuring scroll direction.</p>' for i in range(65))


def observe(process):
    def call(tool, **fields):
        assert process.poll() is None
        args = dict(fields, pid=process.pid, session="FluxPageQA")
        result = subprocess.run(['cua-driver', 'call', tool, json.dumps(args)], capture_output=True,
                                text=True, timeout=10, check=True)
        return json.loads(result.stdout)
    window = next((w for w in call('list_windows').get('windows', [])
                   if w.get('title', '').startswith('FluxQA ') and w['layer'] == 0), None)
    if not window:
        return None
    state = call('get_window_state', window_id=window['window_id'], include_screenshot=False,
                 max_elements=1300, tree_format='both', timeout_ms=1600)
    assert state['pid'] == process.pid
    positions = []
    for item in state.get('elements', []):
        match = re.search(r'Paragraph number (\d+)', str(item.get('value') or item.get('label') or ''))
        if match and item.get('frame', {}).get('h', 0) > 3:
            positions.append(int(match[1]))
    return window['title'], min(positions, default=None)


with tempfile.TemporaryDirectory(prefix='FluxPageQA-') as tmp:
    folder = Path(tmp)
    for label in ('first', 'second'):
        (folder / (label+'.html')).write_text(page(label))
    browser = subprocess.Popen([brave, '--user-data-dir='+str(folder/'user'), '--no-first-run',
                                '--disable-sync', '--disable-background-networking', '--disable-default-apps',
                                '--no-default-browser-check', '--disable-extensions', '--window-size=940,670',
                                '--window-position=180,135', '--force-renderer-accessibility', (folder/'first.html').as_uri()],
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        time.sleep(2.3)
        initial = observe(browser)
        assert initial and initial[0].startswith('FluxQA first'), initial
        env = dict(os.environ, FLUX_TEST_WORKSPACE=tmp, FLUX_ONLY_APP='com.brave.Browser',
                   FLUX_ONLY_PID=str(browser.pid), FLUX_QUIET='1')
        if options.articles:
            for provider in options.articles:
                assert browser.poll() is None
                args = [app, '--headless', '--profile', 'ArticleQA' + provider, '--brain', provider, '--first',
                        '--text', 'Sobre o que é essa matéria?',
                        '--text', 'Me fala mais sobre o que tem na Siri. Qual é o nome do modo?']
                output = subprocess.run(args, env=env, capture_output=True, text=True, timeout=90, check=True).stdout
                assert output.count('[user]') == 2 and 'QZ731' in output.split('[user]')[-1], output
                assert '[action]' not in output, output
                print('PASS article follow-up', provider, flush=True)
            raise SystemExit(0)
        assert initial[1] == 0, initial
        args = [app, '--headless', '--profile', 'PageVoiceQA']
        for phrase in ['Volta a página.', 'Clica em Abrir matéria.', 'Rola pra baixo.', 'Volta a página.',
                       'Rola pra baixo.', 'Rola pra baixo.', 'Rola pra cima.']:
            args.extend(['--text', phrase])
        output = subprocess.run(args, env=env, capture_output=True, text=True, timeout=60, check=True).stdout
        time.sleep(.6)
        end = observe(browser)
        assert output.count("[flux] Não consegui confirmar a mudança de página.") == 1, output
        assert output.count("[flux] Voltei à página anterior.") == 1, output
        assert output.count("[flux] Rolei a página para baixo.") == 3, output
        assert output.count("[flux] Rolei a página para cima.") == 1, output
        assert end and end[0].startswith('FluxQA first'), (end, output)
        if end[1] is not None:
            assert end[1] > 0, end
        print('PASS Brave scroll after Back', initial, end)
    finally:
        if browser.poll() is None:
            browser.terminate()
            browser.wait(timeout=12)
