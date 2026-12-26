# Contributing

## Build and test

```sh
scripts/build.sh      # makes build/Flipdex.app
scripts/test.sh
scripts/bench.sh      # popup speed, idle memory, idle CPU
```

Being lean is the main feature: run the bench after changes, and add no third-party packages.

## Never test with your real history

For manual tests, set `CLIPBOARD_DIR` to an empty folder and `CLIPBOARD_PASTEBOARD` to a test name. Your real history
and clipboard then stay untouched.

## Reporting problems

Report security problems privately with GitHub's "Report a vulnerability" button on the Security tab, not in a public
issue.

Never paste real clipboard contents into an issue or pull request. Use made-up examples.
