#!/usr/bin/env python3
"""Rootless Podman lifecycle, no Compose provider or container socket required."""
import argparse, json, os, secrets, subprocess, time, urllib.request
from pathlib import Path
ROOT = Path(__file__).resolve().parents[1]
os.chdir(ROOT)
NAMES = ['edge-simulator','livebook','platform','python-worker','rust-worker','db']
def pod(*args, capture=False, check=True):
    return subprocess.run(['podman', *args], check=check, text=True, stdout=subprocess.PIPE if capture else None).stdout
def envfile():
    path=ROOT/'.env'
    if not path.exists():
        data={k:secrets.token_urlsafe(36) for k in ['POSTGRES_PASSWORD','REPRINT_ADMIN_TOKEN','REPRINT_WORKER_TOKEN','LIVEBOOK_PASSWORD']}
        data.update(REPRINT_BIND='127.0.0.1',REPRINT_PORT='8080',REPRINT_API_PORT='4000',REPRINT_IFRAME_PORT='8082')
        fd=os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
        with os.fdopen(fd,'w') as f: f.write(''.join(f'{k}={v}\n' for k,v in data.items()))
    return dict(line.split('=',1) for line in path.read_text().splitlines() if line and not line.startswith('#'))
def exists(kind, name):
    return subprocess.run(['podman',kind,'exists',name],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL).returncode == 0
def start(name, image, options=(), command=()):
    name='reprint-'+name
    if exists('container',name):
        pod('start',name); return
    pod('run','-d','--name',name,'--label','io.reprint.project=foundation','--restart=unless-stopped',*options,image,*command)
def wait(url):
    for _ in range(90):
        try:
            with urllib.request.urlopen(url,timeout=2) as r:
                if r.status == 200:return
        except OSError:pass
        time.sleep(1)
    raise SystemExit('Service did not become ready: '+url)
def build():
    subprocess.run(['python3','scripts/module_manifest.py'],check=True)
    for name,file,context in [('platform','platform/Containerfile','platform'),('python','runner/Containerfile.python','.'),('rust','runner/Containerfile.rust','.'),('edge','edge/Containerfile','.'),('livebook','livebook/Containerfile','livebook')]:
        pod('build','-t','localhost/reprint-'+name+':dev','-f',file,context)
