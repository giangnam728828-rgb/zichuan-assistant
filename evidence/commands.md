# 实际命令及原始记录

本地时区 UTC+8。字段转录的连接器快照独立列示。04 / 04b 为未成功的可选匿名快照尝试，详见主报告，非代码检查。

### 01-env · exit 0
2026-12-30T20:15:17.476960+08:00 → 2026-12-30T20:15:17.517601+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
python3 -I -B -c 'import sys,os,platform,time; print(sys.version,platform.platform(),platform.machine(),platform.freedesktop_os_release()["PRETTY_NAME"],time.tzname,sys.flags,sep="\n")'
```
[环境与结果](<raw/01-env/result.json>) · [stdout 473 B](<raw/01-env/stdout>) · [stderr 0 B](<raw/01-env/stderr>)

### 02-git · exit 0
2026-12-30T20:15:17.554354+08:00 → 2026-12-30T20:15:17.562509+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
git --version
```
[环境与结果](<raw/02-git/result.json>) · [stdout 19 B](<raw/02-git/stdout>) · [stderr 0 B](<raw/02-git/stderr>)

### 03-refs · exit 0
2026-12-30T20:15:17.592020+08:00 → 2026-12-30T20:15:21.098332+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
git ls-remote https://github.com/giangnam728828-rgb/zichuan-assistant.git 'refs/heads/*' refs/pull/5/head
```
[环境与结果](<raw/03-refs/result.json>) · [stdout 3152 B](<raw/03-refs/stdout>) · [stderr 0 B](<raw/03-refs/stderr>)

### 06-patch · exit 0
2026-12-30T20:16:15.070227+08:00 → 2026-12-30T20:16:19.273838+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
python3 -I -B public.py https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/7a9030c7ab2f7c0f8a26a6898d97ab3d8d84e667/evidence/reference/fix001.full-index.diff
```
[环境与结果](<raw/06-patch/result.json>) · [stdout 14719 B](<raw/06-patch/stdout>) · [stderr 87 B](<raw/06-patch/stderr>)

### 07-digests · exit 0
2026-12-30T20:16:19.307780+08:00 → 2026-12-30T20:16:19.319236+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
sha256sum out/raw/06-patch/stdout /root/za004.UMR5p3Vm/review/reference/fix001.full-index.diff /root/za-fix001.UaqkS3J3/fixed/tooling/ohos/run-gates.py /root/za-fix001.UaqkS3J3/fixed/tooling/ohos/tests/run-gates.test.py
```
[环境与结果](<raw/07-digests/result.json>) · [stdout 474 B](<raw/07-digests/stdout>) · [stderr 0 B](<raw/07-digests/stderr>)

### 08-candidate · exit 0
2026-12-30T20:16:19.362164+08:00 → 2026-12-30T20:16:19.390076+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
python3 -I -B -c 'from pathlib import Path; h=[x.split()[0] for x in Path("out/raw/07-digests/stdout").read_text().splitlines()]; assert h==["8428fb3cc86b9b7e70838fdc2220ec9e729e8a4d666e9086171355a111bbbac8"]*2+["dd3e78db3372582cc3244e8e54f05cf755d929b063059cbf44564e35e91a1320","5ae5a96d165f526ac99c590bfcd97efa439c0b42a6b5757d07662bd7555a27fd"];print("All four SHA-256 values match")'
```
[环境与结果](<raw/08-candidate/result.json>) · [stdout 30 B](<raw/08-candidate/stdout>) · [stderr 0 B](<raw/08-candidate/stderr>)

### 09-clone · exit 0
2026-12-30T20:16:19.431729+08:00 → 2026-12-30T20:16:23.899318+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
git clone --reference /root/za-fix001.UaqkS3J3/fixed --single-branch --no-tags --branch ai/phase0-pr5-complete-ci-gates https://github.com/giangnam728828-rgb/zichuan-assistant.git repo
```
[环境与结果](<raw/09-clone/result.json>) · [stdout 0 B](<raw/09-clone/stdout>) · [stderr 2208 B](<raw/09-clone/stderr>)

### 10-head · exit 0
2026-12-30T20:16:23.940046+08:00 → 2026-12-30T20:16:23.996318+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git log -1 '--format=%H %T %P %D'
```
[环境与结果](<raw/10-head/result.json>) · [stdout 203 B](<raw/10-head/stdout>) · [stderr 0 B](<raw/10-head/stderr>)

