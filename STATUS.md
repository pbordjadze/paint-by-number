commit: 0e99a44a47618740ec257e21fdd2b37a64f4e1c1
run: https://github.com/pbordjadze/paint-by-number/actions/runs/53270314433 (attempt 1)
core: success
regression: 30 cases: all pass
strings: strings_check: ok (906 catalog entries, 903 keys used by the sources; 0 missing and 0 stale translations: tools/l10n.py status)
budget: design budget: 6 over (a warning, not a failure): Settings' switches and pickers 9/8, the painting's More menu 10/7, Palette › Rows 8/4, Palette › Order 6/4, Edit's tool rail 17/7, #if UNRELEASED in App/ 192/100
developer site: 3 of 6 entitlements not yet on the developer site
ipad: success, on the same files in https://github.com/pbordjadze/paint-by-number/actions/runs/53249943317/job/164904964150
ipad-ui: success, on the same files in https://github.com/pbordjadze/paint-by-number/actions/runs/53249943317/job/164904964225
iphone: success
iphone-ui: failure
release-tests: success
ipa: success

iphone: 1004 tests: 1003 passed, 1 skipped
  main thread stalls: 18 (31 s, 8 s, 6 s, 3 s, 3 s, 3 s, …); stacks in iphone/test-app.log, iphone/shots/iphone-app.log
iphone-ui: tests failure; 141 tests: 121 passed, 1 failed, 19 skipped, 2 only when run again
  passed when run again: CreateFlowTests/testTitleNamesThePainting(): Failed to get matching snapshots: Unable to perform work on main run loop, process main thread busy for 30.0s
  failed: DynamicTypeUITests/testNewPaintingTitleAndSamples(): XCTAssertTrue failed - Text cut short: 'Museum'
  passed when run again: PaintingTipsTests/testOneTapOnMoreOpensItsMenuUnderTheTip(): Failed to get matching snapshots: Lost connection to the application (pid 27566). (Underlying Error: Couldn’t communicate with a helper application. Try your operation again. If that fails, quit and relaunch the application and try again. The connection to service created from an endpoint was invali
  main thread stalls: 74 (44 s, 38 s+, 6 s, 6 s, 6 s, 5 s, …); stacks in iphone-ui/test-app.log
  crash reports: 1 in iphone-ui/crashes/
release-tests: 916 tests: 916 passed

on main, an entry cancelled or with no report most likely gave its turn to a newer push while it waited, whose run covers this commit (or it ran past its time limit: the run's page says which)
