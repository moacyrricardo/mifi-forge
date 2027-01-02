# Contributing

## What goes in which PR

A feature PR carries everything a user sees about that feature, so `main` never has docs that lag
behind the code. Pages are served straight from `main /docs`, so merging publishes them.

| What | Where |
|---|---|
| Code, tests, the spec (`specs/NNN-*.md`) | the feature PR |
| `README.md` and the guides in `docs/*.md` | the same feature PR |
| Pages text (`docs/index.*`, `docs/pt-br/`, `docs/zh/`) | the same feature PR, when the feature appears on the site; all three languages together |
| Pages screenshots (`docs/assets/*.png`) | the same feature PR, when the UI on them visibly changes; regenerate every language from demo data (`?mock`) |
| UI strings | the same feature PR, with PT and 中文 (`node newui/tools/i18n-check.mjs` at 0 missing) |
| The `?v=` cache stamp in `newui/*.html` | re-run `newui/tools/stamp-version.sh` after the last js/css change |
| Docs-only changes (site layout, typos) | their own `docs:` PR |
| A release | **no PR**: a tag on `main` after the merges (see below) |

## Releases

- The code has no version strings, so a release changes nothing in the repo.
- Tag `main` and publish a GitHub release with notes; there is no changelog file.
- Attach all seven assets every time, rebuilt or carried over with their checksums verified:
  `nui-sms.dex`, `nui-smsrx.apk`, `iw`, `wpa_supplicant`, `wpa_cli`, `wpa_passphrase`, `SHA256SUMS`.
  `install.sh` downloads them from `releases/latest`.
- Version: patch for fixes only, minor for a new user-visible feature.

## Commits

- One logical change per commit; every commit builds and passes the tests.
- Subject prefix: `spec-NNN` for spec work, `docs:` for docs, `i18n:` for translations.
- Tests before a PR: `sh nui-api/tests/run.sh` and `node newui/tools/smoke.mjs`.
- Public docs never contain real network names, MAC addresses, IPs or passwords.