### 11-before · exit 0
2026-12-30T20:16:24.027929+08:00 → 2026-12-30T20:16:24.506220+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git status --porcelain=v1 --untracked-files=all
```
[环境与结果](<raw/11-before/result.json>) · [stdout 0 B](<raw/11-before/stdout>) · [stderr 0 B](<raw/11-before/stderr>)

### 12-before-sha · exit 0
2026-12-30T20:16:24.563459+08:00 → 2026-12-30T20:16:24.582804+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
sha256sum tooling/ohos/run-gates.py tooling/ohos/tests/run-gates.test.py
```
[环境与结果](<raw/12-before-sha/result.json>) · [stdout 195 B](<raw/12-before-sha/stdout>) · [stderr 0 B](<raw/12-before-sha/stderr>)

### 13-base · exit 0
2026-12-30T20:16:24.612574+08:00 → 2026-12-30T20:16:24.666755+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git merge-base f567728ac489115953ed7f110d2c3c39caaea68f HEAD
```
[环境与结果](<raw/13-base/result.json>) · [stdout 41 B](<raw/13-base/stdout>) · [stderr 0 B](<raw/13-base/stderr>)

### 14-ready · exit 0
2026-12-30T20:17:56.935000+08:00 → 2026-12-30T20:17:57.167977+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
python3 -I -B -c 'import subprocess as sp,hashlib,pathlib; g=lambda *c:sp.check_output(["git",*c]); assert g("status","--porcelain=v1","-uall")==b""; assert g("rev-parse","HEAD").strip()==b"5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22";assert g("branch","--show-current").strip()==b"ai/phase0-pr5-complete-ci-gates";assert hashlib.sha256(pathlib.Path("../out/raw/06-patch/stdout").read_bytes()).hexdigest()=="8428fb3cc86b9b7e70838fdc2220ec9e729e8a4d666e9086171355a111bbbac8";print("OK: clean worktree, head, branch and patch")'
```
[环境与结果](<raw/14-ready/result.json>) · [stdout 43 B](<raw/14-ready/stdout>) · [stderr 0 B](<raw/14-ready/stderr>)

### 15-check · exit 0
2026-12-30T20:17:57.204192+08:00 → 2026-12-30T20:17:57.217640+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git apply --check --whitespace=error-all ../out/raw/06-patch/stdout
```
[环境与结果](<raw/15-check/result.json>) · [stdout 0 B](<raw/15-check/stdout>) · [stderr 0 B](<raw/15-check/stderr>)

### 16-apply · exit 0
2026-12-30T20:17:57.263508+08:00 → 2026-12-30T20:17:57.274826+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git apply --whitespace=error-all ../out/raw/06-patch/stdout
```
[环境与结果](<raw/16-apply/result.json>) · [stdout 0 B](<raw/16-apply/stdout>) · [stderr 0 B](<raw/16-apply/stderr>)

### 17-files · exit 0
2026-12-30T20:17:57.314562+08:00 → 2026-12-30T20:17:57.325180+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
sha256sum tooling/ohos/run-gates.py tooling/ohos/tests/run-gates.test.py
```
[环境与结果](<raw/17-files/result.json>) · [stdout 195 B](<raw/17-files/stdout>) · [stderr 0 B](<raw/17-files/stderr>)

### 18-diff · exit 0
2026-12-30T20:17:57.369735+08:00 → 2026-12-30T20:17:57.479944+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git diff --full-index --no-ext-diff
```
[环境与结果](<raw/18-diff/result.json>) · [stdout 14719 B](<raw/18-diff/stdout>) · [stderr 0 B](<raw/18-diff/stderr>)

### 19-compare · exit 0
2026-12-30T20:17:57.530345+08:00 → 2026-12-30T20:17:57.542546+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
cmp out/raw/06-patch/stdout out/raw/18-diff/stdout
```
[环境与结果](<raw/19-compare/result.json>) · [stdout 0 B](<raw/19-compare/stdout>) · [stderr 0 B](<raw/19-compare/stderr>)

### 20-status · exit 0
2026-12-30T20:17:57.582868+08:00 → 2026-12-30T20:17:57.691701+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git status --porcelain=v1 --untracked-files=all
```
[环境与结果](<raw/20-status/result.json>) · [stdout 69 B](<raw/20-status/stdout>) · [stderr 0 B](<raw/20-status/stderr>)

