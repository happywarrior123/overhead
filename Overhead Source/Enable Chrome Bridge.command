#!/bin/zsh
set -eu
cd "$(dirname "$0")"
executable="$(cd ../Overhead.app/Contents/MacOS && pwd)/Overhead"
export FINCH_BINARY="$executable"
python3 - <<'PY'
from pathlib import Path
import os,json
extension=Path('Browser/extension-id.txt').read_text().strip()
dest=Path.home()/'Library/Application Support/Google/Chrome/NativeMessagingHosts'
dest.mkdir(exist_ok=True,parents=True)
(dest/'local.finch.bridge.json').write_text(json.dumps(dict(name='local.finch.bridge',description='Overhead local player bridge',path=os.environ['FINCH_BINARY'],type='stdio',allowed_origins=['chrome-extension://'+extension+'/'])))
print('In chrome://extensions enable Developer mode, choose Load unpacked and select:')
print(Path('Browser').resolve())
PY
