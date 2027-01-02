commit: 0e99a44a47618740ec257e21fdd2b37a64f4e1c1
run: https://github.com/pbordjadze/paint-by-number/actions/runs/53249943317 (attempt 1)
core: success
regression: 30 cases: all pass
strings: strings_check: ok (906 catalog entries, 903 keys used by the sources; 0 missing and 0 stale translations: tools/l10n.py status)
budget: design budget: 6 over (a warning, not a failure): Settings' switches and pickers 9/8, the painting's More menu 10/7, Palette › Rows 8/4, Palette › Order 6/4, Edit's tool rail 17/7, #if UNRELEASED in App/ 192/100
developer site: 3 of 6 entitlements not yet on the developer site
ipad: success
ipad-ui: success
iphone: skipped
iphone-ui: skipped
release-tests: skipped
ipa: skipped

ipad: 1004 tests: 1003 passed, 1 skipped
  main thread stalls: 44 (28 s, 15 s, 9 s, 4 s, 4 s, 4 s, …); stacks in ipad/test-app.log, ipad/shots/ipad-app.log
ipad-ui: 141 tests: 135 passed, 6 skipped, 2 only when run again
  passed when run again: CreateFlowTests/testTitleNamesThePainting(): Failed to get matching snapshots: Timed out while evaluating UI query.
  passed when run again: MakingOfUITests/testStartPlaysTheShowAndSkipOpensThePainting(): Failed to get matching snapshots: Unable to perform work on main run loop, process main thread busy for 30.0s
  main thread stalls: 98 (38 s, 36 s, 21 s, 18 s, 17 s, 17 s, …); stacks in ipad-ui/test-app.log
