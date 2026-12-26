// One-time setup. The APK password and keystore are never read here.
import {spawnSync} from 'node:child_process';
import {generateKeyPairSync} from 'node:crypto';
import {setTimeout as sleep} from 'node:timers/promises';
import {pathToFileURL} from 'node:url';
import {resolve,join,isAbsolute,basename} from 'node:path';
import {readFileSync,existsSync} from 'node:fs';
const owner='jonathanjoelneptune', source=owner+'/hello-me';
const definition='3cd93e98fb6e9beab5334050532dfb2cb0e2f53d';
const check=(ok,message)=>{if(!ok)throw Error(message)};
export function cliPath(){
  if(process.platform!=='win32')return 'gh';
  const local=process.env.LOCALAPPDATA;
  if(local){
    const config=join(local,'HelloMeAndroid-Publisher','config.json');
    if(existsSync(config)){
      const {gh}=JSON.parse(readFileSync(config,'utf8').replace(/^\uFEFF/,''));
      if(gh&&isAbsolute(gh)&&basename(gh).toLowerCase()==='gh.exe'&&existsSync(gh))return gh;
    }
  }
  for(const folder of [process.env.ProgramFiles,process.env.ProgramW6432,local&&join(local,'Programs')]){
    if(!folder)continue;
    const path=join(folder,'GitHub CLI','gh.exe');
    if(existsSync(path))return path;
  }
  return 'gh.exe';
}
export function runCli(executable,args,input,allow404=false){
  const result=spawnSync(executable,args,{encoding:'utf8',input,windowsHide:true,timeout:60000,
    env:{...process.env,GH_HOST:'github.com',GH_PROMPT_DISABLED:'1',GH_DEBUG:''}});
  const label='GitHub CLI '+args.slice(0,2).join(' ');
  if(result.error){
    const why=result.error.code||'unknown error';
    throw Error(label+' could not run ('+why+'). '+(why==='ENOENT'?'Cannot find GitHub CLI. Check the installation of gh.exe.':why==='ETIMEDOUT'?'The request timed out. Check your connection.':'Check Windows permissions to run GitHub CLI.'));
  }
  if(allow404 && result.status!==0 && result.stderr?.includes('HTTP 404'))return null;
  if(result.status!==0){
    const reason=input?'Check repository administration and Actions secret permissions.':
      (result.stderr||'').trim().slice(0,220)||'No diagnostic output. Check GitHub CLI sign-in and connectivity.';
    throw Error(label+' failed (exit '+(result.status??result.signal)+'). '+reason);
  }
  return result.stdout.trim();
}
const gh=(...args)=>runCli(cliPath(),...args);
function api(path,body=null,allow404=false){
  const args=['api',path];
  if(body)args.push('--method',path.includes('/contents/')?'PUT':'POST','--input','-');
  const result=gh(args,body?JSON.stringify(body):undefined,allow404);
  return result?JSON.parse(result):null;
}
function field(bytes){
  const n=Buffer.alloc(4);n.writeUInt32BE(bytes.length);
  return Buffer.concat([n,bytes]);
}
function integer(b64){
  const b=Buffer.from(b64,'base64url');
  return field(b[0]&128?Buffer.concat([Buffer.from([0]),b]):b);
}
export function credentials(){
  const ec=generateKeyPairSync('ec',{namedCurve:'prime256v1'});
  const rsa=generateKeyPairSync('rsa',{modulusLength:3072});
  const {e,n}=rsa.publicKey.export({format:'jwk'});
  return {
    key:ec.publicKey.export({type:'spki',format:'der'}).toString('base64'),
    signing:ec.privateKey.export({type:'pkcs8',format:'der'}).toString('base64'),
    deploy:Buffer.from(rsa.privateKey.export({type:'pkcs1',format:'pem'})).toString('base64'),
    ssh:'ssh-rsa '+Buffer.concat([field(Buffer.from('ssh-rsa')),integer(e),integer(n)]).toString('base64')
  };
}
async function setup(repo){
  check(['HelloMeAndroid','HelloMePages'].includes(repo),'Specify the approved destination.');
  console.log(gh(['--version']).split('\n')[0]);
  check(api('user').login.toLowerCase()===owner,'Use the GitHub account that owns Hello, me.');
  const root='repos/'+source;
  check(api(root).id===1509229905,'Unexpected source repository');
  check(api(root+'/contents/.github/workflows/android-preview.yml?ref=main').sha===definition,'The APK workflow changed. Check for a newer setup script.');
  const dest=owner+'/'+repo;
  const pinPath=root+'/contents/pages/trust.json';
  const pin=api(pinPath+'?ref=main',null,true);
  if(pin){
    const prior=JSON.parse(Buffer.from(pin.content,'base64').toString());
    check(prior.repo===repo,'Existing page setup points elsewhere. No keys changed.');
    console.log('Existing public pin found. Keeping your keys.');
  }else{
    let remote=api('repos/'+dest,null,true);
    if(!remote&&repo==='HelloMePages'){
      console.log('Creating the public participant download repository.');
      gh(['repo','create',dest,'--public','--description','Signed Hello, me. participant page downloads']);
      remote=api('repos/'+dest);
    }
    check(remote?.full_name===dest&&!remote.private&&remote.permissions.admin,'Expected a public repository administered by the source owner.');
    if(repo==='HelloMeAndroid')check(remote.id===1511683132,'Incorrect Android distribution repository');
    else check(remote.size===0,'HelloMePages is not empty. Nothing overwritten.');
    const secrets=api(root+'/actions/secrets?per_page=100').secrets;
    const label='Hello Me signed pages';
    const deployKeys=api('repos/'+dest+'/keys');
    const old=deployKeys.find(k=>k.title===label);
    const named=secrets.filter(s=>s.name==='HELLO_PAGE_SIGNING'||s.name==='HELLO_PAGE_DEPLOY');
    check(!old&&!named.length,'Partial setup already exists. Leave existing keys intact and check the earlier step.');
    const pair=credentials();
    console.log('Registering dedicated page signing and publish credentials.');
    const added=api('repos/'+dest+'/keys',{title:label,key:pair.ssh,read_only:false});
    const created=[];
    try{
      for(const [name,input] of [['HELLO_PAGE_DEPLOY',pair.deploy],['HELLO_PAGE_SIGNING',pair.signing]]){
        gh(['secret','set',name,'--repo',source],input);
        created.push(name);
      }
    }catch(error){
      for(const name of created)gh(['secret','delete',name,'--repo',source]);
      gh(['api','--method','DELETE','repos/'+dest+'/keys/'+added.id]);
      throw error;
    }
    api(pinPath,{branch:'main',message:'Pin public verification key for independent Android pages',
      content:Buffer.from(JSON.stringify({repo,key:pair.key})+'\n').toString('base64')});
    console.log('Page publication enabled. Only the public key was committed.');
  }
  console.log('Waiting for the first pinned Android build. This can take several minutes.');
  for(let i=0;i<66;i++){
    const run=api(root+'/actions/workflows/468220401/runs?branch=main&event=push&per_page=1').workflow_runs[0];
    if(run&&api(pinPath+'?ref='+run.head_sha,null,true)&&run.status==='completed'){
      check(run.conclusion==='success','Android validation failed. Keep the current app and check Actions.');
      console.log('Verified main build '+run.run_number*2+'.');
      return;
    }
    await sleep(15000);
  }
  throw Error('Still waiting for Android. Retry the same command later to resume.');
}
if(process.argv[1]&&pathToFileURL(resolve(process.argv[1])).href===import.meta.url){
  try{await setup(process.argv[2]);}catch(e){console.error(e.message);process.exitCode=1;}
}
