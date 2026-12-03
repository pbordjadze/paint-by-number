commit: 6ed0a9b9eecbc65cda0c9fd1b872b3489bdebda5
run: https://github.com/pbordjadze/paint-by-number/actions/runs/47075640172 (attempt 1)
core: success
regression: 30 cases: all pass
strings: strings_check: ok (905 catalog entries, 902 keys used by the sources; 0 missing and 0 stale translations: tools/l10n.py status)
budget: design budget: 6 over (a warning, not a failure): Settings' switches and pickers 9/8, the painting's More menu 10/7, Palette › Rows 8/4, Palette › Order 6/4, Edit's tool rail 17/7, #if UNRELEASED in App/ 203/100
developer site: 3 of 6 entitlements not yet on the developer site
ipad: cancelled
ipad-ui: success
iphone: skipped
iphone-ui: skipped
release-tests: skipped
ipa: skipped

ipad: benchmark cancelled; 990 tests: 989 passed, 1 skipped
  main thread stalls: 47 (38 s, 30 s, 8 s, 7 s, 5 s, 4 s, …); stacks in ipad/test-app.log, ipad/shots/ipad-app.log
ipad-ui: 141 tests: 135 passed, 6 skipped, 1 only when run again
  passed when run again: CreateFlowTests/testTitleNamesThePainting(): Failed to get matching snapshots: Unable to perform work on main run loop, process main thread busy for 30.0s
  main thread stalls: 85 (130 s+, 27 s, 19 s, 17 s, 7 s, 5 s, …); stacks in ipad-ui/test-app.log