### 21-node · exit 0
2026-12-30T20:17:57.723511+08:00 → 2026-12-30T20:17:57.762180+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
node --version
```
[环境与结果](<raw/21-node/result.json>) · [stdout 9 B](<raw/21-node/stdout>) · [stderr 0 B](<raw/21-node/stderr>)

### 22-cxx · exit 0
2026-12-30T20:17:57.797937+08:00 → 2026-12-30T20:17:57.810070+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
c++ --version
```
[环境与结果](<raw/22-cxx/result.json>) · [stdout 246 B](<raw/22-cxx/stdout>) · [stderr 0 B](<raw/22-cxx/stderr>)

### 23-contract · exit 0
2026-12-30T20:18:18.410999+08:00 → 2026-12-30T20:18:22.241840+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
python3 -I -B tooling/ohos/tests/run-gates.test.py -v
```
[环境与结果](<raw/23-contract/result.json>) · [stdout 799 B](<raw/23-contract/stdout>) · [stderr 5807 B](<raw/23-contract/stderr>)

### 24-whitespace · exit 0
2026-12-30T20:18:22.276876+08:00 → 2026-12-30T20:18:22.387681+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git diff --check
```
[环境与结果](<raw/24-whitespace/result.json>) · [stdout 0 B](<raw/24-whitespace/stdout>) · [stderr 0 B](<raw/24-whitespace/stderr>)

### 25-scope · exit 0
2026-12-30T20:18:22.429290+08:00 → 2026-12-30T20:18:22.599762+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git status --porcelain=v1 -uall --ignored
```
[环境与结果](<raw/25-scope/result.json>) · [stdout 69 B](<raw/25-scope/stdout>) · [stderr 0 B](<raw/25-scope/stderr>)

### 26-original-runner · exit 0
2026-12-30T20:19:31.789401+08:00 → 2026-12-30T20:19:31.835964+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git show 5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22:tooling/ohos/run-gates.py
```
[环境与结果](<raw/26-original-runner/result.json>) · [stdout 181635 B](<raw/26-original-runner/stdout>) · [stderr 0 B](<raw/26-original-runner/stderr>)

### 27-original-tests · exit 0
2026-12-30T20:19:31.869765+08:00 → 2026-12-30T20:19:31.915716+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git show 5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22:tooling/ohos/tests/run-gates.test.py
```
[环境与结果](<raw/27-original-tests/result.json>) · [stdout 39278 B](<raw/27-original-tests/stdout>) · [stderr 0 B](<raw/27-original-tests/stderr>)

### 28-base-digests · exit 0
2026-12-30T20:19:31.950182+08:00 → 2026-12-30T20:19:31.966458+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
sha256sum out/raw/26-original-runner/stdout out/raw/27-original-tests/stdout
```
[环境与结果](<raw/28-base-digests/result.json>) · [stdout 199 B](<raw/28-base-digests/stdout>) · [stderr 0 B](<raw/28-base-digests/stderr>)

### 29-stats · exit 0
2026-12-30T20:19:32.010063+08:00 → 2026-12-30T20:19:32.098296+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git diff --stat
```
[环境与结果](<raw/29-stats/result.json>) · [stdout 191 B](<raw/29-stats/stdout>) · [stderr 0 B](<raw/29-stats/stderr>)

### 30-author · exit 0
2026-12-30T20:19:32.142635+08:00 → 2026-12-30T20:19:32.191100+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
python3 -I -B -c 'import subprocess as sp; print("Git author configured:",sp.run(["git","var","GIT_AUTHOR_IDENT"],stdout=sp.DEVNULL,stderr=sp.DEVNULL).returncode==0)'
```
[环境与结果](<raw/30-author/result.json>) · [stdout 29 B](<raw/30-author/stdout>) · [stderr 0 B](<raw/30-author/stderr>)

