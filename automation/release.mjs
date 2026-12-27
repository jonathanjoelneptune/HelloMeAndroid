// Only the installed copy of this file runs on the signing PC.
// GitHub supplies data and APK bytes, never signer code.
import {spawnSync} from 'node:child_process';
import {createHash,randomUUID} from 'node:crypto';
import {appendFileSync,readFileSync,writeFileSync,existsSync,mkdtempSync,rmSync,renameSync} from 'node:fs';
import {join,dirname,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';

const here=dirname(fileURLToPath(import.meta.url));
const source='jonathanjoelneptune/hello-me', target='jonathanjoelneptune/HelloMeAndroid';
const workflow=468220401, branch='main', sourceId=1509229905;
const definition='3cd93e98fb6e9beab5334050532dfb2cb0e2f53d';
const digest=data=>createHash('sha256').update(data).digest('hex');
const check=(value,message)=>{if(!value)throw Error(message)};
const safeNumber=x=>Number.isSafeInteger(x)&&x>0;
const read=p=>readFileSync(p,'utf8').replace(/^\uFEFF/,'').trim();
export function validateRun(run){
  check(run?.workflow_id===workflow && run.path==='.github/workflows/android-preview.yml' &&
    run.event==='push' && run.status==='completed' && run.conclusion==='success' &&
    run.head_branch===branch && run.repository?.id===sourceId && run.head_repository?.id===sourceId &&
    run.repository.full_name===source && run.head_repository.full_name===source &&
    /^[a-f0-9]{40}$/.test(run.head_sha) && safeNumber(run.id) && safeNumber(run.run_number),
    'Unexpected build identity or unsuccessful workflow');
  const code=run.run_number*2;
  check(code>=20&&code<=999999999,'Outside the approved build range');
  return code;
}
export function validateArtifact(a,r){
  check(a?.name==='Hello-me-disposable-preview'&&!a.expired&&safeNumber(a.id)&&
    a.workflow_run?.id===r.id&&a.workflow_run.head_sha===r.head_sha&&
    a.workflow_run.head_repository_id===sourceId&&a.workflow_run.repository_id===sourceId&&
    a.workflow_run.head_branch===branch&&safeNumber(a.size_in_bytes)&&a.size_in_bytes<80000000&&
    /^sha256:[a-f0-9]{64}$/.test(a.digest),'Unexpected, unverifiable or expired artifact');
}
function exec(exe,args,input){
  const result=spawnSync(exe,args,{windowsHide:true,input,timeout:100000,maxBuffer:85000000});
  if(result.status!==0)throw Error('Command failed: '+exe.split(/[\\/]/).pop()+' '+args[0]+' (check authentication, tools or network)');
  return result.stdout;
}
export function inspect(text,code){
  const m=text.match(/^package: name='com\.neptune\.hellome\.preview' versionCode='(\d+)' versionName='([0-9.]+)'/m);
  check(m&&Number(m[1])===code&&!text.includes('application-debuggable'),'Wrong APK package, build or debug flag');
  return m[2];
}
export function verifySigner(report,pin){
  const certs=[...report.matchAll(/^Signer #\d+ certificate SHA-256 digest: ([a-f0-9]{64})\s*$/gmi)];
  check(certs.length===1 && certs[0][1].toLowerCase()===pin.toLowerCase(),'Certificate mismatch');
}
export function sign(config,apk,out,code,pin,password){
  const jar=join(config.tools,'lib','apksigner.jar');
  const apkTool=(...args)=>exec(config.java,['-jar',jar,...args]).toString();
  const version=inspect(exec(join(config.tools,'aapt2.exe'),['dump','badging',apk]).toString(),code);
  apkTool('verify',apk);
  const secret=password();
  try{
    exec(config.java,['-jar',jar,'sign','--ks',config.key,'--ks-key-alias','hello',
      '--ks-pass','stdin','--out',out,apk],secret);
  }finally{secret.fill(0)}
  verifySigner(apkTool('verify','--print-certs',out),pin);
  check(inspect(exec(join(config.tools,'aapt2.exe'),['dump','badging',out]).toString(),code)===version,'Unexpected signed output');
  return version;
}
export function extract(ps,zip,apk){
  // Only copy the expected member. No archive-controlled paths reach disk.
  exec(ps,['-NoProfile','-NonInteractive','-Command',`
    $ErrorActionPreference='Stop'
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $z=[IO.Compression.ZipFile]::OpenRead('${zip.replaceAll("'","''")}')
    try {
      $entry=@($z.Entries | Where-Object { $_.FullName -ceq 'Update.apk' })
      if($entry.Count -ne 1 -or $entry[0].Length -lt 1 -or $entry[0].Length -gt 50000000){throw 'Invalid APK'}
      [IO.Compression.ZipFileExtensions]::ExtractToFile($entry[0],'${apk.replaceAll("'","''")}')
    } finally {$z.Dispose()}`]);
}
export function isNew(code,latest,previous){
  check(Number.isSafeInteger(previous)&&previous>=0,'Invalid local state');
  return code>Math.max(latest,previous);
}
// Query the registered trigger. Sleep, manual starts and retries can put the
// next scheduled check at a different time from "now plus 15 minutes".
function nextCheck(ps){
  if(process.platform!=='win32')return null;
  const result=spawnSync(ps,['-NoProfile','-NonInteractive','-Command',`
    $ErrorActionPreference='Stop'
    $t=(Get-ScheduledTaskInfo -TaskName 'HelloMeAndroid-Publisher').NextRunTime
    if($t -gt (Get-Date)){ $t.ToUniversalTime().ToString('o') }`],
    {windowsHide:true,timeout:10000,encoding:'utf8'});
  const time=Date.parse(result.stdout?.trim());
  return result.status===0&&Number.isFinite(time)?new Date(time).toISOString():null;
}

// Append checkpoints so a terminated task still leaves evidence. Only fixed
// fields are allowed. Never persist command output or exception text here.
export function trackedPublish(options,getNext=nextCheck){
  const {root,ps,checkOnly}=options;
  if(checkOnly)return publish({...options,config:options.loadConfig?.()??options.config});
  const start=new Date(),month=start.toISOString().slice(0,7);
  const record={id:randomUUID(),started:start.toISOString(),next:null,build:null,sourceRun:null,
    signed:null,published:null,finished:null,stage:'Checking'};
  const save=()=>{
    try{
      appendFileSync(join(root,'runs-'+month+'.jsonl'),JSON.stringify(record)+'\n','utf8');
    }catch{console.warn('Publisher history could not be written. Check folder permissions and space.')}
  };
  save();
  try{
    const message=publish({...options,config:options.loadConfig?.()??options.config,progress(stage,build,sourceRun){
      record.stage=stage;
      if(safeNumber(build))record.build=build;
      if(safeNumber(sourceRun))record.sourceRun=sourceRun;
      if(stage==='Signed'){record.signed=new Date().toISOString();save();}
      if(stage==='Published'&&!record.published){record.published=new Date().toISOString();save();}
    }});
    return message;
  }catch(error){
    record.stage=record.published?'Published, receipt failed':'Failed during '+record.stage.toLowerCase();
    throw error;
  }finally{
    record.finished=new Date().toISOString();
    try{record.next=getNext(ps);}catch{record.next=null;}
    save();
  }
}
export function publish({api,gh,config,root,ps,password,checkOnly=false,progress=()=>{}}){
  const remote=api('repos/'+target);
  check(remote.full_name===target&&remote.id===1511683132&&remote.permissions?.push,'Wrong distribution repository or missing write access');
  const newest=()=>api('repos/'+source+'/actions/workflows/'+workflow+'/runs?branch='+branch+'&event=push&per_page=20')
      .workflow_runs.sort((a,b)=>b.run_number-a.run_number)[0];
  const run=newest();
  check(run,'No main Android workflow found');
  progress('Build validation',run.run_number*2,run.id);
  if(run.status!=='completed'){
    progress('Waiting for build');
    check(!checkOnly,'Wait for the latest main Android build to finish');
    return 'Waiting for main build '+(run.run_number*2);
  }
  const stillCurrent=()=>{
    const latest=newest();
    check(validateRun(latest)===code && latest.id===run.id && latest.head_sha===run.head_sha,
      'A newer main build started. Waiting for the next poll.');
  };
  const code=validateRun(run);
  const state=join(root,'published.json');
  const old=existsSync(state)?JSON.parse(read(state)):{build:0};
  const releases=api('repos/'+target+'/releases?per_page=100');
  const published=releases.filter(x=>!x.draft&&!x.prerelease);
  const latest=Math.max(0,...published.map(x=>Number(/^android-build-(\d+)$/.exec(x.tag_name)?.[1]??0)));
  check(api('repos/'+source+'/contents/'+run.path+'?ref='+run.head_sha).sha===definition,'Workflow changed. Review before signing');
  if(!isNew(code,latest,old.build)){
    progress('Up to date');
    return 'Up to date. Latest main build '+code;
  }
  progress('Artifact checks');
  const tag='android-build-'+code;
  check(!releases.some(r=>r.tag_name===tag),'Existing draft or incomplete release. Review it before retrying');
  const assets=api('repos/'+source+'/actions/runs/'+run.id+'/artifacts').artifacts.filter(a=>a.name==='Hello-me-disposable-preview');
  check(assets.length===1,'Expected one build archive. Trigger a new build if it expired');
  const artifact=assets[0];validateArtifact(artifact,run);
  const pin=read(config.pin);
  check(/^[a-f0-9]{64}$/i.test(pin),'Missing trusted signing fingerprint');
  if(checkOnly)return 'Eligible build '+code+'. Destination '+remote.visibility+'. No upload.';
  const temp=mkdtempSync(join(root,'staging-'));
  try{
    const bytes=gh(['api','repos/'+source+'/actions/artifacts/'+artifact.id+'/zip']);
    check(bytes.length===artifact.size_in_bytes&&'sha256:'+digest(bytes)===artifact.digest,'Archive digest mismatch');
    const zip=join(temp,'source.zip'),apk=join(temp,'Update.apk'),out=join(temp,'Hello-me.apk');
    writeFileSync(zip,bytes);extract(ps,zip,apk);
    stillCurrent();
    progress('Signing');
    const version=sign(config,apk,out,code,pin,password);
    progress('Signed');
    progress('Publication');
    const hash=digest(readFileSync(out));
    const notes=join(temp,'release.md');
    writeFileSync(notes,['**Download Hello-me.apk under Assets.** Open it and choose Update. Keep your existing installation.',
      'Android preview for fictional data. Export and verify an encrypted backup first. If Android reports a conflicting signature, stop.',
      'Build '+code+' | Version '+version,'APK SHA-256: '+hash,'Signing certificate SHA-256: '+pin].join('\n\n'));
    // Upload to a draft. Never overwrite a published release or silently replace an asset.
    stillCurrent();
    gh(['release','create',tag,out,'--repo',target,'--draft','--target','main','--title','Hello, me. Android build '+code,'--notes-file',notes]);
    const draft=api('repos/'+target+'/releases?per_page=100').find(r=>r.tag_name===tag);
    const asset=draft?.assets?.[0];
    check(draft?.draft&&draft.assets.length===1&&asset.name==='Hello-me.apk'&&asset.digest==='sha256:'+hash,'Draft verification failed. Check GitHub Releases');
    gh(['release','edit',tag,'--repo',target,'--draft=false','--latest']);
    const latestRelease=api('repos/'+target+'/releases/latest');
    check(latestRelease.tag_name===tag&&latestRelease.assets[0]?.digest==='sha256:'+hash,'Check latest release after upload');
    progress('Published');
    const receipt={build:code,sha256:hash,commit:run.head_sha,run:run.id};
    writeFileSync(join(temp,'receipt'),JSON.stringify(receipt));renameSync(join(temp,'receipt'),state);
    return 'Published build '+code+' to '+target+' ('+remote.visibility+')';
  }finally{rmSync(temp,{recursive:true,force:true})}
}
export function verifyKey(config,secret){
  try{
    const der=exec(join(dirname(config.java),'keytool.exe'),['-exportcert','-keystore',config.key,'-alias','hello'],secret);
    check(digest(der)===read(config.pin).toLowerCase(),'Wrong signing identity');
  }finally{secret.fill(0)}
}
export function readPassword(ps,root,file='password.xml'){return exec(ps,['-NoProfile','-NonInteractive','-Command',`
    $ErrorActionPreference='Stop'
    $c=Import-Clixml -LiteralPath '${join(root,file).replaceAll("'","''")}'
    [Console]::OutputEncoding=New-Object Text.UTF8Encoding($false)
    [Console]::WriteLine($c.GetNetworkCredential().Password)`]);
}
if(process.argv[1]&&resolve(process.argv[1]).toLowerCase()===fileURLToPath(import.meta.url).toLowerCase()){
  const root=here;
  let config;
  const ps=join(process.env.SystemRoot,'System32','WindowsPowerShell','v1.0','powershell.exe');
  process.env.GH_HOST='github.com';process.env.GH_PROMPT_DISABLED='1';
  const gh=args=>exec(config.gh,args);
  const api=path=>JSON.parse(gh(['api',path]).toString());
  const password=()=>readPassword(ps,root);
  try{
    const loadConfig=()=>config=JSON.parse(read(join(root,'config.json')));
    if(process.argv.includes('--verify-key')){
      loadConfig();
      verifyKey(config,readPassword(ps,root,'pending.xml'));
      console.log('Verified signing credential and certificate');process.exit(0);
    }
    const message=trackedPublish({api,gh,loadConfig,root,ps,password,checkOnly:process.argv.includes('--check')});
    writeFileSync(join(root,'status.txt'),new Date().toISOString()+' '+message+'\n');console.log(message);
  }catch(e){
    writeFileSync(join(root,'status.txt'),new Date().toISOString()+' '+e.message+'\n');
    console.error(e.message);process.exitCode=1;
  }
}
