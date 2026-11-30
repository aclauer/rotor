# Contributing

All changes reach `main` through a pull request, which is squash-merged. CI checks the rules below on every pull request.

## Commits on branches

- One sentence, starting with a capital letter, describing the change at a high level.
- No trailing period.
- No commit body.

```
Add angle-to-step conversion for the click wheel
```

## Pull request titles

The PR title becomes the commit message on `main`.

```
<type>: <description>
```

| Type    | Use for                                              |
|---------|------------------------------------------------------|
| `feat`  | New user-facing behavior                             |
| `fix`   | Bug fixes                                            |
| `perf`  | Speed or memory improvements                         |
| `chore` | Everything else: docs, tests, refactors, CI, tooling |

The description is lowercase, except for proper nouns and other words that are normally capitalized (Spotify, iOS, Android). If a description starts with a proper noun that CI rejects, add it to `proper_nouns` in `.github/scripts/check-conventions.sh`.

```
feat: add haptic ticks to the click wheel
fix: reconnect to Spotify after the app resumes
```
