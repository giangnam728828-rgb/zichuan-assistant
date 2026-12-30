Canonical build/diagnostics.txt, build/hvigor.log and build/build-identity.json come from the requested base check: check-arkts.sh --with-forks --werror on official public OpenHarmony SDK 26.0.0.38.
Subdirectory build/base-check/ repeats raw files plus stdout-stderr.log and temp-config/ profiles (temp-config/build-profile.json5 and entry__build-profile.json5 both show "runtimeOS": "OpenHarmony").
build/hms-stubs/ is the --werror run WITH NONOFFICIAL minimal HMS stubs (HMS itself uncompiled/unverified); wrapper exit 1 due to --werror warnings policy while hvigor itself exited 0 with 0 errors.
build/hms-stubs-warnonly/ is the same NONOFFICIAL HMS stubs run WITHOUT --werror: exit 0, 0 compile errors (522 own warnings, 593 dependency warnings).
Full --full product HAP build and audit-hap.py audit were NOT executed (BLOCKED_AOT_UNAVAILABLE); build/HAP_SHA256.txt and build/hap-audit-report.txt explicitly record NOT_RUN.
