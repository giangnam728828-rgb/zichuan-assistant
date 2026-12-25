# Phase 0 PR-2 — Gradle standalone reproducibility debt

**Inspection base:** `9a4b1bef6639c7e11a8b4595e98d1897519efea0`  
**Inspection date:** 2026-12-26  
**Scope:** documentation only; no Gradle/Flutter build behavior changed.

## Verified repository facts

1. A recursive Git tree inspection found only `app/android/gradle/wrapper/gradle-wrapper.properties`. The repository does not track `gradlew`, `gradlew.bat`, or `gradle-wrapper.jar`.
2. The tracked wrapper properties point at `https://mirrors.cloud.tencent.com/gradle/gradle-9.3.1-all.zip`. The file has no `distributionSha256Sum` entry.
3. `app/android/settings.gradle.kts` currently declares Android Gradle Plugin `9.1.1` and Kotlin Android plugin `2.4.0`. These are observations, not approval to upgrade or downgrade them.
4. The existing `.github/workflows/android.yml` explicitly comments that Flutter's build step generates `gradlew` and that the following JVM-test step uses that generated wrapper. The current supported CI sequence is therefore Flutter bootstrap/build followed by Gradle JVM tests, not a direct `./gradlew` invocation from a clean source checkout.
5. This PR does not change the Flutter build bootstrap, Gradle distribution URL/version, plugin versions, or Android build/signing settings.

## Current status

- **Flutter-bootstrap path:** retain the existing workflow path; do not describe the project as unbuildable merely because the wrapper script is not checked in.
- **Standalone Gradle from a clean checkout:** not independently reproducible from the tracked files alone. This is an explicit debt, not a passing validation.
- **Wrapper checksum/provenance:** the current distribution URL has no tracked SHA-256 checksum; no checksum has been invented or added.

## Why no wrapper is added in PR-2

A safe wrapper addition must use the official Gradle Wrapper generation mechanism, match the distribution actually selected by the Flutter bootstrap, and record a verified distribution checksum. The checked-in repository currently does not provide enough evidence that a hand-added wrapper would match the generated CI wrapper. Introducing an unverified wrapper or changing the Gradle version here could break the existing Flutter path, so this PR records the debt without making that change.

## Required follow-up

Before claiming standalone reproducibility, collect from a successful Flutter-bootstrap job:
- exact generated `gradle-wrapper.properties` and wrapper JAR/script provenance;
- exact Gradle distribution URL, version, and upstream SHA-256;
- generated wrapper/runtime versions used by the Android JVM test job.

Then compare those artifacts with the candidate official wrapper generated for the repository. Only after the versions and hashes match should a separate, narrowly scoped change add tracked wrapper files. Until then, standalone Gradle remains **NOT VERIFIED**.
