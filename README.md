# Espalier Books

Espalier Books is a Mac app for Kobo e-readers.
It tidies the details of your own EPUB books, converts them to KEPUB (Kobo's own kind of EPUB) and copies them to your Kobo over USB.

An espalier is a fruit tree trained to grow flat, one level of branches above another. This app does something like it for books: you tidy the authors, put each series in order, and nothing changes until you say so. Say it ih-SPAL-yer, or ess-pa-lyay as in French.

Espalier Books works on copies: the books you open from your Mac are never changed. A book you open from the Kobo's own `Espalier` folder is different. If you copy it back with **Replace**, the new copy takes the place of the one there.

> [!WARNING]
> **Espalier Books can change your Kobo's library database.** It does this only when you choose **Add Series to Kobo Library**, **Add Series** or **Fix**. If it goes wrong, the Kobo may stop showing books, or lose your reading progress, highlights and collections. Espalier Books saves a backup on your Mac first. Please read the next section before you use any of them.

## What Espalier Books changes on your Kobo

When you connect a Kobo, Espalier Books only reads from it. It writes to the Kobo only when you choose one of these:

| You choose | What changes on the Kobo |
|---|---|
| **Copy to Kobo** | Your books are added to a folder called `Espalier`. If a book is already there, Espalier Books asks before replacing it. |
| **Add Series to Kobo Library** (or **Add Series**, at the bottom of the window) | In the library database (`.kobo/KoboReader.sqlite`), Espalier Books fills in the series name, number and ID of the books in the `Espalier` folder. It changes nothing else in the database. |
| **Fix** (shown only when the Kobo has renamed a book) | The book gets its file name back. Then Espalier Books does the same as **Add Series to Kobo Library**. |

### How Espalier Books protects the library

- It warns you first if it hasn't been tested with your Kobo's software version.
- Before each change, it copies the library database to your Mac. It keeps the last ten backups of each Kobo.
- It leaves the library alone if the database looks damaged, or if it doesn't recognize the layout. If the library looks damaged, it also looks for an earlier backup on your Mac and tells you what it found.
- It makes the whole change or none of it. Then it reads the library back from the Kobo to check it.
- If the Kobo is unplugged before Espalier Books is done, it tells you whether anything was written and what to do next. If something was, it also tells you which backup to use.

### What can still go wrong

- **The Kobo is unplugged during the change.** In tests on a made-up Kobo, the library survived this every time, but a real Kobo may behave differently. Keep the cable in until Espalier Books is done, eject the Kobo, and wait for "It's safe to unplug it."
- **A new Kobo software version works differently.** Espalier Books warns you about a version it hasn't been tested with, but it can't tell you what's different. Look at the tested list below, and look again after your Kobo updates itself.
- **The backup covers the library only.** It doesn't contain your books, so keep the original files.

Espalier Books comes with no warranty, and you use it at your own risk.

### How to go back to a backup

These are the same steps as in the app, under **Help › Espalier Books Help**.

Going back also undoes everything the Kobo has saved since that backup, such as reading progress, highlights and collections. Use a backup only on the Kobo it came from, and only if that Kobo's software version is still the same.

1. Connect the Kobo. In Espalier Books, choose **Books › Show Kobo Backups in Finder**. Or in Finder, choose **Go › Go to Folder** and enter `~/Library/Application Support/io.demandinggeek.kobo-backups`.
2. Quit Espalier Books. The backups are in folders named by date and time. Open the one from just before the change. If its name has "Kobo" and four characters after it, check that this Kobo's serial number ends in them.
3. Open the Kobo in another Finder window. Press ⇧⌘. (Shift, Command and period) to show hidden files, then open the `.kobo` folder.
4. Copy `KoboReader.sqlite`, and any file whose name starts with `KoboReader.sqlite-`, from the Kobo to a new folder on your Mac. If something goes wrong, you can put them back.
5. On the Kobo, delete the files whose names start with `KoboReader.sqlite-`. There may be none.
6. Copy `KoboReader.sqlite` from the backup into the `.kobo` folder, and choose **Replace**.
7. Eject the Kobo, then unplug it.

## Tested Kobo software

| Kobo | Kobo software | Espalier Books |
|---|---|---|
| Kobo Clara 2E | 4.38.23697 | 1.0 |

A version is listed here once it has passed two tests: one on a copy of a real library, and one by hand on a real Kobo. On any other version, Espalier Books warns you before it adds series, and you can still copy books without adding them. It checks the version, not the model, so another Kobo model with a listed version gets no warning.

To find your software version, tap **More › Settings › Device information** on the Kobo. Or connect it, and hold the pointer over its name in the toolbar of Espalier Books.

## Download and first open

You need a Mac with Apple silicon and macOS 27 or later.

1. Download the zip file from the [latest release](https://github.com/gdubeaux/Espalier-Books/releases/latest), and open it if your browser hasn't done so.
2. Move Espalier Books to your Applications folder and open it. macOS asks whether you want to open an app from the internet. Choose **Open**.
3. Connect your Kobo and tap **Connect** on its screen. If macOS asks whether Espalier Books may use files on a removable volume, choose **Allow**.

If you chose Don't Allow, open **System Settings › Privacy & Security › Files & Folders** and turn on **Removable Volumes** for Espalier Books.

Espalier Books doesn't update itself or check for updates. New versions appear on the [releases page](https://github.com/gdubeaux/Espalier-Books/releases).

## Copy your first books

1. Drop your EPUBs on the window, or press ⌘O.
2. Select a book to edit its details. Select several to edit them together.
3. Choose **Copy to Kobo**. With nothing selected, Espalier Books copies every book in the list.
4. Eject the Kobo with ⌘E, wait for "It's safe to unplug it", then unplug it. The Kobo adds the books to its library.

**To fill the Kobo's Series tab,** connect the Kobo again after step 4 and choose **Books › Add Series to Kobo Library**. It takes a second connection because the Kobo has to add the books first.

## What it does

- **Edits book details:** title, authors, author sort name, series, number, language, publisher, description and cover. For several books at once: authors, series, numbers, language and publisher.
- **Looks up series online,** when you ask: the name and the number. It can also replace a title with the one it found. You see what was found before anything is added.
- **Cleans up author names:** "BAUM, L. FRANK" becomes "L. Frank Baum", and each author gets one spelling across the list. Names it can't be sure of stay as they are.
- **Numbers a series** in the order of the list.
- **Converts to KEPUB and copies to the Kobo,** then reads each copy back to check it.
- **Adds series to the Kobo's library,** after a backup.
- **Can start titles with the series,** such as "Oz 01 – The Wonderful Wizard of Oz", for a Kobo you sort by title. Only the copy on the Kobo gets the longer title.
- **Saves a copy** as EPUB or KEPUB on your Mac.

## Privacy

Espalier Books has no account, no ads and no analytics. It goes online only when you choose **Look Up**. The search starts as soon as the Look Up window opens, for the selected books, or for the whole list if none is selected.

| Service | What Espalier Books sends for each book | What it's for |
|---|---|---|
| [Wikidata](https://www.wikidata.org) | The title or part of it, the book's language and, if the title isn't enough, the first author's last name | Series, number and title |

Like any website, Wikidata also sees your IP address. Espalier Books tells it the app's name, version and web page, as Wikidata asks of every app. It never sends the book itself, its file name, or anything from your Kobo.

On your Mac, Espalier Books keeps the library backups and a few small settings. It deletes its working copies of your books when you quit. A backup can include your reading history and details of your Kobo account, so don't share one.

To remove Espalier Books, delete the app and the folder `~/Library/Application Support/io.demandinggeek.kobo-backups`. That deletes the backups too. Its settings stay in `~/Library/Preferences/io.demandinggeek.espalier-books.plist`, which you can delete too.

## Limits

- Books with DRM are refused. Espalier Books never removes DRM.
- Edits and the list are kept only until you quit. Copy the books to your Kobo or save a copy to keep your edits. Espalier Books asks first if you quit, or remove a book, with edits you'd lose.
- Espalier Books doesn't list the books already on your Kobo. To edit one from the Kobo's `Espalier` folder, open it like any other EPUB, then copy it back with **Replace**.
- If you copy a book again, the new copy replaces the first one, even if you changed its title or author. Espalier Books asks first.
- Connect one Kobo at a time. With two connected, Espalier Books writes to neither.
- Wikidata doesn't know every book, and the names of a series can differ. Espalier Books doesn't select a match it isn't sure of.
- An edited description is saved as plain text. One you don't edit keeps its formatting.
- Only a cover's image file is replaced. A cover page that draws its own text, or an SVG or WebP cover, may still show the old one.
- The conversion to KEPUB also removes a timestamp and a "book producer" entry that some book tools add.
- Very large books are refused: more than 2 GB unpacked, or with a single file over 256 MB inside.
- Put books in the Kobo's `Espalier` folder only with Espalier Books. With macOS 27, a book copied there in Finder can get the same hidden short name as another. The Kobo then renames one to something like `FSCK0000.000` and doesn't show it. Espalier Books notices this at the next connection and offers to fix it.
- If the Kobo is unplugged during a copy, a hidden file ending in `.part` can stay in the `Espalier` folder. The next copy removes it.
- Espalier Books is in English only.

## Build it yourself

You need an Apple silicon Mac with macOS 27 and Xcode 27. The first build downloads ZIPFoundation from GitHub.

```sh
xcodebuild -quiet -project Espalier.xcodeproj -scheme Espalier -configuration Release -derivedDataPath build build
cp -R "build/Build/Products/Release/Espalier Books.app" /Applications/
```

If Espalier Books is already in your Applications folder, move it to the Trash before the second line.

If you change `project.yml` or add a file to `App/`, run `xcodegen generate` first ([XcodeGen](https://github.com/yonaskolb/XcodeGen)). An app you build yourself is signed for your Mac only, so macOS may ask about removable volumes again after each build.

Run the tests with `cd EspalierCore && swift test`. They use small disk images that stand in for a Kobo, so you don't need a real one. [CONTRIBUTING](CONTRIBUTING.md) says more about them.

## Help and upkeep

One person maintains Espalier Books in their spare time. There's no promised support, and an answer may take a while or not come. If you've found a bug, please use the [bug form](https://github.com/gdubeaux/Espalier-Books/issues/new?template=bug.yml). To help, see [CONTRIBUTING](CONTRIBUTING.md). To report a security problem, see [SECURITY](SECURITY.md).

## Licenses

Espalier Books is under the [MIT license](LICENSE). It includes:

| | Version | License |
|---|---|---|
| [kepubify](https://github.com/pgaskin/kepubify), which does the conversion | v5.1.0, [source and hash](Vendor/kepubify/VERSION.md). In the download, it's signed again for this app and otherwise unchanged | MIT, [text](Vendor/kepubify/LICENSE) |
| [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) | 0.9.21 | MIT, [text](Vendor/ZIPFoundation/LICENSE) |

kepubify itself includes Go and three Go modules: `htmlstream`, `pflag` and `golang.org/x/text` ([their licenses](Vendor/kepubify/THIRD-PARTY-LICENSES.txt)). All four license texts are also in the app, under **Espalier Books › About Espalier Books**. Wikidata's data is [CC0](https://creativecommons.org/publicdomain/zero/1.0/).

Independent: not affiliated with, endorsed by or sponsored by Rakuten Kobo Inc. Kobo is a trademark of its owner.

Built with Claude. This is an independent project, not affiliated with or endorsed by Anthropic.
