from gate import *
import difflib, runpy, shutil
rt=runpy.run_path(str(repo/'runtime/lib/rtbuild.py')); pdir=repo/'runtime/patches'; G=E/'00-gate'; ver='0.2.2-rc.1';loader='cordis-plugin-loader/lib/index.js'; profile='dsh/lib/profile-boot-e2mS45fC.js';prefix='node_modules/@deepseek-ai/'
def sub(s,old,new):
 assert s.count(old)==1,old;return s.replace(old,new)
def change_loader(s):
 s=sub(s,'//#region lib/types/internal.js','''// Build policy pinned by runtime/patches/pins.json, never inferred from the package.
const suitePolicy = Object.freeze({"name":"zichuan-suite","root":"/opt/dsh/node_modules/zichuan-suite","version":"1.0.0"});
const suiteBase = url.pathToFileURL(suitePolicy.root + "/").href;
const suiteURL = suiteBase + "lib/index.js";
function checkSuite(tree, specifier, id) {
	const requested = path.isAbsolute(specifier) ? url.pathToFileURL(specifier).href : specifier;
	if (id !== suitePolicy.name && !requested.startsWith(suiteBase) && requested !== suitePolicy.name) return;
	try {
		if (requested !== suiteURL || id !== void 0 && id !== suitePolicy.name) throw new Error("entry path or id mismatch");
		const internal = tree.ctx.loader.internal;
		if (internal?.version !== "v2") throw new Error("locked resolver unavailable");
		const resolved = internal.resolveSync(tree.ctx.baseUrl, { specifier: requested, attributes: {} });
		if (resolved.url !== suiteURL) throw new Error("resolved entry outside pinned package");
		const file = url.fileURLToPath(resolved.url);
		const root = path.dirname(path.dirname(file));
		const metadata = path.join(root, "package.json");
		if (root !== suitePolicy.root || fs.realpathSync(file) !== file || fs.realpathSync(metadata) !== metadata || fs.lstatSync(metadata).isSymbolicLink()) throw new Error("package path escaped");
		// A nearer manifest would make this a different package scope.
		if (fs.lstatSync(path.join(path.dirname(file), "package.json"), { throwIfNoEntry: false })) throw new Error("nested package metadata");
		const entry = fs.lstatSync(file);
		if (!entry.isFile() || !(entry.mode & 292)) throw new Error("unreadable entry");
		// Never follow a replacement symlink or block startup on a FIFO.
		const fd = fs.openSync(metadata, fs.constants.O_RDONLY | fs.constants.O_NOFOLLOW | fs.constants.O_NONBLOCK);
		try {
			const stat = fs.fstatSync(fd);
			if (!stat.isFile() || !(stat.mode & 292)) throw new Error("unreadable package metadata");
			const actual = JSON.parse(fs.readFileSync(fd, "utf8"));
			if (actual.name !== suitePolicy.name) throw new Error("package name mismatch");
			if (actual.version !== suitePolicy.version) throw new Error("package version mismatch");
		} finally {
			fs.closeSync(fd);
		}
	} catch (cause) {
		throw Object.assign(new Error(`zichuan-suite identity rejected: ${cause.message}`, { cause }), { code: "ERR_SUITE_IDENTITY" });
	}
}
//#region lib/types/internal.js'''.replace('& 292','& 0o444'))
 s=sub(s,'\timport(name, getOuterStack) {','''	import(name, getOuterStack) {
		// The startup auditor re-imports failed entries without calling Entry._init.
		checkSuite(this, name, this.store[suitePolicy.name]?.options.name === name ? suitePolicy.name : void 0);''')
 s=sub(s,'\t\t\tmoduleNamespace = await this.parent.tree.import(this.options.name, this.getOuterStack);','''			checkSuite(this.parent.tree, this.options.name, this.options.id);
			moduleNamespace = await this.parent.tree.import(this.options.name, this.getOuterStack);''')
 s=sub(s,'\t\t\tthis.ctx.logger.error(error);\n\t\t\treturn;\n\t\t}\n\t\t// Import','''			this.ctx.logger.error(error);
			if (this.options.id === suitePolicy.name || error?.code === "ERR_SUITE_IDENTITY") this.loader.suiteFailure ??= error;
			return;
		}
		// Import''')
 s=sub(s,'\t\tthis.loader.showLog(this, "apply");','''		// Recheck after asynchronous import and context hooks, before registry.plugin.
		try {
			checkSuite(this.parent.tree, this.options.name, this.options.id);
		} catch (error) {
			this.loader.suiteFailure ??= error;
			throw error;
		}
		this.loader.showLog(this, "apply");''')
 s=sub(s,'\t\t\tif (fiber.runtime?.callback[EntryGroup.key]) return config;', '''			// A Cordis restart may reuse the namespace without importing again.
			if (fiber.entry.options.id === suitePolicy.name) checkSuite(fiber.entry.parent.tree, fiber.entry.options.name, fiber.entry.options.id);
			if (fiber.runtime?.callback[EntryGroup.key]) return config;''')
 s=sub(s,'\t\tif (this.disabled) {\n\t\t\tawait this.fiber?.dispose();','''		if (this.disabled) {
			// Profile compatibility can turn unreadable metadata into a disabled
			// row before _init. Never mistake that for a successful startup.
			if (this.options.id === suitePolicy.name) try {
				checkSuite(this.parent.tree, this.options.name, this.options.id);
			} catch (error) {
				this.loader.suiteFailure ??= error;
				await this.fiber?.dispose();
				throw error;
			}
			await this.fiber?.dispose();''')
 return s

