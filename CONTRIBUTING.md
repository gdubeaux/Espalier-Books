# Contributing to Espalier Books

Thank you for wanting to help. One person maintains Espalier Books in their spare time. There's no promised support, and an answer may take a while or not come. Please don't take silence personally.

## Report a bug

Use the [bug form](https://github.com/gdubeaux/Espalier-Books/issues/new?template=bug.yml). It asks for your Kobo's model and software version, because many problems depend on them. A few clear steps that show the problem help most.

**Please don't attach your Kobo's library, a backup of it, or a book.** The library can include your reading history and details of your Kobo account, and most books are under copyright. Check your screenshots for a serial number or an email address, too.

## Suggest a change

Espalier Books is meant to stay small. For anything bigger than a small fix, please [open a suggestion](https://github.com/gdubeaux/Espalier-Books/issues/new?template=suggestion.yml) before you write code, so you don't spend time on something that won't be merged. A good idea may still get a no.

## Send a pull request

1. Keep it to one change, and say what it changes for the person using the app.
2. Run the tests, and add one for what you fixed.
3. **Don't try new code that writes to a Kobo on your own Kobo first.** The tests make a small disk image that stands in for one. `KoboTests.swift` and `KoboLibraryTests.swift` show how.
4. Use invented or public domain books in tests, never a book you bought.
5. Leave the bundled kepubify program as it is. The maintainer updates it, because the build and the app both check that it's the right one.

Changes to what Espalier Books writes on a Kobo get the most careful review. Nothing is merged without one.

By sending a pull request, you agree that your work is shared under the [MIT license](LICENSE) of Espalier Books.

## Run the tests

```sh
cd EspalierCore && swift test
```

A test run that is cut short can leave a made-up Kobo connected, and Finder doesn't show it. `hdiutil info` lists it, with a path that holds `EspalierTests-`. `hdiutil detach` and its mount point disconnect it.

A few tests run only when you ask for them:

| Command, in `EspalierCore` | What it does |
|---|---|
| `ESPALIER_SAMPLES=/some/folder swift test --filter SampleBooks` | Writes sample books to that folder, to try the app with |
| `ESPALIER_BOOKS=/folder/of/epubs swift test --filter RealBooks` | Edits and converts copies of your own books. It only reads the originals |
| `ESPALIER_ONLINE=1 swift test --filter realDatabases` | Looks up well-known books in Wikidata |
| `ESPALIER_KOBO_DB=/path/to/copy.sqlite swift test --filter realLibrary` | Adds series to a copy of your own Kobo's library, on a made-up Kobo. It needs a library that lists books in the `Espalier` folder, or in the one you name with `ESPALIER_KOBO_FOLDER`. It never changes the file you name |

## How the download is made

`Tools/check-release` looks through every file of a finished app, and stops if it finds something that must not be in it, such as the path of a home folder, an email address or a book. It can also look for words from a list of your own that stays outside the repository. Without a list, add `--no-words`.

`Tools/release` builds the app, signs it, checks it and makes the zip file. Only the maintainer can sign the download, have Apple notarize it and publish it. To try the same steps on your Mac, without a certificate and without sending anything:

```sh
Tools/release build --commit "$(git rev-parse HEAD)" --no-words --dry-run
```

`Tools/test-check-release` and `Tools/test-release` test the two tools.
