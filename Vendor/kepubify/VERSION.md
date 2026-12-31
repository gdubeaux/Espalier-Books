# kepubify (bundled helper)

- Version: v5.1.0 (`kepubify-darwin-arm64`)
- Source: https://github.com/pgaskin/kepubify/releases/tag/v5.1.0
- SHA-256: `e9e1cb1fe9f2847fb04b6e268bc6cc691786240ec935f6bb37a56899d4cc4e27`
- License: MIT, see `LICENSE`

The program in this folder is unchanged from its makers. The build stops if its hash is another one.

- **In an app you build yourself,** it's copied as it is.
- **In the app you can download,** it's signed again for this app, because Apple requires that before it notarizes
  an app. Nothing else in it changes, but its hash does.

Before each run, Espalier Books checks that the helper is one of these two: the exact file with the hash above, or one with
the signature of Espalier Books' maker (`HelperCheck.swift`). To update: replace the binary, then change the version and the hash here, in
`Kepubify.swift` and in `project.yml`.
