const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const zlib = require('node:zlib');
const cp = require('node:child_process');
const root = path.resolve(__dirname, '..');
const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'freakshow-import-test-'));
const ids = [
  ['3b7055ed-ede0-4eca-bd05-450802984f3c', '3535c927-48c6-4607-a50b-bb7921088f02', 'streamerbot-chat-sender.cs'],
  ['2d652d07-1be0-49aa-a3f7-a42312841404', '1df212e2-9239-40d6-bfb4-c6a1566b6024', 'streamerbot-output-receiver.cs'],
  ['8e3f3ac7-0b6b-4ab4-8b90-4fa6230193ad', 'ddf57b47-7ae0-4ea5-9ac6-7c4318f81be7', 'streamerbot-output-resolver.cs'],
  ['6b99b0b0-e72c-46a4-900d-a09c89483de1', '76850621-0124-46a6-bc6c-cb86211b27b8', 'streamerbot-process-event.cs'],
  ['f5c3bfa8-4ac8-445e-830d-683392d22566', 'dd6d97d2-2ca8-4577-9902-7bdca6c20bf0', 'streamerbot-just-chatting.cs'],
  ['250af50d-8929-49e7-9c31-aee8cbb2b6cb', '67112554-f810-4683-86f3-e57d73289a83', 'streamerbot-integration-status.cs'],
];
const files = {
  'FreakShow.sb': [0,1,2,3,4,5],
  'FreakShow-Chat-Sender.sb': [0],
  'streamerbot-output-receiver.import.txt': [1,2],
  'FreakShow-Process-Event.sb': [3,4],
  'FreakShow-Just-Chatting.sb': [4],
  'FreakShow-Integration-Status.sb': [5],
};
function readImport(file) {
  const buffer = Buffer.from(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''), 'base64');
  assert.equal(buffer.subarray(0,4).toString(), 'SBAE');
  return JSON.parse(zlib.gunzipSync(buffer.subarray(4)));
}
function generate() {
  const r = cp.spawnSync('powershell.exe', ['-NoProfile','-ExecutionPolicy','Bypass','-File',path.join(root,'New-StreamerBotImport.ps1'),'-OutputDirectory',temp], {encoding:'utf8'});
  assert.equal(r.status, 0, 'generator succeeds: ' + r.stdout + r.stderr);
}
try {
  generate();
  const first = new Map();
  for (const [file, indexes] of Object.entries(files)) {
    const obj = readImport(path.join(temp,file));
    first.set(file, fs.readFileSync(path.join(temp,file), 'utf8'));
    assert.equal(obj.version,24);
    assert.equal(obj.minimumVersion,'1.0.0');
    assert.equal(obj.meta.version,'1.1.0');
    assert.equal(obj.meta.author,'kappiderfreak');
    assert.equal(obj.meta.autoRunAction,null);
    assert.equal(obj.data.actions.length,indexes.length);
    assert.equal(new Set(obj.data.actions.map(a=>a.id)).size,indexes.length);
    for (let i=0;i<indexes.length;i++) {
      const [id,subId,source] = ids[indexes[i]], action = obj.data.actions[i];
      assert.equal(action.id,id);
      assert.equal(action.group,'FreakShow');
      assert.deepEqual(action.triggers,[]);
      assert.equal(action.subActions.length,1);
      assert.equal(action.subActions[0].id,subId);
      assert.equal(Buffer.from(action.subActions[0].byteCode,'base64').toString('utf8'),fs.readFileSync(path.join(root,source),'utf8').replace(/^\uFEFF/,''),'current source: '+source);
      for (const ref of action.subActions[0].references) assert.ok(!/^[A-Z]:[\\/]/i.test(ref), 'portable assembly reference');
    }
    for (const list of ['queues','commands','websocketServers','websocketClients','timers']) assert.deepEqual(obj.data[list],[]);
    assert.deepEqual(obj,readImport(path.join(root,file)), 'checked-in artifact drift: '+file);
  }
  generate();
  for(const [file,content] of first) assert.equal(fs.readFileSync(path.join(temp,file),'utf8'),content,'deterministic '+file);
  for (const [script,file] of [['New-ProcessEventImport.ps1','FreakShow-Process-Event.sb'],['New-JustChattingImport.ps1','FreakShow-Just-Chatting.sb']]) {
    const output = path.join(temp,'compat-'+file);
    const r = cp.spawnSync('powershell.exe',['-NoProfile','-ExecutionPolicy','Bypass','-File',path.join(root,script),'-OutputPath',output],{encoding:'utf8'});
    assert.equal(r.status,0,r.stdout+r.stderr);
    assert.deepEqual(readImport(output),readImport(path.join(root,file)), 'legacy generator delegates without drift: '+script);
  }
  console.log('Streamer.bot generation: six stable action/sub-action IDs, exact source equality, portable metadata, deterministic complete imports OK');
} finally { fs.rmSync(temp,{recursive:true,force:true}); }
