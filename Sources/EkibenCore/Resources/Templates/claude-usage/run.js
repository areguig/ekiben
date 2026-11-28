// Editable Ekiben template. No shell is used; keys are read only from the approved environment.
ObjC.import('Foundation');
function fail(message) { throw new Error(message); }
function number(value) {
  if (typeof value !== 'number' && typeof value !== 'string') return null;
  if (typeof value === 'string' && !value.trim()) return null;
  var n=Number(value); return isFinite(n) ? n : null;
}
function env(name) { var v=$.NSProcessInfo.processInfo.environment.objectForKey(name); return v.isNil() ? '' : ObjC.unwrap(v); }
function required(p,name) { if (!p[name] || !String(p[name]).trim()) fail(name+' is required'); return String(p[name]); }
function program(name) {
  if (name.charAt(0)==='/') return name;
  var parts=env('PATH').split(':');
  for (var i=0;i<parts.length;i++) { var path=parts[i]+'/'+name; if ($.NSFileManager.defaultManager.isExecutableFileAtPath(path)) return path; }
  fail('Install '+name+' and make it available on your login PATH');
}
function execute(argv,input,help) {
  var task=$.NSTask.alloc.init, pipe=$.NSPipe.pipe, stdin;
  task.launchPath=program(argv[0]); task.arguments=argv.slice(1);
  task.standardOutput=pipe; task.standardError=$.NSFileHandle.fileHandleWithNullDevice;
  if (input!==undefined) { stdin=$.NSPipe.pipe; task.standardInput=stdin; } else task.standardInput=$.NSFileHandle.fileHandleWithNullDevice;
  task.launch;
  if (stdin) { stdin.fileHandleForWriting.writeData($(input).dataUsingEncoding($.NSUTF8StringEncoding)); stdin.fileHandleForWriting.closeFile; }
  var data=$.NSMutableData.data;
  while (true) {
    var chunk=pipe.fileHandleForReading.readDataOfLength(65536);
    if (Number(chunk.length)===0) break;
    if (Number(data.length)+Number(chunk.length)>1048576) { task.terminate; task.waitUntilExit; fail('Response exceeds 1 MiB; narrow the query'); }
    data.appendData(chunk);
  }
  task.waitUntilExit;
  if (Number(task.terminationStatus)!==0) fail(help || 'Provider unavailable; check connection, key and quota');
  try { return JSON.parse($.NSString.alloc.initWithDataEncoding(data,$.NSUTF8StringEncoding).js); }
  catch (_) { fail('Provider returned invalid JSON'); }
}
function fetchJSON(url) {
  // curl config on stdin keeps API keys out of process arguments. Never print the URL or raw provider errors.
  return execute(['/usr/bin/curl','--config','-'], 'url = '+JSON.stringify(url)+'\nmax-time = 10\nmax-filesize = 1048576\nsilent\nfail\n');
}
function secret(name) { var v=env(name); if (!v) fail('Save the API key in Settings > Keys and choose its reference'); return v; }

// Capture your existing status-line input atomically to this file; Ekiben never edits Claude configuration.
// https://code.claude.com/docs/en/statusline
function render(data,p) {
  var selected=data.rate_limits && data.rate_limits[p.window], used=selected && number(selected.used_percentage);
  if (['five_hour','seven_day'].indexOf(p.window)<0 || used===null || used===undefined || used<0 || used>100) fail('Selected usage window unavailable in captured Claude status-line data');
  var out={v:1,status:used>=95?'warn':'ok',value:String(used),unit:'% used',progress:used/100,subtitle:'Captured Claude data · '+(p.window==='five_hour'?'5-hour':'7-day')+' window'};
  if (number(selected.resets_at)!==null) out.rows=[{label:'Resets',value:new Date(number(selected.resets_at)*1000).toLocaleString()}]; return out;
}
function run(argv) {
  var p=JSON.parse(argv[0]||'{}'), path=$(required(p,'file')).stringByExpandingTildeInPath.js;
  var handle=$.NSFileHandle.fileHandleForReadingAtPath(path);
  if (handle.isNil()) fail('Capture Claude Code status-line JSON to the selected file first');
  var data=handle.readDataOfLength(1048577);handle.closeFile;
  if (data.length>1048576) fail('Status-line file exceeds 1 MiB');
  var parsed;try {parsed=JSON.parse($.NSString.alloc.initWithDataEncoding(data,$.NSUTF8StringEncoding).js);} catch (_) {fail('Capture file is not valid JSON');}
  var out=render(parsed,p), attrs=$.NSFileManager.defaultManager.attributesOfItemAtPathError(path,null);
  if (!attrs.isNil()) {
    var stamp=attrs.objectForKey('NSFileModificationDate');
    if (!stamp.isNil()) { var age=Date.now()/1000-stamp.timeIntervalSince1970;out.rows=(out.rows||[]).concat([{label:'Captured',value:new Date(stamp.timeIntervalSince1970*1000).toLocaleString()}]);if (age>300){out.status='warn';out.state='Capture is old';} }
  }
  return JSON.stringify(out);
}
