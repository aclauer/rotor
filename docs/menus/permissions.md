# Permission prompt

A Spotify login keeps the permissions (scopes) it was made with. Rotor asks for all of `SpotifyScopes.all` at login, so an older login may lack one added since. That login keeps working; only a feature that needs the missing permission asks for a new one, through `PermissionPrompt` in `lib/src/library/permission_prompt.dart`. Adding and removing artists uses it ([Library options](library-options.md)), and so does [Play in Rotor](../play-in-rotor.md).

- **Asking.** A feature calls `PermissionPrompt.ensure` with the scopes it needs, a title and a reason in its own words. If the login has them (`SpotifyAccount.hasPermissions`, which reads the stored grant and never the network), it answers true at once and nothing shows. A login whose permissions aren't known counts as lacking them.
- **The screen.** Log In Again and Not Now, with the reason below them (`ListRows.note`, which wraps, unlike the one-line message below a list). `ensure` answers true once a new login has the permissions, and the screen closes by itself. Not Now and MENU answer false; `ask` is the same but answers null for MENU, for a feature that treats going back differently.
- **Keeping the old login.** Log In Again logs in directly, without logging out first. The stored login is replaced only when the new one succeeds, so a cancelled or failed login, or one that can't be stored, changes nothing: the screen stays, with the message above the reason. It wraps too, and long text is drawn smaller rather than cut off. A new login that still lacks the permission says so too.
- **A login started elsewhere** that succeeds while the screen is open closes it too.
- **A new login** may be another account, so a feature loads what it needs again after a prompt. It starts a new session, as any login does: lists opened before it say the login ended until they are opened again.
- **What Spotify granted.** Spotify may leave `scope` out of a token answer when it's what was asked for. Then a login keeps the scopes it asked for, and a refresh keeps those it had.

[Library options](library-options.md) has its own Log In Again row, shown after Spotify refuses a change.

## Tests

`test/library/permission_prompt_test.dart` checks the prompt on a fake login: a login with the permission, the reason, Not Now, MENU, a cancelled login, a network failure, a successful one, one started elsewhere, one that still lacks the permission, and a long message on small phones and with Large Text. The scopes kept with the tokens are checked in `test/spotify/spotify_auth_service_test.dart`.