def change_profile(s):
 s=sub(s,'//#region lib/types/process-shutdown.js','import { channel } from "node:diagnostics_channel";\nconst teardown = channel("dsh.profile.teardown");\n//#region lib/types/process-shutdown.js')
 s=sub(s,'const start = (code, forceAfterDispose) => {','const start = (code) => {')
 s=sub(s,'''\t\t\tforceExitOnce(code);
		}, timeoutMs);''','''			process.stderr.write("dsh: shutdown watchdog expired\\n");
			forceExitOnce(code || 1);
		}, timeoutMs);''')
 s=sub(s,'''\t\t\tif (forceAfterDispose) forceExitOnce(code);
			else completeOnce(code);
		}, () => {
			forceExitOnce(code);''','''			completeOnce(code);
		}, (error) => {
			completeOnce(code || 1);
			throw error;''')
 s=sub(s,'return start(code, false);','return start(code);');s=sub(s,'start(code, true);','start(code).catch((error) => console.error("dsh: interrupt cleanup failed", error));')
 s=sub(s,'''\tconst app = {};
	let disposal;
	const dispose = () => disposal ??= (async () => {
		const failures = [];
		for (const release of [() => app.current?.fiber.dispose(), disposeProxy]) try {
			await release();
		} catch (error) {
			failures.push(error);
		}
		if (failures.length === 1) throw failures[0];
		if (failures.length > 1) throw new AggregateError(failures, "dsh: profile cleanup failed");
	})();''','''	const app = {};
	const failures = [];
	const startup = Promise.withResolvers();
	let disposal, diagnostics, uninstallFailLoud, onTerm, onInt;
	const drainReload = async () => {
		// Before readiness HMR waits on appReady; its own disposer releases that wait.
		if (!app.ready) return;
		const hmr = app.current.get("hmr");
		if (!hmr) return;
		// An in-flight refresh can await Include or loader.await(), which both
		// depend on HMR's disposer. Fence its queue BEFORE unloading the root.
		if (hmr.executing.getStore()) hmr.closing = true;
		else await hmr.runExclusive(() => { hmr.closing = true; });
	};
	const dispose = () => disposal ??= startup.promise.then(async () => {
		const releases = [
			["reload", drainReload],
			// boot() already owns root disposal on startup failure.
			["root", app.booted && (() => app.current.fiber.dispose())],
			["proxy", disposeProxy],
			["diagnostics", diagnostics && (() => diagnostics.fiber.dispose())],
			["SIGTERM", onTerm && (() => process.off("SIGTERM", onTerm))],
			["SIGINT", onInt && (() => process.off("SIGINT", onInt))],
			["failLoud", uninstallFailLoud]
		];
		for (const [name, release] of releases) {
			if (!release) continue;
			const start = performance.now(), previous = failures.length;
			teardown.publish({ profile: options.profile, name, phase: "start", start });
			try {
				await release();
			} catch (error) {
				failures.push(error);
			} finally {
				teardown.publish({ profile: options.profile, name, phase: "end", start, duration: performance.now() - start, errors: failures.slice(previous) });
			}
		}
		if (failures.length === 1) throw failures[0];
		if (failures.length > 1) throw new AggregateError(failures, "dsh: profile cleanup failed");
	});''')
 s=sub(s,'''\t\tprocess.on("SIGTERM", () => {
			interrupt(0);
		});
		process.on("SIGINT", () => {
			interrupt(130);
		});
		installFailLoud(NAME, process, async () => {
			await app.current?.fiber.dispose();
		});''','''		onTerm = () => interrupt(0);
		onInt = () => interrupt(130);
		process.on("SIGTERM", onTerm);
		process.on("SIGINT", onInt);
		uninstallFailLoud = installFailLoud(NAME, process, dispose);''')
 s=sub(s,'\t\t\tapp.current = hostCtx;', '''			app.current = hostCtx;
			// Cordis 4.1 logs and consumes _unload errors. Keep this per-root
			// exporter alive through teardown, just as boot does for startup logs.
			diagnostics = new hostCtx.constructor();
			diagnostics.logger = hostCtx.logger;
			diagnostics.logger.exporter({ export({ type, fiber, args }) {
				if (type === "error" && fiber?.deref()?.state === 5) failures.push(args[0] instanceof Error ? args[0] : new Error(String(args[0])));
			} });''')
 s=sub(s,'exit: (code) => void shutdown.shutdown(code),','exit: (code) => void shutdown.shutdown(code).catch((error) => console.error("dsh: cleanup failed", error)),')
 s=sub(s,'\t\tif (!signalShutdown.signal.aborted && ctx.fiber.state === 2 && ctx.get("loader") !== void 0) appReady.commit();','''		app.booted = true;
		const loader = ctx.get("loader");
		if (loader?.suiteFailure) throw loader.suiteFailure;
		if (!signalShutdown.signal.aborted && ctx.fiber.state === 2 && loader !== void 0) {
			appReady.commit();
			app.ready = true;
		}
		startup.resolve();''')
 s=sub(s,'\t\t\tawait dispose();\n\t\t} catch (cleanupError)', '\t\t\tstartup.resolve();\n\t\t\tawait dispose();\n\t\t} catch (cleanupError)')
 return s

