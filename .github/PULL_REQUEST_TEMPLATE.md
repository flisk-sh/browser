## Summary

What changes, and why.

## Adding a feature (answer each)

1. Which layer owns it?
2. What is the typed contract?
3. Does it persist state?
4. What are the text and JSON outputs?
5. Which docs and tests changed?
6. What is the size and startup impact?

Skip this section for bug fixes and docs-only changes.

## Bug fix

- [ ] The fix lands with a test that fails before the fix. Test file and name:

## Tests

Commands run and their results (`bun test`, and `sh mac/selftest.sh` if you touched `mac/`):

```
```

## Ran the freshly built binary

Absolute path used, happy path, local fixture, and whether stderr was clean:

```
```

## Checklist

- [ ] `bun test` passes.
- [ ] Docs (README, ARCHITECTURE, ROADMAP) are updated where behaviour changed.
- [ ] No new dependency, or each new dependency is pinned and its reason is written above.
- [ ] No secrets, tokens, personal paths or private URLs in the diff.
- [ ] No emojis in prose or commit messages.
- [ ] Renderers still open no sockets, and page text is still treated as data.
