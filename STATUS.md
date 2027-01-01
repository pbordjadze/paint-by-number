commit: 13b39e2c4f5ed47f600a7be55c5584b045083b00
run: https://github.com/pbordjadze/paint-by-number/actions/runs/53199729847 (attempt 1)
core: success
regression: 30 cases: all pass
strings: strings_check: ok (906 catalog entries, 903 keys used by the sources; 0 missing and 0 stale translations: tools/l10n.py status)
budget: design budget: 6 over (a warning, not a failure): Settings' switches and pickers 9/8, the painting's More menu 10/7, Palette › Rows 8/4, Palette › Order 6/4, Edit's tool rail 17/7, #if UNRELEASED in App/ 192/100
developer site: 3 of 6 entitlements not yet on the developer site
release-tests: success
ipa: skipped

release-tests: 1066 tests: 1059 passed, 7 skipped, 1 only when run again
  passed when run again: CreateFlowTests/testTitleNamesThePainting(): Failed to get matching snapshots: Timed out while evaluating UI query.
  main thread stalls: 42 (43 s+, 25 s, 22 s, 19 s, 19 s, 17 s, …); stacks in release-tests/test-app.log
