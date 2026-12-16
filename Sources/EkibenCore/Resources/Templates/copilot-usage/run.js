// Editable Ekiben template. No shell is used.
ObjC.import('Foundation');
function number(value) {
  if (typeof value !== 'number' && typeof value !== 'string') return null;
  if (typeof value === 'string' && !value.trim()) return null;
  var n=Number(value); return isFinite(n) ? n : null;
}
// Usage windows read the same in every AI usage template. Unknown is never shown as zero.
function level(used) { return used>=100?'error':used>=90?'warn':'ok'; }
function windowName(minutes) {
  if (minutes===300) return '5-hour'; if (minutes===10080) return 'Weekly';
  if (minutes%1440===0) return (minutes/1440)+'-day'; if (minutes%60===0) return (minutes/60)+'-hour'; return minutes+'-minute';
}
function when(seconds) {
  var d=new Date(seconds*1000), now=new Date(), time=d.toLocaleTimeString([], {hour:'numeric', minute:'2-digit'});
  if (d.toDateString()===now.toDateString()) return time;
  if (Math.abs(d-now)<6*86400000) return d.toLocaleDateString([], {weekday:'short'})+' '+time;
  return d.toLocaleDateString([], {month:'short', day:'numeric'});
}
function unavailable(why) { return {v:1,status:'muted',state:'Unavailable',subtitle:why}; }
function signIn(how) { return {v:1,status:'warn',state:'Sign in again',subtitle:how}; }
// windows: [{name, used 0…100 or null, resets in seconds or null}]. main names the window shown large.
function usage(windows, main, rows) {
  var now=Date.now()/1000, live=[], reset=0, out={v:1};
  rows=rows||[];
  windows.forEach(function (w) {
    if (w.used===null || w.used===undefined) return;
    if (w.resets!==null && w.resets<now) { rows.unshift({label:w.name,value:'Reset since'}); reset++; return; }
    w.used=Math.max(0,Math.min(100,w.used)); live.push(w);
  });
  if (!live.length) {
    if (!reset) return null;
    out.status='ok'; out.state='Fresh window'; out.rows=rows; return out;
  }
  var chosen=live.filter(function (w) { return w.name===main; })[0] || live[0];
  // The fullest window sets the colour, and names itself when it is not the one shown large.
  var fullest=live.reduce(function (a, b) { return b.used>a.used ? b : a; });
  out.status=level(fullest.used);
  out.value=String(chosen.used<10 ? Math.round(chosen.used*10)/10 : Math.round(chosen.used)); out.unit='% used';
  if (fullest.used>=100) out.state=fullest===chosen ? 'Limit reached' : fullest.name+' limit reached';
  else if (out.status!=='ok' && fullest!==chosen) out.state=fullest.name+' '+Math.round(fullest.used)+'%';
  // Two windows read as two rings; one reads as a bar under the number.
  if (live.length>1) out.gauges=live.map(function (w) { return {label:w.name,value:w.used/100,status:level(w.used)}; });
  else { out.progress=chosen.used/100; out.progressLabel=chosen.name; }
  if (chosen.resets!==null) rows.unshift({label:'Resets',value:when(chosen.resets)});
  if (rows.length) out.rows=rows;
  return out;
}
function env(name) { var v=$.NSProcessInfo.processInfo.environment.objectForKey(name); return v.isNil() ? '' : ObjC.unwrap(v); }
function find(name) {
  var parts=env('PATH').split(':');
  for (var i=0;i<parts.length;i++) { var path=parts[i]+'/'+name; if ($.NSFileManager.defaultManager.isExecutableFileAtPath(path)) return path; }
  return null;
}
// Runs a program without a shell. Returns its JSON output, or null when it fails.
function attempt(argv) {
  var task=$.NSTask.alloc.init, pipe=$.NSPipe.pipe, data=$.NSMutableData.data;
  task.launchPath=argv[0]; task.arguments=argv.slice(1);
  task.standardOutput=pipe; task.standardError=$.NSFileHandle.fileHandleWithNullDevice; task.standardInput=$.NSFileHandle.fileHandleWithNullDevice;
  task.launch;
  while (true) {
    var chunk=pipe.fileHandleForReading.readDataOfLength(65536);
    if (Number(chunk.length)===0) break;
    if (Number(data.length)+Number(chunk.length)>1048576) { task.terminate; task.waitUntilExit; return null; }
    data.appendData(chunk);
  }
  task.waitUntilExit;
  if (Number(task.terminationStatus)!==0) return null;
  try { return JSON.parse($.NSString.alloc.initWithDataEncoding(data,$.NSUTF8StringEncoding).js || 'null'); } catch (_) { return {}; }
}
// Your monthly Copilot allowance, read with your GitHub CLI login (gh auth login). GitHub does not document
// this endpoint; it is the one Copilot's own editors use.
var quotas=[['premium_interactions','Premium'],['chat','Chat'],['completions','Completions']];
function run(argv) {
  var p=JSON.parse(argv[0]||'{}'), gh=find('gh');
  if (!gh) return JSON.stringify(unavailable('Install GitHub CLI (gh), then run gh auth login'));
  var data=attempt([gh,'api','/copilot_internal/user']);
  if (!data) {
    var signedIn=attempt([gh,'auth','token']);
    return JSON.stringify(signedIn ? unavailable('GitHub did not answer; Ekiben tries again shortly') : signIn('Run gh auth login in Terminal'));
  }
  if (data.access_type_sku==='subscription_ended') return JSON.stringify(unavailable('Your Copilot subscription ended'));
  var snaps=data.quota_snapshots||{}, windows=[], unlimited=false, remaining=[];
  var resets=data.quota_reset_date_utc||data.quota_reset_date, resetsAt=resets ? Date.parse(resets)/1000 : NaN;
  quotas.forEach(function (q) {
    var s=snaps[q[0]]; if (!s) return;
    if (s.unlimited) { unlimited=true; return; }
    var entitlement=number(s.entitlement), left=number(s.percent_remaining);
    if (!entitlement || left===null) return;
    windows.push({name:q[1],used:100-left,resets:isFinite(resetsAt) ? resetsAt : null});
    if (number(s.remaining)!==null) remaining.push({label:q[1]+' left',value:String(Math.max(0,Math.round(number(s.remaining))))+' of '+entitlement});
  });
  var main=(quotas.filter(function (q) { return q[1].toLowerCase()===String(p.quota||'').toLowerCase(); })[0]||[])[1];
  var out=usage(windows,main,remaining);
  if (!out) return JSON.stringify(unlimited ? {v:1,status:'ok',state:'Unlimited',subtitle:'No monthly limit on this plan'}
                                            : unavailable('This GitHub account has no Copilot allowance'));
  if (out.progressLabel) out.progressLabel+=' this month';
  return JSON.stringify(out);
}