### 31-independent · exit 0
2026-12-30T20:20:58.955025+08:00 → 2026-12-30T20:20:59.102629+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
python3 -I -B ../verify.py ../out
```
[环境与结果](<raw/31-independent/result.json>) · [stdout 2430 B](<raw/31-independent/stdout>) · [stderr 0 B](<raw/31-independent/stderr>)

### 32-status · exit 0
2026-12-30T20:20:59.142421+08:00 → 2026-12-30T20:20:59.247907+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git status --porcelain=v1 --ignored -uall
```
[环境与结果](<raw/32-status/result.json>) · [stdout 69 B](<raw/32-status/stdout>) · [stderr 0 B](<raw/32-status/stderr>)

### 33-precommit · exit 0
2026-12-30T20:22:08.337261+08:00 → 2026-12-30T20:22:08.513193+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
python3 -I -B -c 'from pathlib import Path as P;import subprocess as sp, json,re,os; raw=P("../out/raw"); assert all((raw/k/"exit-code").read_text().strip()=="0" for k in ("15-check","16-apply","19-compare","23-contract","24-whitespace","31-independent","32-status")); result=(raw/"23-contract/stderr").read_text(); assert len(re.findall(r"\.\.\. ok$",result,re.M))==35 and result.endswith("\nOK\n"); assert sp.check_output(["git","status","--porcelain=v1","-uall","--ignored"]).splitlines()==[b" M tooling/ohos/run-gates.py",b" M tooling/ohos/tests/run-gates.test.py"]; assert sp.check_output(["git","rev-parse","HEAD"]).strip()==b"5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22";assert json.loads(P("../out/before.json").read_text())["repository"]["pr5"]["baseRefOid"]=="f567728ac489115953ed7f110d2c3c39caaea68f";print("35 ok; exact paths, graph, SHA and diff checks verified; dsh helper available:",os.access("/root/.dsh/profiles/web/node_modules/.bin/dsh-connectors",os.X_OK))'
```
[环境与结果](<raw/33-precommit/result.json>) · [stdout 84 B](<raw/33-precommit/stdout>) · [stderr 0 B](<raw/33-precommit/stderr>)

### 34-add · exit 0
2026-12-30T20:22:08.544840+08:00 → 2026-12-30T20:22:08.605295+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git add -- tooling/ohos/run-gates.py tooling/ohos/tests/run-gates.test.py
```
[环境与结果](<raw/34-add/result.json>) · [stdout 0 B](<raw/34-add/stdout>) · [stderr 0 B](<raw/34-add/stderr>)

### 35-index-check · exit 0
2026-12-30T20:22:08.639546+08:00 → 2026-12-30T20:22:08.709646+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git diff --cached --check
```
[环境与结果](<raw/35-index-check/result.json>) · [stdout 0 B](<raw/35-index-check/stdout>) · [stderr 0 B](<raw/35-index-check/stderr>)

### 36-index · exit 0
2026-12-30T20:22:08.740853+08:00 → 2026-12-30T20:22:08.802328+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git diff --cached --full-index --no-ext-diff
```
[环境与结果](<raw/36-index/result.json>) · [stdout 14719 B](<raw/36-index/stdout>) · [stderr 0 B](<raw/36-index/stderr>)

### 37-compare · exit 0
2026-12-30T20:22:08.836004+08:00 → 2026-12-30T20:22:08.856259+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
cmp out/raw/06-patch/stdout out/raw/36-index/stdout
```
[环境与结果](<raw/37-compare/result.json>) · [stdout 0 B](<raw/37-compare/stdout>) · [stderr 0 B](<raw/37-compare/stderr>)

### 38-unstaged · exit 0
2026-12-30T20:22:08.886772+08:00 → 2026-12-30T20:22:08.928398+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git diff --exit-code
```
[环境与结果](<raw/38-unstaged/result.json>) · [stdout 0 B](<raw/38-unstaged/stdout>) · [stderr 0 B](<raw/38-unstaged/stderr>)

