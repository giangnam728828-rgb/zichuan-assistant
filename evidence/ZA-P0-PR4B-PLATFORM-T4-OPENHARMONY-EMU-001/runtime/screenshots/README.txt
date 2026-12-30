All screenshots below are ONIRO EMULATOR SYSTEM screens only; product HAP was never installed (see test-matrix.csv).
- oniro-lockscreen-emulator-system-run52686794271-vnc.png: real VNC framebuffer capture of the Oniro v7.0.7 ARM64 emulator system lockscreen (clock 05:39, 30 Dec Wed, system navigation bar), taken in workflow run 52686794271 at ~12 min after TCG boot before shutdown. Same image SHA-256 and run.sh launch parameters.
- oniro-vnc-1.png: VNC capture from the authoritative run 52688625198 (captured after HDC facts collection when display had entered idle screen-off/saver; metadata json alongside records RFB 368x720).
- oniro-hdc-snapshot.jpeg: snapshot_display pulled over HDC in run 52688625198 (display idle at capture time). Its presence proves snapshot_display + hdc file recv worked on the real guest.
- hdc-snapshot.log and vnc-capture.log: raw command/tool logs for the captures.
