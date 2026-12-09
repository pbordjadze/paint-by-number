commit: debab86debe0b693a85cee836f525d7f89371df4
run: https://github.com/pbordjadze/paint-by-number/actions/runs/48372749709 (attempt 1)
core: success
regression: 30 cases: all pass
strings: strings_check: ok (905 catalog entries, 902 keys used by the sources; 0 missing and 0 stale translations: tools/l10n.py status)
budget: design budget: 6 over (a warning, not a failure): Settings' switches and pickers 9/8, the painting's More menu 10/7, Palette › Rows 8/4, Palette › Order 6/4, Edit's tool rail 17/7, #if UNRELEASED in App/ 203/100
developer site: 3 of 6 entitlements not yet on the developer site
ipad: success, on the same files in https://github.com/pbordjadze/paint-by-number/actions/runs/48340184041/job/148432644234
ipad-ui: success, on the same files in https://github.com/pbordjadze/paint-by-number/actions/runs/48340184041/job/148432644357
iphone: no report (abandoned: never got a runner; re-run the job)
iphone-ui: success
release-tests: no report (abandoned: never got a runner; re-run the job)
ipa: abandoned

iphone-ui: 141 tests: 122 passed, 19 skipped, 1 only when run again
  passed when run again: CreateFlowTests/testTitleNamesThePainting(): Failed to get matching snapshots: Unable to perform work on main run loop, process main thread busy for 30.0s
  main thread stalls: 112 (54 s, 43 s+, 27 s, 5 s, 5 s, 4 s, …); stacks in iphone-ui/test-app.log
