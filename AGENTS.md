# xcinfo — Agent Instructions

`xcinfo` is a command line tool for macOS that lists Xcode releases from xcodereleases.com, shows details about a version, downloads and installs Xcode from Apple's Developer Portal, and lists or removes installed Xcode applications.

## Architecture

- SwiftPM package only, no Xcode project. Swift 6 language mode with full strict concurrency, deployment target **macOS 13**
- Targets:
  - `xcinfo`: the executable. `ArgumentParser` commands in `Sources/xcinfo/SubCommands`, one file per subcommand. Commands parse options, set the logger with `withDependencies` and call `Core`. No logic beyond that
  - `xcinfoCore`: all behaviour. `Core` is the entry point; every side effect goes through a client in `Dependencies.swift`, read with `@Dependency`
  - `OlympUs`: Apple ID sign-in and developer portal session (an `actor`)
  - `XCIFoundation`: `Logger`, Keychain access and small extensions
- Dependency injection uses swift-dependencies (no TCA). One client per concern (`xcodeReleases`, `credentials`, `authentication`, `downloads`, `extraction`, `processes`, `fileSystem`, `keychain`, `workspace`, `logger`, `prompt`), declared with `@DependencyClient` and `DependencyKey` (`liveValue` and an unimplemented `testValue`). Use the built-in `\.continuousClock` and `\.date` for time
- Dependencies come through SPM only. In `Package.swift`, list `dependencies` alphabetically by URL and give every Swift target `swiftSettings` (warnings are errors)
- The release list comes from the xcodereleases.com API v1 (`/api/1/all.json`), decoded with the official `XcodeReleases` package. Its `Xcode` is Equatable and Hashable over all fields, so ordering goes through `isOlder(than:)` / `sortedNewestFirst()` and release identity through `isSameRelease(as:)`; xcinfo's own `Release` enum maps `ReleaseKind` (unknown kinds included)

## Concurrency

- Async work is `async`/`await`. No Combine, no completion-handler chains, no `DispatchQueue`, locks, semaphores or `Timer`s in our code. Progress from callback APIs (URL session delegates, `PKSignedContainer`) is bridged with `AsyncStream` and consumed in a `for await` loop; mutable progress state lives in that loop, never in a captured `var`
- Shared mutable state lives in an `actor`. Everything else is a value type or a `final class` with only `let` properties
- Values that cross actors are `Sendable`, and closures stored in clients are `@Sendable`
- No global or static `var`s. Use `static let` or put the state in an actor
- `@preconcurrency import`, `@unchecked Sendable` and `nonisolated(unsafe)` only where a dependency truly forces it, with a one-line comment at that place saying why. Current site: `Rainbow` (global color switch, wrapped once in `Logger.isANSIEnabled`)
- Don't fix a diagnostic with `-strict-concurrency=minimal`, `swiftLanguageModes: [.v5]` or by wrapping work in an unstructured `Task` to hop isolation

## Terminal I/O

