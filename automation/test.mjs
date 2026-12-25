import test from 'node:test';
import assert from 'node:assert/strict';
import {verifyKey,readPassword,inspect,verifySigner,isNew,validateRun,validateArtifact,publish} from './release.mjs';
import {mkdtempSync,rmSync,writeFileSync,readFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
const repo={id:1509229905,full_name:'jonathanjoelneptune/hello-me'};
const run={id:123,workflow_id:468220401,path:'.github/workflows/android-preview.yml',run_number:10,event:'push',head_branch:'main',status:'completed',conclusion:'success',head_sha:'a'.repeat(40),repository:repo,head_repository:repo};
const hash=data=>'sha256:'+createHash('sha256').update(data).digest('hex');
const art={id:4,name:'Hello-me-disposable-preview',expired:false,size_in_bytes:3,digest:hash('abc'),workflow_run:{id:run.id,head_sha:run.head_sha,head_branch:run.head_branch,head_repository_id:repo.id,repository_id:repo.id}};
test('only approved workflow and artifact',()=>{
 assert.equal(validateRun(run),20);
 for(const change of [{head_branch:'android/offline-preview'},{event:'pull_request'},{head_repository:{}},{workflow_id:9},{conclusion:'failure'},{run_number:8}])assert.throws(()=>validateRun({...run,...change}));
 validateArtifact(art,run);
 for(const change of [{expired:true},{digest:null},{workflow_run:{}},{size_in_bytes:99999999}])assert.throws(()=>validateArtifact({...art,...change},run));
});
test('package, version, debuggability, signer and rollback checks',()=>{
 const s="package: name='com.neptune.hellome.preview' versionCode='20' versionName='0.04.3.20'";
 assert.equal(inspect(s,20),'0.04.3.20');
 for(const bad of [s+' application-debuggable',s.replace('20','22'),s.replace('neptune','test')])assert.throws(()=>inspect(bad,20));
 const cert='Signer #1 certificate SHA-256 digest: '+'b'.repeat(64);
 verifySigner(cert,'b'.repeat(64));assert.throws(()=>verifySigner(cert,'a'.repeat(64)));
 assert.throws(()=>verifySigner(cert+'\n'+cert,'b'.repeat(64)));
 assert(!isNew(20,20,18)&&!isNew(20,18,22)&&isNew(22,20,20));
});
test('corruption and duplicate handling precede password access',()=>{
 const root=mkdtempSync(join(tmpdir(),'publisher-'));
 try{
  const pin=join(root,'pin');writeFileSync(pin,'a'.repeat(64));
  let current=[],asked=false;
  const api=url=>url.endsWith('/HelloMeAndroid')?{id:1511683132,full_name:'jonathanjoelneptune/HelloMeAndroid',permissions:{push:true},visibility:'public'}:
   url.includes('/runs?')?{workflow_runs:[run]}:url.includes('/contents/')?{sha:'2ad47e84c90c6b892acb17ed424f8588afa72bc3'}:url.endsWith('/artifacts')?{artifacts:[art]}:current;
  const options={root,api,gh:()=>Buffer.from('bad'),config:{pin},password:()=>{asked=true}};
  for(const status of ['queued','in_progress','completed']){
    const newer={...run,run_number:11,id:124,status,conclusion:status==='completed'?'failure':null};
    const latest=url=>{
      if(!url.includes('/runs?'))return api(url);
      assert(url.includes('branch=main&event=push')&&!url.includes('status=success'));
      return {workflow_runs:[run,newer]};
    };
    if(status==='completed')assert.throws(()=>publish({...options,api:latest}),/unsuccessful workflow/);
    else assert.match(publish({...options,api:latest}),/Waiting/);
    assert(!asked);
  }
  assert.throws(()=>publish(options),/digest mismatch/);
  current=[{tag_name:'android-build-20'}];assert.match(publish(options),/Up to date/);assert(!asked);
 }finally{rmSync(root,{recursive:true,force:true})}
});
test('Windows real APK, two signatures and private draft to public publication simulation',{skip:!process.env.TEST_APK_ZIP},()=>{
 const root=mkdtempSync(join(tmpdir(),'signer kit '));
 const env=process.env;
 try{
  const zip=readFileSync(env.TEST_APK_ZIP);
  let current=[],uploads=0;
  const api=url=>url.endsWith('/HelloMeAndroid')?{id:1511683132,full_name:'jonathanjoelneptune/HelloMeAndroid',permissions:{push:true},visibility:'public'}:
    url.includes('/runs?')?{workflow_runs:[run]}:url.includes('/contents/')?{sha:'2ad47e84c90c6b892acb17ed424f8588afa72bc3'}:
    url.endsWith('/artifacts')?{artifacts:[{...art,digest:hash(zip),size_in_bytes:zip.length}]}:url.endsWith('/latest')?current[0]:current;
  const gh=args=>{
    if(args[0]==='api')return zip;
    if(args[1]==='create'){
      assert(args.includes('--draft'));assert.equal(args[2],'android-build-20');
      assert.equal(args.filter(x=>x.endsWith('.apk')).length,1);
      const data=readFileSync(args[3]);uploads++;
      current=[{draft:true,tag_name:args[2],assets:[{name:'Hello-me.apk',digest:hash(data)}]}];
    }else{assert.equal(args[1],'edit');assert(args.includes('--latest'));current[0].draft=false}
  };
  const config={pin:env.TEST_APK_PIN,tools:env.TEST_APK_TOOLS,java:env.TEST_APK_JAVA,key:env.TEST_APK_KEY};
  const options={config,api,gh,root,ps:'powershell.exe',password:()=>readPassword('powershell.exe',env.TEST_APK_DIR)};
  verifyKey(config,options.password());
  assert.match(publish(options),/Published build 20/);
  assert.match(publish(options),/Up to date/);
  assert.equal(uploads,1);assert.equal(current[0].draft,false);
 }finally{rmSync(root,{recursive:true,force:true})}
});
