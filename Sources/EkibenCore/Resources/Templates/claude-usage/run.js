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
// Claude Code passes your usage limits to its status line command. Capture that input to a file and this reads it:
// no login, token or network request. https://code.claude.com/docs/en/statusline
var windows={five_hour:'5-hour',seven_day:'Weekly'};
function run(argv) {
  var p=JSON.parse(argv[0]||'{}'), path=$(p.file||'~/.config/ekiben/claude-status.json').stringByExpandingTildeInPath.js;
  var handle=$.NSFileHandle.fileHandleForReadingAtPath(path);
  if (handle.isNil()) return JSON.stringify(unavailable('Capture Claude Code’s status line to '+(p.file||'the file')+' first'));
  var data=handle.readDataOfLength(1048577); handle.closeFile;
  if (Number(data.length)>1048576) return JSON.stringify(unavailable('The capture file is larger than 1 MB'));
  var parsed; try { parsed=JSON.parse($.NSString.alloc.initWithDataEncoding(data,$.NSUTF8StringEncoding).js); } catch (_) { parsed=null; }
  if (!parsed) return JSON.stringify(unavailable('The capture file is not status-line data'));
  var limits=parsed.rate_limits||{}, rows=[];
  var attrs=$.NSFileManager.defaultManager.attributesOfItemAtPathError(path,null);
  if (!attrs.isNil()) { var stamp=attrs.objectForKey('NSFileModificationDate'); if (!stamp.isNil()) rows.push({label:'As of',value:when(stamp.timeIntervalSince1970)}); }
  var list=Object.keys(windows).map(function (key) {
    var w=limits[key]; return w ? {name:windows[key],used:number(w.used_percentage),resets:number(w.resets_at)} : null;
  }).filter(Boolean);
  var out=usage(list,windows[p.window]||p.window,rows);
  return JSON.stringify(out || unavailable('Claude Code reports limits only for Pro and Max sign-ins'));
}
