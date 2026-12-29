import Foundation

/// AppKit treats a dotted host as one word. Keep its word boundaries everywhere else.
/// Both ranges and clicks are UTF-16 offsets from the field editor.
public enum AddressWord {
    public static func range(in text: String, word: NSRange, at insertion: Int) -> NSRange {
        let s = text as NSString
        guard word.length > 1, word.location >= 0, word.length <= s.length - word.location,
              insertion >= word.location, insertion <= NSMaxRange(word) else { return word }
        // A hit on the right half of the last letter resolves to the insertion point after it.
        let index = min(insertion, NSMaxRange(word) - 1)
        let left = s.range(of: ".", options: .backwards, range: NSRange(location: word.location, length: index - word.location))
        let right = s.range(of: ".", range: NSRange(location: index, length: NSMaxRange(word) - index))
        let start = left.location == NSNotFound ? word.location : NSMaxRange(left)
        let end = right.location == NSNotFound ? NSMaxRange(word) : right.location
        return start < end ? NSRange(location: start, length: end - start) : word
    }
}
