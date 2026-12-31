import Testing

/// Compares first. A failed `#expect(a == b)` can print both sides, which for a library is the whole library.
func expectSame<Value: Equatable>(_ a: Value, _ b: Value, _ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation) {
    let isSame = a == b
    #expect(isSame, comment, sourceLocation: sourceLocation)
}