- `xcinfoCore` never prints. It reports typed `OutputEvent`s (section, message with a style, verbose, check, progress) through the `logger` dependency and asks through the `prompt` dependency (`PromptClient`, backed by the in-house `ConsolePrompt`). No `print`, `readLine`, `getpass` or ANSI styling in `Core`, `OlympUs` or the clients
- Queries (`list`, `installed`, `info`) return data; the CLI renders it as text (`Presentation.swift`) or JSON
- `TerminalRenderer` (XCIFoundation) owns the terminal: stdout for status and results, stderr for warnings and errors, colors only on a terminal without `NO_COLOR`, one updating progress line on a terminal and 10 % milestones when piped, `--quiet` and `--json`
- Ctrl-C (or `SIGTERM`) during a download goes through `InterruptSignals` (XCIFoundation: `sigaction` plus a self-pipe read as an async sequence): it cancels the download task, the downloader saves the resume data, and the command exits with 128 + signal. After the first signal the default action is restored, so a second Ctrl-C quits at once. Cached resume data is checked (`ResumeData`) before URLSession sees it, because URLSession raises an exception for invalid data
- Downloads use parallel HTTP range requests (`ParallelDownload.swift`, default 8 connections, `--connections`). A `bytes=0-0` probe learns the length and validator (strong ETag or Last-Modified, sent as `If-Range`); a server without range support, or one that ignores a range later, falls back to the single-connection `URLSession` download task. `PieceQueue` (actor) owns the pieces and the `.part` file and writes with `pwrite`; an idle connection splits the largest remaining piece. A failing piece retries alone (`maximumRetries` in a row without progress) before the download stops. Progress lives in `<file>.part` + `<file>.part.json` in the caches folder and is saved every 5 s, on Ctrl-C and on failure. Range requests send `Accept-Encoding: identity` and reuse the shared cookie storage, so `ADCDownloadAuth` goes with every piece
- Verified by hand on 2026-11-19: a download from Apple over several connections, pausing it with Ctrl-C and resuming it on the next run
- Archive formats are detected by content (`ArchiveFormat`: `xar!` for .xip, `AEA1` for .aea), never by extension. Signed-only .aea (profile `hkdf_sha256_hmac__none__ecdsa_p256`) is extracted with AppleArchive after `AEASigningTrust` validates the embedded chain with SecTrust: root pinned by SHA-256 (Apple Root CA - G3), intermediate "Apple Platform Signing ECC CA 1 - G1". A failed trust or signature check fails closed and never falls back to `archiveutil`; other profiles use `archiveutil extractXcodeAEA` (macOS 15+), otherwise exit 6. Test fixtures in `Tests/xcinfoCoreTests/Fixtures/AEA` come from `make-fixtures.sh` with a throwaway chain; never commit Apple's leaf certificate or real archives
- Verified by hand on 2026-11-17 with the real Xcode 27.3 beta 2 .aea (profile 0, 2.17 GB): `extract` through AppleArchive with the chain check, progress to 100 %, about 44 s; the result passes `codesign --verify` and `spctl --assess`. Not yet verified: the archiveutil fallback and `install --archive-path` with an .aea
- Each "Xcode" link in the API carries its own `checksums.sha1` and `sizeInBytes`; an archive is checked against the link it came from (by file name, else by format), size first, then SHA-1 with `ArchiveChecksum`, which streams the file in chunks. A mismatch after a download is `CoreError.sizeMismatch` or `.checksumMismatch` (exit 5, file kept); for `--archive-path` it is a warning and a confirmation. `--no-verify` skips the check
- `DownloadSource` orders the listed links .xip first, then .aea; when Apple's download listing is known it keeps the listed archives Apple offers and adds offered archives that are not listed (without checksum). A failed download (HTTP status, unauthorized, timeout) moves on to the next link; Ctrl-C and resumable failures do not. No address is ever derived from another link
- Verified by hand on 2026-12-21 with the API v1 list (release build): `download 27.3` of the .xip with size and SHA-1 checked against its link and the existing file reused on a second run, `download 27.3 --archive-format aea` with the .aea's listed SHA-1, and pausing a download with Ctrl-C and resuming it on the next run with the same archive. Not yet verified: a real fallback from .xip to .aea
- Simulator runtimes (`install --runtimes`, `runtimes`, TUI `t`) come only from the target Xcode's `xcodebuild -downloadPlatform <platform>` (Xcode 26 and later), run through `processes.stream` without sudo and without xcinfo's Apple session; earlier Xcode is refused with exit 64 before anything is downloaded. `-architectureVariant` is passed only for an explicit `--universal` or `--apple-silicon`. During `install` a failed runtime is a warning with the retry command and exit 0; the `runtimes` command fails with exit 5. xcodebuild prints the percentage in the user's locale (decimal comma in German)
- Verified by hand on 2026-12-21 (release build): `runtimes 27.3 watchos` and `tvos` with progress, installation and the success message, and `install 27.2 --runtimes ios, watchos` (download, SHA-1, extraction, setup, then both runtimes). Also verified on 2026-12-21: `t` in the terminal UI, and on 2026-12-22: the runtime choice in the terminal UI install dialog. Not yet verified: a failing runtime
- After the confirmation, `uninstall` offers the simulator runtimes whose platform and version (major.minor) match an SDK of that Xcode and of no other installed Xcode, listed with that Xcode's `simctl runtime list -j`; on a yes it deletes them with `simctl runtime delete <identifier>` before the Xcode is moved. A failed delete is a warning; `--keep-runtimes` skips the question. Verified by hand on 2026-12-21: `uninstall 27.2` offered and deleted its iOS and watchOS runtimes and moved Xcode to the Trash. When the removed Xcode was the target of `/Applications/Xcode.app` or of `xcode-select -p` (both read before the removal), `uninstall` offers `switchXcode` to the newest remaining final release, changing only what pointed to the removed one; declining or a failed prompt only warns with the `xcinfo switch` command, and without another Xcode the dead link is removed. Not yet verified by hand
- `uninstall` moves the app to the Trash through `fileSystem.trashItem` and asks with the full path; `--delete-permanently` uses `fileSystem.removeItem`. Never delete an Xcode without that confirmation
- Verified by hand on 2026-11-17: `install --archive-path … --installation-directory <folder> --no-symlink --no-xcode-select` (SHA-1 check, extraction, Gatekeeper, codesign, the sudo steps) and `uninstall` choosing that copy and moving it to the Trash
- Every failure maps to an exit code in `Error.exitCode`; keep the table in the README and in `xcinfo --help` in sync

