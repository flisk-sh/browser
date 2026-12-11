# Interface languages

Each language is one flat JSON file (`<code>.json`) with `{named}` placeholders and a `_meta` block (code, name, native, rtl, tier, caps).
Missing keys fall back to English per key. `bun mac/i18n/check.ts` validates placeholders, reports coverage and names missing import and profile strings. `build.sh` runs it and copies the files into the app.

Honest scope: en is authored and is the source of every key. Every other catalog is machine-translated by Claude and unreviewed, and is marked `tier: machine` in the picker. Run `bun mac/i18n/check.ts` for the current key count, the number of catalogs, per-catalog coverage and the greeting count; those numbers change with the catalogs, so they are not written here. de, uk, ja, ar, hi and zh-Hans also translate the on-device strings (`lang.translate_*`), so their coverage is a little higher. A missing key falls back to English on its own.
No 500-language promise: machine translation of UI strings at that scale cannot be checked. The six `greetings*.json` files hold the picker's greetings (the same greeting can appear more than once and is merged). `greetings.json` is the part where most entries are unchecked by a native speaker.
Add a language: copy en.json, translate, set `_meta`, add a greetings entry. Force a language: `BROWSER_LANG=<code>`; demo: `BROWSER_DEMO=language`.
