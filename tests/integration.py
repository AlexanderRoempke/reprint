#!/usr/bin/env python3
"""Real HTTP + PostgreSQL + Podman integration tests; never contacts hardware."""
import json, subprocess, time, unittest, urllib.request, urllib.error, uuid
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
env=dict(line.split('=',1) for line in (ROOT/'.env').read_text().splitlines() if line and not line.startswith('#'))
URL='http://127.0.0.1:'+env.get('REPRINT_API_PORT','4000')
LIVEBOOK_URL='http://127.0.0.1:'+env['REPRINT_PORT']
TOKEN=env['REPRINT_ADMIN_TOKEN']
def request(path, body=None, token=TOKEN):
    req=urllib.request.Request(URL+path,data=None if body is None else json.dumps(body).encode(),headers={'Content-Type':'application/json','Authorization':'Bearer '+token})
    try:
        with urllib.request.urlopen(req,timeout=15) as r:return r.status,json.load(r)
    except urllib.error.HTTPError as e:
        try:return e.code,json.load(e)
        except ValueError:return e.code,{}
def pod(*args):subprocess.run(['podman',*args],check=True,stdout=subprocess.DEVNULL)
class Integration(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        for lang in ['python','rust']:
            name='reprint-'+lang+'-worker'
            if subprocess.run(['podman','inspect','-f','{{.State.Running}}',name],capture_output=True,text=True).stdout.strip()!='true':
                pod('start',name)
            module=lang+'.mean'
            for _ in range(60):
                if request('/api/modules/'+module+'/execute',{'values':[1]})[0]==200:break
                time.sleep(0.5)
            else:raise SystemExit('Worker not ready at suite start: '+module)
    def plan(self, module='rust.mean', name=None):
        code,p=request('/api/plans',{'name':name or 'Test '+str(uuid.uuid4()),'module':module,'values':[2,4,6]})
        self.assertEqual(code,201,p);return p
    def wait_worker(self, module='rust.mean', timeout=30):
        for _ in range(timeout*2):
            if request('/api/modules/'+module+'/execute',{'values':[1]})[0]==200:return
            time.sleep(0.5)
        self.fail('Worker did not become ready: '+module)
    def test_authentication(self):
        self.assertEqual(request('/api/plans',token='bad')[0],401)
        self.assertEqual(request('/health',token='')[0],200)
    def test_livebook_is_the_front_page(self):
        with urllib.request.urlopen(LIVEBOOK_URL+'/',timeout=15) as r:
            self.assertEqual(r.status,200)
            self.assertIn(b'Livebook',r.read())
    def test_python_and_native_rust_equivalent(self):
        results=[]
        for module in ['python.mean','rust.mean']:
            p=self.plan(module);code,r=request('/api/plans/'+p['id']+'/run',{})
            self.assertEqual(code,201,r);self.assertEqual(r['status'],'succeeded',r)
            self.assertEqual(r['output'],{'mean':4.0,'count':3});results.append(r['output'])
        self.assertEqual(*results)
    def test_rust_code_execution(self):
        code,r=request('/api/rust/run',{'source':'fn main(){println!("mean={}",4.0);}'})
        self.assertEqual(code,200,r);self.assertEqual(r['status'],'ok',r);self.assertIn('mean=4',r['stdout'])
        code,r=request('/api/rust/run',{'source':'fn main( {'})
        self.assertEqual(code,200,r);self.assertEqual(r['status'],'compile_error',r);self.assertTrue(r['stderr'])
        code,r=request('/api/rust/run',{'source':'fn main(){panic!("boom");}'})
        self.assertEqual(code,200,r);self.assertEqual(r['status'],'runtime_error',r);self.assertIn('boom',r['stderr'])
        for body in [{},{'source':''},{'source':3}]:
            self.assertEqual(request('/api/rust/run',body)[0],422)
    def test_trial_plan_design_and_revisions(self):
        draft={'name':'DoE '+str(uuid.uuid4()),'goal':'Rauheit Ra','factors':[{'name':'Temperatur','unit':'°C','levels':[205,215]},{'name':'Speed','unit':'mm/s','levels':[40,60]}],'replicates':2,'randomize':True,'seed':7}
        code,runs=request('/api/trial-plans/preview',draft)
        self.assertEqual(code,200,runs);self.assertEqual(len(runs),8)
        self.assertEqual({r['run'] for r in runs},set(range(1,9)))
        code,t=request('/api/trial-plans',draft)
        self.assertEqual(code,201,t);self.assertEqual(len(t['spec']['runs']),8);self.assertEqual(t['revision'],1)
        self.assertEqual(t['spec']['factors'][0]['unit'],'°C')
        self.assertEqual(request('/api/trial-plans',draft)[1]['revision'],2)
        for bad in [dict(draft,factors=[{'name':'X','levels':[]}]),dict(draft,factors=[]),dict(draft,replicates=0),dict(draft,factors=[{'name':'A','levels':[1,2]}]*7)]:
            self.assertEqual(request('/api/trial-plans',bad)[0],422)
    def test_invalid_inputs(self):
        for values in [[],[True],['2'],[1e101],[1]*1001]:
            self.assertEqual(request('/api/plans',{'name':'Invalid','module':'rust.mean','values':values})[0],422)
        self.assertEqual(request('/api/modules/not-registered/execute',{'values':[1]})[0],422)
        self.assertEqual(request('/api/plans/not-a-uuid/run',{})[0],404)
    def test_revision_is_append_only(self):
        name='Revision '+str(uuid.uuid4());first=self.plan(name=name);second=self.plan(name=name)
        self.assertEqual(second['revision'],first['revision']+1)
        plans=request('/api/plans')[1]['plans']
        self.assertEqual(next(p for p in plans if p['id']==first['id']),first)
    def test_device_credentials_are_scoped(self):
        code,d=request('/api/devices',{'name':'Test device','kind':'simulator'});self.assertEqual(code,201)
        other=request('/api/devices',{'name':'Other device','kind':'simulator'})[1]
        token=d['token'];path='/api/devices/'+d['device']['id']+'/heartbeat'
        self.assertEqual(request(path,{'mode':'simulation'},token)[0],200)
        self.assertEqual(request(path,{},'bad')[0],401)
        self.assertEqual(request('/api/devices/'+other['device']['id']+'/heartbeat',{},token)[0],401)
        self.assertEqual(request('/api/plans',token=token)[0],401)
        self.assertEqual(request(path,[],token)[0],422)
        devices=request('/api/devices')[1]['devices']
        record=next(x for x in devices if x['id']==d['device']['id'])
        self.assertIsNotNone(record['last_seen']);self.assertNotIn('token_hash',record)
    def test_worker_failure_is_recorded(self):
        p=self.plan();pod('stop','-t','1','reprint-rust-worker')
        try:
            code,r=request('/api/plans/'+p['id']+'/run',{})
            self.assertEqual(code,201);self.assertEqual(r['status'],'failed');self.assertTrue(r['error'])
        finally:
            pod('start','reprint-rust-worker')
            self.wait_worker()
    def test_z_database_and_platform_restart_persistence(self):
        p=self.plan();r=request('/api/plans/'+p['id']+'/run',{})[1]
        self.assertEqual(r['status'],'succeeded',r)
        pod('stop','-t','10','reprint-platform');pod('restart','reprint-db');pod('start','reprint-platform')
        for _ in range(60):
            try:
                if request('/health')[0]==200:break
            except OSError:pass
            time.sleep(1)
        else:self.fail('Platform did not recover')
        self.assertIn(p['id'],[x['id'] for x in request('/api/plans')[1]['plans']])
        self.assertEqual(next(x for x in request('/api/runs')[1]['runs'] if x['id']==r['id'])['output'],{'count':3,'mean':4.0})
    def test_worker_isolation(self):
        raw=subprocess.check_output(['podman','inspect','reprint-rust-worker','reprint-python-worker'],text=True)
        for c in json.loads(raw):
            self.assertTrue(c['HostConfig']['ReadonlyRootfs']);self.assertEqual(c['Config']['User'],'10001:10001')
            self.assertFalse(any('DATABASE_URL=' in e or 'REPRINT_ADMIN_TOKEN=' in e for e in c['Config']['Env']))
            self.assertFalse(c['HostConfig']['Privileged']);self.assertFalse(c['Mounts'])
        self.assertEqual(subprocess.check_output(['podman','port','reprint-db'],text=True).strip(),'')
if __name__=='__main__':unittest.main(verbosity=2)