## Behaviour that must not change

- CLI subcommands, flags and their defaults. The 1.x aliases `--xip-path`, `--preserve-xip`, `--no-sleep`/`--sleep` and `--use-system-unxip` were removed in 3.0.0; removing a flag needs a major release
- The text output of `list` and `installed` when piped
- The cache file `~/Library/Caches/xcinfo/xcinfo-v1.json`
- One Keychain item, service and account `xcinfo`, holding a versioned `VaultContents` (account name, sessions per account). It is read at most once per run through `KeychainVault` and written at most once per run, after the download authorization succeeded. The old items `xcinfo.appleid`, `xcinfo.session`, `xcinfo.cookies` and the `cookies` user defaults key are migrated once and deleted
- The Apple ID password is never stored, logged or sent: it comes from `XCINFO_APPLE_PASSWORD` or a prompt, only when a new sign-in is needed, and goes only into the SRP computation

## Terminal UI

- `XCInfoTUI` is a small in-house full-screen UI (no third-party TUI library). `TUIModel` holds the groups and the selection and turns keys into `TUICommand`s; `TUIRenderer` draws a model into exactly `height` lines of `width` characters, so rendering is tested as plain strings; `TerminalSession` owns raw mode, the alternate screen and key polling
- Resizes are picked up by checking the size on every tick, not with a signal handler. Every exit path, Ctrl-C included, restores the terminal
- Actions run inside the full-screen view as a child task: Core's output events and questions arrive through `TUISession` (logger and an async `PromptClient`) in the same input stream as the keys. Questions open `TUIDialog`s; secrets are shown as dots and not kept after Return. Esc or Ctrl-C cancels the action task; a cancelled question answers every later one with "cancelled", and sudo is never run with an empty password
- macOS does not show its Keychain dialog while the terminal UI is in raw mode. The terminal UI therefore reads the Keychain lazily, once, when a download or install first needs it: it hands the terminal back in cooked mode for the read (`TUISession.withTerminalReleased`), pauses key reading, and returns to raw mode with pending input discarded. "Try the Keychain again" after a refused read leaves the full-screen view completely. `-v` or `XCINFO_DEBUG_KEYCHAIN=1` logs the terminal state used for the read
- Verified by hand on 2026-11-17: an install inside the terminal UI (release build), with the Keychain dialog appearing at the first action, download or verification, extraction with progress and the setup steps
- `SIGTERM` and `SIGHUP` end the UI through `InterruptSignals` and restore the terminal
- Look: one accent color (cyan). `TUIStyle` holds `Style`, `Background` and `Span`; `line(_:width:)` truncates and pads spans by their plain width, so every frame stays exactly `width` wide. With `usesColors` off (`NO_COLOR`, no terminal) the same text is drawn without escape sequences and every marker stays visible (`›` for the selection, `[ Yes ]` for the chosen answer)
- Header bar with the counts and the active Xcode (`Core.selectedXcode(among:)`, from `xcode-select -p`, marked ★); rows with ● installed, ○ available, ✕ not installable, colored release tags, and date and size columns that drop out on narrow lists; section rules and a scroll bar when the list overflows; key chips in the help line
- Links in the details are OSC 8 hyperlinks only with colors; every line of a wrapped address links to the full URL and the size stays outside the link. `unstyled`, `unstyledWidth` and `columns(before:)` / `columns(from:)` treat OSC 8 as zero-width
- Dialogs have rounded corners in the accent color and dim everything behind them; the chosen answer is highlighted without changing the keys or the default. The running step spins on the existing 100 ms key-polling tick, never while the terminal is handed over
- Looked at by hand on 2026-12-21 (release build): the restyled list. Not yet verified by hand: clicking OSC 8 links, a light terminal theme, the spinner and colored progress bar during a real download, and the highlighted dialog answer

## Apple sign-in

