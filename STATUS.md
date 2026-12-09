commit: e3e68a4d6a2becf798f98cee87032ed56e3552d0
run: https://github.com/pbordjadze/paint-by-number/actions/runs/48226627692 (attempt 2)
core: success
regression: 30 cases: all pass
strings: strings_check: ok (905 catalog entries, 902 keys used by the sources; 0 missing and 0 stale translations: tools/l10n.py status)
budget: design budget: 6 over (a warning, not a failure): Settings' switches and pickers 9/8, the painting's More menu 10/7, Palette › Rows 8/4, Palette › Order 6/4, Edit's tool rail 17/7, #if UNRELEASED in App/ 203/100
developer site: 3 of 6 entitlements not yet on the developer site
ipad: success
ipad-ui: success
iphone: skipped
iphone-ui: skipped
release-tests: skipped
ipa: skipped

ipad: 990 tests: 989 passed, 1 skipped
  main thread stalls: 33 (19 s, 16 s, 5 s, 4 s, 4 s, 4 s, …); stacks in ipad/test-app.log, ipad/shots/ipad-app.log
ipad-ui: 141 tests: 135 passed, 6 skipped, 1 only when run again
  passed when run again: CreateFlowTests/testTitleNamesThePainting(): Failed to get matching snapshots: Unable to perform work on main run loop, process main thread busy for 30.0s
  main thread stalls: 104 (58 s+, 23 s, 18 s, 14 s, 14 s, 12 s, …); stacks in ipad-ui/test-app.log
