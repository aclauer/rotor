# Contributing

All changes reach `main` through a pull request, which is squash-merged. CI checks the rules below on every pull request.

## No AI co-authors

Commits must never credit an AI tool: no `Co-authored-by` trailer naming an AI tool, no "Generated with" lines, and no AI tool as the author or committer. Human and bot co-authors are fine. The same applies to pull request titles and descriptions, and every commit that reaches `main` is checked again.

## Commits on branches

- One sentence, starting with a capital letter, describing the change at a high level.
- No trailing period.
- No commit body. `Co-authored-by` trailers are allowed.
- A commit GitHub makes when it squash-merges a pull request into the branch keeps its PR title format.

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