### 39-commit · exit 0
2026-12-30T20:22:08.957688+08:00 → 2026-12-30T20:22:09.135559+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git -c 'user.name=Coding AI' -c user.email=coding-ai@example.invalid commit -m 'ci(phase0): declare android-targets for 20 PR5 plugin prefix readers' -m 'Preserve existing needs and check the audited helper registrations, dynamic modes and exact edge set in the Stage 2 contract.' -m 'Task: ZA-P0-PR5-STAGE2-FIX-001-REMOTE-LAND-001'
```
[环境与结果](<raw/39-commit/result.json>) · [stdout 164 B](<raw/39-commit/stdout>) · [stderr 0 B](<raw/39-commit/stderr>)

### 40-head · exit 0
2026-12-30T20:22:09.172659+08:00 → 2026-12-30T20:22:09.202223+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git log -1 --format=%H%n%T%n%P%n%s
```
[环境与结果](<raw/40-head/result.json>) · [stdout 192 B](<raw/40-head/stdout>) · [stderr 0 B](<raw/40-head/stderr>)

### 41-commit-diff · exit 0
2026-12-30T20:22:09.245070+08:00 → 2026-12-30T20:22:09.293580+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git diff --full-index --no-ext-diff 5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22 HEAD
```
[环境与结果](<raw/41-commit-diff/result.json>) · [stdout 14719 B](<raw/41-commit-diff/stdout>) · [stderr 0 B](<raw/41-commit-diff/stderr>)

### 42-compare · exit 0
2026-12-30T20:22:09.324835+08:00 → 2026-12-30T20:22:09.329739+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
cmp out/raw/06-patch/stdout out/raw/41-commit-diff/stdout
```
[环境与结果](<raw/42-compare/result.json>) · [stdout 0 B](<raw/42-compare/stdout>) · [stderr 0 B](<raw/42-compare/stderr>)

### 43-postcommit · exit 0
2026-12-30T20:22:09.363777+08:00 → 2026-12-30T20:22:09.469075+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git status --porcelain=v1 --ignored -uall
```
[环境与结果](<raw/43-postcommit/result.json>) · [stdout 0 B](<raw/43-postcommit/stdout>) · [stderr 0 B](<raw/43-postcommit/stderr>)

### 44-ancestor · exit 0
2026-12-30T20:22:09.501358+08:00 → 2026-12-30T20:22:09.564346+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git merge-base --is-ancestor 5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22 HEAD
```
[环境与结果](<raw/44-ancestor/result.json>) · [stdout 0 B](<raw/44-ancestor/stdout>) · [stderr 0 B](<raw/44-ancestor/stderr>)

### 45-guard · exit 0
2026-12-30T20:22:49.267459+08:00 → 2026-12-30T20:22:49.277372+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
chmod 700 guard/pre-push
```
[环境与结果](<raw/45-guard/result.json>) · [stdout 0 B](<raw/45-guard/stdout>) · [stderr 0 B](<raw/45-guard/stderr>)

### 46-premote · exit 0
2026-12-30T20:22:49.319370+08:00 → 2026-12-30T20:22:50.852750+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git ls-remote origin refs/heads/ai/phase0-pr5-complete-ci-gates refs/pull/5/head refs/heads/ai/phase0-pr4a-dsh-suite-security
```
[环境与结果](<raw/46-premote/result.json>) · [stdout 228 B](<raw/46-premote/stdout>) · [stderr 0 B](<raw/46-premote/stderr>)

### 47-pregate · exit 0
2026-12-30T20:22:50.899158+08:00 → 2026-12-30T20:22:50.946107+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
python3 -I -B -c 'from pathlib import Path as P; refs={ref:sha for sha,ref in (line.split() for line in P("out/raw/46-premote/stdout").read_text().splitlines())};assert refs["refs/pull/5/head"]==refs["refs/heads/ai/phase0-pr5-complete-ci-gates"]=="5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22";assert refs["refs/heads/ai/phase0-pr4a-dsh-suite-security"]=="2e7f4fe807c172395c43503135e7789500e84e48";print("PR #5 and branch verified against pre-change SHA")'
```
[环境与结果](<raw/47-pregate/result.json>) · [stdout 49 B](<raw/47-pregate/stdout>) · [stderr 0 B](<raw/47-pregate/stderr>)

### 48-push · exit 0
2026-12-30T20:22:50.988289+08:00 → 2026-12-30T20:22:53.856026+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git -c core.hooksPath=/root/za-pr5-land.ndyxcTPz/guard -c credential.helper= -c 'credential.helper=/root/.dsh/profiles/web/node_modules/.bin/dsh-connectors git-credential' -c push.followTags=false push --porcelain origin refs/heads/ai/phase0-pr5-complete-ci-gates:refs/heads/ai/phase0-pr5-complete-ci-gates
```
[环境与结果](<raw/48-push/result.json>) · [stdout 175 B](<raw/48-push/stdout>) · [stderr 190 B](<raw/48-push/stderr>)

