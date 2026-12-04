commit: 1519a636c04d160b5932f5e2a7516401829d9c51
run: https://github.com/pbordjadze/paint-by-number/actions/runs/47142995472 (attempt 1)
core: success
regression: 30 cases: all pass
strings: strings_check: ok (905 catalog entries, 902 keys used by the sources; 0 missing and 0 stale translations: tools/l10n.py status)
budget: design budget: 6 over (a warning, not a failure): Settings' switches and pickers 9/8, the painting's More menu 10/7, Palette › Rows 8/4, Palette › Order 6/4, Edit's tool rail 17/7, #if UNRELEASED in App/ 203/100
developer site: 3 of 6 entitlements not yet on the developer site
ipad: success
ipad-ui: success, on the same files in https://github.com/pbordjadze/paint-by-number/actions/runs/47075640172/job/144203845895
iphone: success
iphone-ui: success
release-tests: success
ipa: success

ipad: 990 tests: 989 passed, 1 skipped
  main thread stalls: 47 (33 s, 21 s, 7 s, 5 s, 4 s, 4 s, …); stacks in ipad/test-app.log, ipad/shots/ipad-app.log
iphone: 990 tests: 989 passed, 1 skipped
  main thread stalls: 39 (24 s, 19 s, 12 s+, 7 s, 4 s, 3 s, …); stacks in iphone/test-app.log, iphone/shots/iphone-app.log
iphone-ui: 141 tests: 122 passed, 19 skipped
  main thread stalls: 93 (30 s, 6 s, 5 s, 4 s, 4 s, 4 s, …); stacks in iphone-ui/test-app.log
release-tests: 890 tests: 890 passed
