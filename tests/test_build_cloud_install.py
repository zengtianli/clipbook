"""Run the real install tail of build-cloud.sh against a throwaway HOME, destination and tool stubs."""
from pathlib import Path
import os
import subprocess

import pytest

SCRIPT = (Path(__file__).resolve().parents[1] / 'build-cloud.sh').read_text()
TAIL = SCRIPT[SCRIPT.index('DEST=/Applications/Clip.app'):]


def write(path, text, mode=0o755):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    path.chmod(mode)


@pytest.fixture
def install(tmp_path):
    home, dest, bin_dir = tmp_path / 'home', tmp_path / 'Applications/Clip.app', tmp_path / 'bin'
    log = tmp_path / 'log'
    (home / '.Trash').mkdir(parents=True)
    write(tmp_path / 'new/Clipbook.app/version', 'new')
    write(dest / 'version', 'old')
    for tool in ('appship', 'codesign', 'sudo'):
        write(bin_dir / tool, f'#!/bin/bash\n[ "$FAIL" != {tool} ]\n')
    write(bin_dir / 'ditto', '#!/bin/bash\n[ "$FAIL" = ditto ] && { mkdir -p "$2"; echo half > "$2/version"; exit 1; }\nexec /usr/bin/ditto "$@"\n')
    write(home / 'Dev/tools/dev/lib/tools/macapp/app_replace.py',
          'import os, sys\nopen(os.environ["LOG"], "a").write(sys.argv[1] + "\\n")\n')
    write(tmp_path / 'grade.py', 'import os, sys\nsys.exit(os.environ["FAIL"] == "grade")\n')
    write(tmp_path / 'scripts/install-cli.py', 'import os, sys\nsys.exit(os.environ["FAIL"] == "cli")\n')
    assert '/Applications' not in TAIL.replace('DEST=/Applications/Clip.app', '').replace('TestFlight/App Store', '')
    body = TAIL.replace('DEST=/Applications/Clip.app', f'DEST="{dest}"')
    write(tmp_path / 'tail.sh', f'set -euo pipefail\nAPP="{tmp_path}/new/Clipbook.app"\nGRADE="{tmp_path}/grade.py"\n{body}')

    def run(fail=''):
        env = {'PATH': f'{bin_dir}:{os.environ["PATH"]}', 'HOME': str(home), 'TMPDIR': str(tmp_path), 'LOG': str(log), 'FAIL': fail}
        done = subprocess.run(['/bin/bash', str(tmp_path / 'tail.sh')], cwd=tmp_path, env=env, capture_output=True, text=True)
        return done, (dest / 'version').read_text().strip(), log.read_text().split()
    return run


@pytest.mark.parametrize('step', ['ditto', 'appship', 'codesign', 'grade'])
def test_failure_after_stop_restores_previous_bundle_and_reopens(install, step):
    done, version, calls = install(step)
    assert done.returncode != 0
    assert version == 'old', done.stderr
    assert calls == ['stop', 'reopen']


@pytest.mark.parametrize('fail', ['', 'cli'])
def test_installed_bundle_reopens_even_if_the_command_link_fails(install, fail):
    done, version, calls = install(fail)
    assert done.returncode == 0, done.stderr
    assert version == 'new'
    assert calls == ['stop', 'reopen']
    assert ('Warning' in done.stderr) == (fail == 'cli')