def patch(src,dst,rel):
 # Whole replaced blocks keep tabs unambiguous for git diff --check and the strict parser.
 a,b=src.splitlines(True),dst.splitlines(True);out=f'--- a/{rel}\n+++ b/{rel}\n'
 for g in difflib.SequenceMatcher(None,a,b,autojunk=False).get_grouped_opcodes(2):
  i,k=g[0][1],g[0][3];j,l=g[-1][2],g[-1][4];out+=f'@@ -{i+1},{j-i} +{k+1},{l-k} @@\n'+''.join('-'+x for x in a[i:j])+''.join('+'+x for x in b[k:l])
 return out

def make():
 def orig(n):return git(repo,'show','HEAD:runtime/patches/'+n).decode()
 pins=json.loads(orig('pins.json'));series=orig('series');rules={}
 for name,path,fn in [('suite-identity.diff',loader,change_loader),('profile-lifetime.diff',profile,change_profile)]:
  new=G/'before'/path;a=new.read_text();b=fn(a);rel=prefix+path;delta=patch(a,b,rel);(R/'staged'/('loader.js' if path==loader else 'profile.js')).write_text(b);sp.run(['node','--check','--input-type=module'],input=b.encode(),check=True)
  (target,hunks),=rt['parse_unified_diff'](delta);assert target==rel and rt['apply_hunks'](a,hunks,name)==b;print(name,len(delta),sha(delta.encode()),sha(b.encode()));(pdir/name).write_text(delta);rules[name]=sha(delta.encode());pins['patches'][name]={ver:{rel:dict(before=sha(a.encode()),after=sha(b.encode()))}}
  series=series.replace('# HarmonyOS-only',name+'\n# HarmonyOS-only');android=pins['targetSets']['android'];pins['targetSets']['ohos'].insert(len(android),name);android.append(name)
  if path==profile:
   oh='zzzzzzzzzzzzzz-ohos-plugin-packages.diff';ohunks=dict(rt['parse_unified_diff']((pdir/oh).read_text()))[rel];pin=pins['patches'][oh][ver][rel];assert sha(rt['apply_hunks'](a,ohunks,oh).encode())==pin['after'];pin.update(before=sha(b.encode()),after=sha(rt['apply_hunks'](b,ohunks,oh).encode()))
 pins['profileBuild']={'patches':rules,'suite':{'name':'zichuan-suite','version':'1.0.0','root':'/opt/dsh/node_modules/zichuan-suite'}}
 (pdir/'series').write_text(series);(pdir/'pins.json').write_text(json.dumps(pins,indent=2,sort_keys=True)+'\n');
if __name__=='__main__':make()
