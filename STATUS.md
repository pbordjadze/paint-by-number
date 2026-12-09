commit: 44d5955fb7b7a0443e5ba6be284f697cdeb93ff7
run: https://github.com/pbordjadze/paint-by-number/actions/runs/48340184041 (attempt 1)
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

ipad: 999 tests: 998 passed, 1 skipped
  main thread stalls: 35 (33 s, 14 s, 8 s, 4 s, 4 s, 4 s, …); stacks in ipad/test-app.log, ipad/shots/ipad-app.log
ipad-ui: 141 tests: 135 passed, 6 skipped, 2 only when run again
  passed when run again: CreateFlowTests/testStartTappedEarlyStartsByItself(): Failed to get matching snapshots: Timed out while evaluating UI query.
  passed when run again: CreateFlowTests/testTitleNamesThePainting(): Failed to get matching snapshots: Unable to perform work on main run loop, process main thread busy for 30.0s
  main thread stalls: 122 (85 s, 37 s, 22 s, 21 s, 17 s, 12 s, …); stacks in ipad-ui/test-app.log
