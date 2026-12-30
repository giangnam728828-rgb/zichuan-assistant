// Non-pausing V8 logpoints. No replacement of a resolver, Loader, plugin or disposer.
import { openSync, writeSync } from 'node:fs';

export async function observe(session, lib, source, url) {
  const fd = openSync('disposals.jsonl', 'wx', 0o600);
  let serial = 0;
  const ids = new WeakMap(), calls = new WeakMap(), pending = new Map();
  function key(x) {
    if (!x || !['function', 'object'].includes(typeof x)) return null;
    if (!ids.has(x)) ids.set(x, ++serial);
    return ids.get(x);
  }
  const time = () => performance.now();
  const log = (kind, data = {}) => writeSync(fd, JSON.stringify({ ms:time(), kind, ...data }) + '\n');
  const describe = f => f && ({ fiber:key(f), uid:f.uid, name:f.name, entry:f.entry?.options.id,
    state:f.state, inertia:key(f.inertia), parent:key(f.parent?.fiber) });
  function begin(fn, f, label) {
    const id = ++serial;
    calls.set(fn, id);
    pending.set(id, time());
    log('begin', { id, fn:key(fn), label, ...describe(f) });
  }
  function end(id, failure) {
    if (!pending.has(id)) return;
    log('end', { id, duration:time()-pending.get(id), failure });
    pending.delete(id);
  }
  function result(fn, value) {
    const id = calls.get(fn);
    if (value instanceof Promise) {
      log('promise', { id, promise:key(value) });
      value.then(() => end(id), e => end(id, String(e)));
    } else end(id);
  }
  function listener(kind, event, fn) {
    log(kind, { event:String(event), fn:key(fn), name:fn.name, count:process.listenerCount(event),
      source:new Error().stack.split('\n').slice(2,10) });
  }
  const added = (event, fn) => listener('adding', event, fn);
  const removed = (event, fn) => listener('removed', event, fn);
  process.on('newListener', added);
  process.on('removeListener', removed);
  globalThis.__life = { key, log, describe, begin, result, failed:(fn,e)=>end(calls.get(fn),String(e)),
    stack:()=>new Error().stack.split('\n').slice(2), snapshot:()=>log('pending',{ids:[...pending.keys()]}) };
  async function at(file, line, code) {
    log('point', { file, line, source:source(file).split('\n')[line-1], code });
    const condition = `(()=>{const d=globalThis.__life;try{${code}}catch(e){d.log('observer.error',{message:String(e)})}return false})()`;
    await session.post('Debugger.setBreakpointByUrl', { url:url(file), lineNumber:line-1, condition });
  }
  const cordis = lib('cordis'), loader = lib('cordis-plugin-loader'), boot = lib('dsh-app-boot'), hmr = lib('dsh-hmr');
  const main = lib('dsh').replace('index.js','profile-boot-e2mS45fC.js');
  await at(cordis, 715, `d.begin(dispose,this,dispose[symbols.effect]?.label || 'fiber cleanup')`);
  await at(cordis, 481, `d.begin(disposable,this,'effect child')`);
  await at(cordis, 254, `d.result(dispose,effectInertia.get(dispose)?.() ?? result)`);
  await at(cordis, 484, `d.failed(disposable,error)`);
  await at(cordis, 718, `d.failed(dispose,reason)`);
  await at(cordis, 708, `d.log('unload.start',d.describe(this))`);
  await at(cordis, 726, `d.log('unload.finish',d.describe(this))`);
  await at(cordis, 742, `if(this.inertia && (this.state===5 || this.entry?.options.id==='include'))d.log('fiber.wait',{...d.describe(this),stack:d.stack()})`);
  await at(cordis, 383, `if(this.inertia)d.log('child.wait',d.describe(this))`);
  await at(hmr, 77, `d.log('refresh',{filename})`);
  await at(hmr, 112, `d.log('watcher.wait',{filename,task:d.key(running),nested:inTransaction()})`);
  await at(hmr, 827, `d.log('hmr.wait',{...d.describe(this.ownerContext.fiber),operations:d.key(this.operations),nested:this.executing.getStore()===true})`);
  await at(hmr, 1364, `d.log('recompose.start',{...d.describe(this.ownerContext.fiber),operations:d.key(this.operations)})`);
  await at(hmr, 1368, `d.log('recompose.finish')`);
  await at(boot, 4608, `d.log('include.update',d.describe(entry.fiber?.ctx.fiber))`);
  await at(boot, 4615, `d.log('previous.wait',{fibers:previousFibers.filter(f=>f.inertia).map(f=>d.describe(f.ctx.fiber))})`);
  await at(boot, 4616, `d.log('tree.await')`);
  await at(loader, 233, `d.log('loader.wait',{tasks:tasks.map(d.key),owners:[...this.entries()].filter(e=>e._initTask || e.fiber?.inertia).map(e=>({id:e.options.id,task:d.key(e._initTask || e.fiber.inertia),fiber:d.describe(e.fiber?.ctx.fiber)})),stack:d.stack()})`);
  await at(boot, 4617, `d.log('loader.resolved')`);
  await at(loader, 488, `if(this.options.id==='include')d.log('update.fiber',d.describe(fiber))`);
  await at(main, 265, `d.log('release.start',{fn:d.key(release),proxy:release===disposeProxy})`);
  await at(main, 269, `d.log('release.done',{errors:failures.map(String)})`);
  await at(main, 50, `d.log('watchdog');d.snapshot()`);
  process.once('exit', () => { globalThis.__life.snapshot(); process.off('newListener',added); process.off('removeListener',removed); });
}
