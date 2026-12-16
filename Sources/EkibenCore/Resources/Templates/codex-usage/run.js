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
// Codex writes its rate limits into its own session logs as you work. This reads the newest one:
// no login, token or network request. https://developers.openai.com/codex
function list(path) {
  var items=$.NSFileManager.defaultManager.contentsOfDirectoryAtPathError(path,null);
  return items.isNil() ? [] : ObjC.deepUnwrap(items).filter(function (n) { return n.charAt(0)!=='.'; }).sort().reverse();
}
function tail(path, bytes) {
  var handle=$.NSFileHandle.fileHandleForReadingAtPath(path); if (handle.isNil()) return '';
  var size=Number(handle.seekToEndOfFile); handle.seekToFileOffset(Math.max(0,size-bytes));
  var data=handle.readDataToEndOfFile; handle.closeFile;
  // Latin-1 never fails on a cut multi-byte character; the numbers read the same.
  var text=$.NSString.alloc.initWithDataEncoding(data,$.NSISOLatin1StringEncoding);
  return text.isNil() ? '' : text.js;
}
function latest(sessions) {
  var checked=0;
  var years=list(sessions);
  for (var y=0;y<years.length;y++) { var months=list(sessions+'/'+years[y]);
    for (var m=0;m<months.length;m++) { var days=list(sessions+'/'+years[y]+'/'+months[m]);
      for (var d=0;d<days.length;d++) { var folder=sessions+'/'+years[y]+'/'+months[m]+'/'+days[d];
        var files=list(folder).filter(function (n) { return /\.jsonl$/.test(n); });
        for (var f=0;f<files.length;f++) {
          if (++checked>40) return null;
          var lines=tail(folder+'/'+files[f],524288).split('\n');
          for (var i=lines.length-1;i>=0;i--) {
            if (lines[i].indexOf('"rate_limits":{')<0) continue;
            try { var line=JSON.parse(lines[i]); } catch (_) { continue; }
            var limits=line.payload && line.payload.rate_limits;
            if (limits && (limits.primary || limits.secondary)) return {limits:limits,time:Date.parse(line.timestamp)/1000};
          }
        }
      }
    }
  }
  return null;
}
function codexWindow(w) {
  return w ? {name:windowName(number(w.window_minutes)||0),used:number(w.used_percent),resets:number(w.resets_at)} : null;
}
function run(argv) {
  var p=JSON.parse(argv[0]||'{}'), home=$(p.folder||'~/.codex').stringByExpandingTildeInPath.js;
  if (!$.NSFileManager.defaultManager.fileExistsAtPath(home+'/auth.json')) return JSON.stringify(signIn('Run codex login in Terminal'));
  var found=latest(home+'/sessions');
  if (!found) return JSON.stringify(unavailable('Use Codex once: it reports your limits as you work'));
  var limits=found.limits, rows=[];
  if (isFinite(found.time)) rows.push({label:'As of',value:when(found.time)});
  if (limits.plan_type) rows.push({label:'Plan',value:String(limits.plan_type).charAt(0).toUpperCase()+String(limits.plan_type).slice(1)});
  var out=usage([codexWindow(limits.primary),codexWindow(limits.secondary)].filter(Boolean),p.window,rows);
  if (!out) return JSON.stringify(unavailable('Codex reported no limits for this account'));
  if (limits.rate_limit_reached_type) { out.status='error'; out.state='Limit reached'; }
  return JSON.stringify(out);
}
