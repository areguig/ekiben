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

// Provider docs: https://www.alphavantage.co/documentation/ (GLOBAL_QUOTE; default end-of-day freshness).
function render(data,p) {
  var q=data['Global Quote'], price=q && number(q['05. price']);
  if (data.Information || data.Note || data['Error Message'] || price===null || price<0 || !q['07. latest trading day']) fail('Stock quote unavailable: check symbol, key and provider quota');
  var out={v:1,status:'ok',value:price.toFixed(2),unit:String(p.currency||'USD').slice(0,16),subtitle:'End-of-day quote · '+q['07. latest trading day']};
  if (q['10. change percent']) out.rows=[{label:'Change',value:String(q['10. change percent']).slice(0,60)}];
  return out;
}
function run(argv) {
  var p=JSON.parse(argv[0]||'{}');
  var url='https://www.alphavantage.co/query?function=GLOBAL_QUOTE&symbol='+encodeURIComponent(required(p,'symbol'))+'&apikey='+encodeURIComponent(secret('ALPHAVANTAGE_API_KEY'));
  return JSON.stringify(render(fetchJSON(url),p));
}
