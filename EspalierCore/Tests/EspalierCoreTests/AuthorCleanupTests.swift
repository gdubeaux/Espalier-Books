@testable import EspalierCore
import Testing

@Suite struct AuthorCleanupTests {
    private func book(_ authors: String, sort: String = "") -> BookMetadata {
        var book = BookMetadata()
        (book.title, book.authors, book.authorSort) = ("T", authors, sort)
        return book
    }

    @Test(arguments: [
        ("BAUM, L. FRANK", "L. Frank Baum"), ("Simmons, Dan", "Dan Simmons"), ("SIMMONS, DAN", "Dan Simmons"), ("DAN SIMMONS", "Dan Simmons"),
        ("Dan  Simmons (Author)", "Dan Simmons"), ("Simmons, Dan, 1948-2026", "Dan Simmons"),
        ("Le Guin, Ursula K.", "Ursula K. Le Guin"), ("García Márquez, Gabriel", "Gabriel García Márquez"),
        ("Corey, James S.A.", "James S. A. Corey"), ("J.R.R. Tolkien", "J. R. R. Tolkien"), ("J K Rowling", "J. K. Rowling"),
        ("Terry Pratchett and Neil Gaiman", "Terry Pratchett & Neil Gaiman"),
        ("Pratchett, Terry; Gaiman, Neil", "Terry Pratchett & Neil Gaiman"),
        ("Dan Simmons, Martha Wells", "Dan Simmons & Martha Wells"),
        ("Simmons, Dan, Wells, Martha", "Dan Simmons & Martha Wells"),
        ("Dan Simmons & Simmons, Dan", "Dan Simmons"), ("King, Martin Luther, Jr.", "Martin Luther King, Jr."),
        ("GEORGE MCDONALD FRASER", "George McDonald Fraser"), ("FLANN O'BRIEN", "Flann O'Brien"),
    ]) func tidies(_ messy: String, _ tidy: String) {
        #expect(AuthorCleanup.edits(for: [book(messy)], among: [])[0]?.authors == tidy)
        #expect(AuthorCleanup.edits(for: [book(tidy)], among: [])[0] == nil)
    }

    @Test(arguments: ["", "Unknown", "Dan Simmons", "CLAMP", "bell hooks", "TJ Klune", "Martin Luther King, Jr.",
                      "Pierre Menard (Translator)", "Simon and Schuster", "Voltaire", "Ursula K. Le Guin", "村上春樹"])
    func leavesAlone(_ name: String) { #expect(AuthorCleanup.edits(for: [book(name)], among: [])[0] == nil) }

    @Test func usesOneSpelling() {
        let list = ["J.K. Rowling", "JK Rowling", "Emile Zola", "Émile Zola", "Emile Zola", "Dan Simmons", "dan simmons"].map { book($0) }
        let result = zip(list, AuthorCleanup.edits(for: list, among: list)).map { $1?.authors ?? $0.authors }
        #expect(Set(result) == ["J. K. Rowling", "Émile Zola", "Dan Simmons"] || Set(result) == ["JK Rowling", "Émile Zola", "Dan Simmons"])
        #expect(AuthorCleanup.edits(for: [book("Emile Zola")], among: [book("Émile Zola")])[0]?.authors == "Émile Zola")
    }

    @Test func fixesTheSortName() {
        #expect(AuthorCleanup.edits(for: [book("Dan Simmons", sort: "Dan Simmons")], among: [])[0]?.authorSort == "Simmons, Dan")
        #expect(AuthorCleanup.edits(for: [book("Dan Simmons", sort: "Simmons, Dan")], among: [])[0] == nil)
        let messy = book("SIMMONS, DAN", sort: "SIMMONS, DAN")
        #expect(AuthorCleanup.edits(for: [messy], among: [])[0]?.applied(to: messy).authorSort == "Simmons, Dan")
    }
}