### 49-after · exit 0
2026-12-30T20:22:53.891730+08:00 → 2026-12-30T20:22:55.206412+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git ls-remote origin 'refs/heads/*' refs/pull/5/head
```
[环境与结果](<raw/49-after/result.json>) · [stdout 3152 B](<raw/49-after/stdout>) · [stderr 0 B](<raw/49-after/stderr>)

### 50-local · exit 0
2026-12-30T20:22:55.241628+08:00 → 2026-12-30T20:22:55.350277+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git status --short --branch --ignored -uall
```
[环境与结果](<raw/50-local/result.json>) · [stdout 76 B](<raw/50-local/stdout>) · [stderr 0 B](<raw/50-local/stderr>)

### 51-refcheck · exit 0
2026-12-30T20:23:19.698441+08:00 → 2026-12-30T20:23:19.725876+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
python3 -I -B -c 'from pathlib import Path; parse=lambda k:{ref:sha for sha,ref in (x.split() for x in Path("out/raw",k,"stdout").read_text().splitlines()) if ref.startswith("refs/heads/")}; a=parse("03-refs"); b=parse("49-after"); changed={k:(a[k],b[k]) for k in a if a[k]!=b[k]}; print(len(a),len(b),changed);assert a.keys()==b.keys() and changed=={"refs/heads/ai/phase0-pr5-complete-ci-gates":("5b2a7e0f94ee1de0f7f9cb1c4b1c3a37f9065a22","956733dce1615de4fc8ff1c631c00eec9b2e1953")};print("PASS: no other branches changed")'
```
[环境与结果](<raw/51-refcheck/result.json>) · [stdout 175 B](<raw/51-refcheck/stdout>) · [stderr 0 B](<raw/51-refcheck/stderr>)

### 52-prsync · exit 0
2026-12-30T20:23:19.760657+08:00 → 2026-12-30T20:23:20.801090+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git ls-remote origin refs/heads/ai/phase0-pr5-complete-ci-gates refs/pull/5/head refs/heads/ai/phase0-pr4a-dsh-suite-security
```
[环境与结果](<raw/52-prsync/result.json>) · [stdout 228 B](<raw/52-prsync/stdout>) · [stderr 0 B](<raw/52-prsync/stderr>)

### 53-remote-runner · exit 0
2026-12-30T20:23:20.844147+08:00 → 2026-12-30T20:23:22.216206+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
python3 -I -B public.py https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/956733dce1615de4fc8ff1c631c00eec9b2e1953/tooling/ohos/run-gates.py
```
[环境与结果](<raw/53-remote-runner/result.json>) · [stdout 181958 B](<raw/53-remote-runner/stdout>) · [stderr 87 B](<raw/53-remote-runner/stderr>)

### 54-remote-tests · exit 0
2026-12-30T20:23:22.262184+08:00 → 2026-12-30T20:23:23.376558+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
python3 -I -B public.py https://raw.githubusercontent.com/giangnam728828-rgb/zichuan-assistant/956733dce1615de4fc8ff1c631c00eec9b2e1953/tooling/ohos/tests/run-gates.test.py
```
[环境与结果](<raw/54-remote-tests/result.json>) · [stdout 41801 B](<raw/54-remote-tests/stdout>) · [stderr 87 B](<raw/54-remote-tests/stderr>)

### 55-remote-sha · exit 0
2026-12-30T20:23:23.410678+08:00 → 2026-12-30T20:23:23.423313+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
sha256sum out/raw/53-remote-runner/stdout out/raw/54-remote-tests/stdout
```
[环境与结果](<raw/55-remote-sha/result.json>) · [stdout 195 B](<raw/55-remote-sha/stdout>) · [stderr 0 B](<raw/55-remote-sha/stderr>)

### 56-identical · exit 0
2026-12-30T20:23:23.454640+08:00 → 2026-12-30T20:23:23.462660+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
cmp out/raw/53-remote-runner/stdout repo/tooling/ohos/run-gates.py
```
[环境与结果](<raw/56-identical/result.json>) · [stdout 0 B](<raw/56-identical/stdout>) · [stderr 0 B](<raw/56-identical/stderr>)

