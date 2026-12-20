import Foundation

extension String {
    /// The longest prefix whose UTF-16 length is at most `limit`, never
    /// splitting a character. The server's text caps (zod `.max()`) count
    /// UTF-16 code units, which an emoji with a skin tone uses four of; a
    /// cap in characters (`prefix(_:)`) lets such text past the client and
    /// the server then refuses the whole request with a 400.
    public func cappedUTF16(_ limit: Int) -> String {
        guard utf16.count > limit else { return self }
        var used = 0
        var end = startIndex
        for index in indices {
            let width = self[index].utf16.count
            guard used + width <= limit else { break }
            used += width
            end = self.index(after: index)
        }
        return String(self[..<end])
    }
}