- `OlympUs` signs in with SRP-6a (`signin/init`, `signin/complete`, RFC 5054 2048-bit group, SHA-256, PBKDF2 for `s2k` / `s2k_fo`) and sends a hashcash stamp in `X-Apple-HC`. The password never leaves the machine
- The SRP and big-integer code is checked against the RFC 5054 test vectors and a fake server in the tests. Verified against Apple's live service on 2026-11-17: SRP with `s2k`, two-factor authentication with a trusted-device code, trust, session, download authorization, the start of a download, and reusing the session stored in the `xcinfo` Keychain item on the next run, also with the reduced cookie set and the in-memory cookie store, without a Keychain write when nothing changed, and pausing a download with Ctrl-C and resuming it on the next run. A fresh sign-in with the service key from the sign-out redirect and the 30 s request timeout was verified on 2026-11-17 (the 5 s timeout made the App Store Connect session request fail). Not yet verified live: `s2k_fo`, SMS codes, and accounts without two-factor authentication. Treat every change to the protocol as unverified until someone signs in by hand
- Every password prompt names which password it wants: `Apple ID password for <account> (not your Mac password):` and `Mac administrator password for <user> (sudo):`, each after one line saying why it is needed. A rejected Apple ID password (`-20101`) ends the run without a retry
- Cookies live in the in-memory `HTTPCookieStorage.xcinfo`, shared by the sign-in and download sessions, never in `HTTPCookieStorage.shared` (persisted to a plain file). The session is written to the Keychain only when its headers or kept cookie values changed
- The stored session keeps only the cookies in `HTTPCookie.sessionCookieNames` plus the `DES…` trust cookie, on `apple.com` domains and not expired. `ADCDownloadAuth` is never stored: Apple renews it on every download authorization, which runs before every download and every resumed download. Removing a name from that list can break session reuse; check it with two runs of `xcinfo download <version> -v`, the second must log "Reusing valid session."
- `xcinfo download <version> -v` logs each sign-in request with its HTTP status and Apple's error codes, without secrets; use it when a sign-in fails
- Never sign in to Apple from tests or automation, and never read a developer's stored credentials: repeated attempts can lock the account

## Swift syntax

- Don't add explanatory comments; names and tests carry the meaning. The exception is the one-line justification at a concurrency escape hatch
- In `switch` statements, use `case let` pattern binding, not `let` inside the case
- In computed properties, use switch expressions (trailing expression, no `return`)
- No new namespaces of static functions (`enum` or `struct` that only groups static helpers). Put logic in extensions, initializers or computed properties on the type that owns the data
- Prefer `FormatStyle` over `Formatter` subclasses and `Duration` over `Double` seconds in new code. Existing formatters stay as they are unless the output is meant to change
- Format with SwiftFormat using the repository's `.swiftformat` (140 columns; it reads `.swift-version`). Run `swiftformat .` before every commit and keep `swiftformat --lint .` passing

## Testing

- Use **Swift Testing**, not XCTest: `@Test` with backtick sentence-style names, `#expect` / `#require`, parameterized tests with `arguments:` for tables
- Override dependencies with `withDependencies`; every dependency a test does not set stays unimplemented and fails the test when it is called (`Core.test(...)` in the test support does this for `Core`)
- HTTP goes through `StubServer` / `StubURLProtocol`; files go into a `TemporaryDirectory`
- Tests never touch the network, the real Keychain, `sudo` or `/Applications`
- A known bug gets a test for the correct behaviour wrapped in `withKnownIssue` with a one-line reason; a test that would crash or hang the process is `.disabled` with the reason

## Build & verify

- `swift build` and `swift test` for the inner loop
- `make` builds the universal release binary (`swift build -c release --arch arm64 --arch x86_64`); `make install` copies it from `--show-bin-path`
- A change is finished when `swift build`, `make` and `swift test` pass with zero warnings in our targets
- Safe smoke tests: `swift run xcinfo list`, `swift run xcinfo installed`, `swift run xcinfo info latest`. They only read xcodereleases.com and Spotlight
- Never run `install`, `download`, `uninstall` or `cleanup`, and never sign in to Apple, as part of automated verification: they need credentials, `sudo`, or delete data
- Use `DEVELOPER_DIR` to pick another Xcode, never `sudo xcode-select`

## Git

- Never commit to `master` directly; work on a branch. Don't push or open a pull request unless asked
- Commit in small, focused steps, each with a passing build and test suite. Never commit with failing tests or new warnings
- No AI attribution in commit messages: no `Co-Authored-By` or similar trailers
- Don't name other projects in commit messages, code or file headers
- Commit messages: concise, single line when possible, **third person**, describing what the commit does (`Adds …`, `Updates …`, `Replaces …`), not what the developer did (`Add …`)
