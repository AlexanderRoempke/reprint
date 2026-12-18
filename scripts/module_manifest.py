"""Record admitted module source versions in the platform image."""
import hashlib,json
from pathlib import Path
root=Path(__file__).resolve().parents[1]
registry={}
for language, files in {'python':['modules/python/main.py'], 'rust':['modules/rust/Cargo.toml','modules/rust/Cargo.lock','modules/rust/src/main.rs']}.items():
    digest=hashlib.sha256()
    for file in files:
        digest.update(file.encode());digest.update((root/file).read_bytes())
    registry[language+'.mean']={'language':language,'source_sha256':digest.hexdigest(),'protocol':1}
(root/'platform/priv/modules.json').write_text(json.dumps(registry,indent=2)+'\n')