def up():
    env=envfile()
    for net in ['front','db','python','rust']:
        name='reprint-'+net
        if not exists('network',name):pod('network','create',*(['--internal'] if net!='front' else []),name)
    for volume in ['pgdata','livebook']:
        if not exists('volume','reprint-'+volume):pod('volume','create','reprint-'+volume)
    start('db','docker.io/library/postgres:17',[
        '--network','reprint-db','--network-alias','db','-e','POSTGRES_DB=reprint','-e','POSTGRES_USER=reprint',
        '-e','POSTGRES_PASSWORD='+env['POSTGRES_PASSWORD'],'-v','reprint-pgdata:/var/lib/postgresql/data',
        '--health-cmd','pg_isready -U reprint -d reprint','--health-interval','5s','--memory','512m'])
    for _ in range(60):
        if subprocess.run(['podman','exec','reprint-db','pg_isready','-U','reprint','-d','reprint'],stdout=subprocess.DEVNULL).returncode==0:break
        time.sleep(1)
    else: raise SystemExit('PostgreSQL not ready')
    for lang in ['python','rust']:
        # Rust compiles user code inside the container: /tmp must allow exec; the container is the sandbox boundary.
        tmpfs='/tmp:rw,noexec,nosuid,size=32m,mode=1777' if lang=='python' else '/tmp:rw,nosuid,size=256m,mode=1777'
        isolation=['--read-only','--cap-drop=ALL','--security-opt=no-new-privileges','--cpus','1',
            '--pids-limit','64' if lang=='python' else '128','--memory','384m' if lang=='python' else '1g','--tmpfs',tmpfs]
        start(lang+'-worker','localhost/reprint-'+lang+':dev',[
            '--network','reprint-'+lang,'--network-alias',lang+'-worker','-e','REPRINT_WORKER_TOKEN='+env['REPRINT_WORKER_TOKEN'],*isolation])
    start('platform','localhost/reprint-platform:dev',[
        '--network','reprint-front','--network','reprint-db','--network','reprint-python','--network','reprint-rust','--network-alias','platform',
        '-e','DATABASE_URL=ecto://reprint:'+env['POSTGRES_PASSWORD']+'@db/reprint',
        '-e','REPRINT_ADMIN_TOKEN='+env['REPRINT_ADMIN_TOKEN'],'-e','REPRINT_WORKER_TOKEN='+env['REPRINT_WORKER_TOKEN'],
        '-p',env['REPRINT_BIND']+':'+env['REPRINT_API_PORT']+':4000',
        '--cap-drop=ALL','--security-opt=no-new-privileges','--memory','768m','--pids-limit','256'])
    pod('run','--rm','--user','0:0','-v','reprint-livebook:/data','docker.io/library/python:3.13-slim','python3','-c',"import os; os.makedirs('/data/notebooks',exist_ok=True); os.makedirs('/data/state',exist_ok=True); [os.chown(p,10001,10001) for p in ['/data','/data/notebooks','/data/state']]")
    start('livebook','localhost/reprint-livebook:dev',[
        '--network','reprint-front','--network-alias','livebook','--user','10001:10001',
        '-p',env['REPRINT_BIND']+':'+env['REPRINT_PORT']+':8080',
        '-p',env['REPRINT_BIND']+':'+env['REPRINT_IFRAME_PORT']+':8082',
        '-e','ERL_FLAGS=+S 4:4','-e','LIVEBOOK_IP=0.0.0.0','-e','LIVEBOOK_IFRAME_PORT=8082',
        '-e','LIVEBOOK_PASSWORD='+env['LIVEBOOK_PASSWORD'],
        '-e','LIVEBOOK_HOME=/data/notebooks','-e','LIVEBOOK_DATA_PATH=/data/state','-e','HOME=/data',
        '-e','REPRINT_SERVER_URL=http://platform:4000',
        '-e','REPRINT_ADMIN_TOKEN='+env['REPRINT_ADMIN_TOKEN'],
        '-v','reprint-livebook:/data:U','-v',str(ROOT/'livebook/kino_reprint')+':/opt/kino_reprint:ro',
        '-v',str(ROOT/'notebooks')+':/seed:ro',
        '--cap-drop=ALL','--security-opt=no-new-privileges','--memory','2g','--pids-limit','512'],
        ['sh','-c','mkdir -p /data/notebooks /data/state; for file in /seed/*.livemd; do target=/data/notebooks/${file##*/}; [ -e "$target" ] || cp "$file" "$target"; done; exec /app/bin/server'])
    url='http://127.0.0.1:'+env['REPRINT_PORT']
    wait('http://127.0.0.1:'+env['REPRINT_API_PORT']+'/health')
    wait(url+'/')
    print('Reprint ready (Livebook): '+url+' | API: http://127.0.0.1:'+env['REPRINT_API_PORT'])
def simulator():
    env=envfile(); path=ROOT/'.edge.env'
    if not path.exists():
        request=urllib.request.Request('http://127.0.0.1:'+env['REPRINT_API_PORT']+'/api/devices',data=json.dumps({'name':'Labor-Pi · Simulator','kind':'simulator'}).encode(),headers={'Authorization':'Bearer '+env['REPRINT_ADMIN_TOKEN'],'Content-Type':'application/json'})
        with urllib.request.urlopen(request) as r: data=json.load(r)
        fd=os.open(path,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
        with os.fdopen(fd,'w') as f:f.write('REPRINT_SERVER_URL=http://platform:4000\nREPRINT_EDGE_MODE=simulation\nREPRINT_DEVICE_ID='+data['device']['id']+'\nREPRINT_DEVICE_TOKEN='+data['token']+'\n')
    start('edge-simulator','localhost/reprint-edge:dev',['--network','reprint-front','--env-file',str(path),'--read-only','--cap-drop=ALL','--security-opt=no-new-privileges','--memory','64m','--pids-limit','32'])
def down():
    for name in NAMES:
        if exists('container','reprint-'+name):pod('stop','-t','10','reprint-'+name)
def recreate():
    down()
    for name in NAMES:
        if exists('container','reprint-'+name):pod('rm','reprint-'+name)
    up()
if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__);parser.add_argument('action',choices=['init','build','up','down','recreate','simulator','status'])
    action=parser.parse_args().action
    if action=='init':envfile();print('Local .env ready (mode 0600).')
    elif action=='status':pod('ps','-a','--filter','label=io.reprint.project=foundation','--format','table {{.Names}}\t{{.Status}}\t{{.Ports}}')
    else:globals()[action]()