### 57-identical · exit 0
2026-12-30T20:23:23.506476+08:00 → 2026-12-30T20:23:23.512541+08:00
`/root/za-pr5-land.ndyxcTPz`
```sh
cmp out/raw/54-remote-tests/stdout repo/tooling/ohos/tests/run-gates.test.py
```
[环境与结果](<raw/57-identical/result.json>) · [stdout 0 B](<raw/57-identical/stdout>) · [stderr 0 B](<raw/57-identical/stderr>)

### 58-commit-files · exit 0
2026-12-30T20:24:13.847717+08:00 → 2026-12-30T20:24:13.894602+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git diff --name-status 'HEAD^' HEAD
```
[环境与结果](<raw/58-commit-files/result.json>) · [stdout 67 B](<raw/58-commit-files/stdout>) · [stderr 0 B](<raw/58-commit-files/stderr>)

### 59-full-pr · exit 0
2026-12-30T20:24:13.928621+08:00 → 2026-12-30T20:24:13.970569+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git diff --name-status f567728ac489115953ed7f110d2c3c39caaea68f HEAD
```
[环境与结果](<raw/59-full-pr/result.json>) · [stdout 221 B](<raw/59-full-pr/stdout>) · [stderr 0 B](<raw/59-full-pr/stderr>)

### 60-workflows · exit 0
2026-12-30T20:24:14.009688+08:00 → 2026-12-30T20:24:14.042474+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git diff --exit-code 'HEAD^' HEAD -- .github/workflows
```
[环境与结果](<raw/60-workflows/result.json>) · [stdout 0 B](<raw/60-workflows/stdout>) · [stderr 0 B](<raw/60-workflows/stderr>)

### 61-assert · exit 0
2026-12-30T20:24:14.074562+08:00 → 2026-12-30T20:24:14.137209+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
python3 -I -B -c 'from pathlib import Path as P; import hashlib as H,json; root=P("../out"); raw=root/"raw"; results=sorted(raw.glob("*/result.json")); seen=[]
for f in results:
 m=json.loads(f.read_text()); assert m["exit_code"]==int((f.parent/"exit-code").read_text());
 for s in ("stdout","stderr"):
  body=(f.parent/s).read_bytes();assert m[s]==dict(bytes=len(body),sha256=H.sha256(body).hexdigest())
 if not f.parent.name.startswith("04"):assert m["exit_code"]==0
 seen.append(f.parent.name)
print("Verified streams, result metadata and exit codes:",len(seen));print("Non-test exception: optional anonymous REST capture 04b 403; initial 04 curl did not launch.")
for k in ("06-patch","18-diff","36-index","41-commit-diff"):
 b=(raw/k/"stdout").read_bytes();assert H.sha256(b).hexdigest()=="8428fb3cc86b9b7e70838fdc2220ec9e729e8a4d666e9086171355a111bbbac8";print(k,len(b),H.sha256(b).hexdigest())
assert (raw/"58-commit-files/stdout").read_text().splitlines()==["M\ttooling/ohos/run-gates.py","M\ttooling/ohos/tests/run-gates.test.py"]; assert (raw/"43-postcommit/stdout").stat().st_size==0; assert all(z.startswith("956733dce1615de4fc8ff1c631c00eec9b2e1953") for z in (raw/"52-prsync/stdout").read_text().splitlines() if "pr5-complete" in z or "pull/5/head" in z);print("Remote PR head and branch synced; exactly two allowed files in HEAD^..HEAD; worktree clean.")'
```
[环境与结果](<raw/61-assert/result.json>) · [stdout 563 B](<raw/61-assert/stdout>) · [stderr 0 B](<raw/61-assert/stderr>)

### 62-clean · exit 0
2026-12-30T20:24:14.174638+08:00 → 2026-12-30T20:24:14.285207+08:00
`/root/za-pr5-land.ndyxcTPz/repo`
```sh
git status --porcelain=v1 -uall --ignored
```
[环境与结果](<raw/62-clean/result.json>) · [stdout 0 B](<raw/62-clean/stdout>) · [stderr 0 B](<raw/62-clean/stderr>)
