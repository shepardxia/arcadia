import CraCore
import Foundation
import Testing

struct AddressWordTests {
    @Test func eachPartOfTheHostCanBeReplaced() {
        let url = "https://beta.apple.com/beta.apple.com"
        let host = NSRange(location: 8, length: 14)
        #expect(AddressWord.range(in: url, word: host, at: 9) == NSRange(location: 8, length: 4))
        #expect(AddressWord.range(in: url, word: host, at: 15) == NSRange(location: 13, length: 5))
        #expect(AddressWord.range(in: url, word: host, at: 22) == NSRange(location: 19, length: 3))
    }

    @Test func usesTheEditorsUTF16Offsets() {
        let text = "🔗 пример.рф"
        let host = NSRange(location: 3, length: 9)
        #expect(AddressWord.range(in: text, word: host, at: 10) == NSRange(location: 10, length: 2))
    }

    @Test func respectsNativeSelectionOutsideDottedWords() {
        let text = "find beta.apple.com"
        let word = NSRange(location: 0, length: 4)
        #expect(AddressWord.range(in: text, word: word, at: 2) == word)
        let dot = NSRange(location: 9, length: 1)
        #expect(AddressWord.range(in: text, word: dot, at: 9) == dot)
        let host = NSRange(location: 5, length: 14)
        #expect(AddressWord.range(in: text, word: host, at: 1) == host)
    }
}
