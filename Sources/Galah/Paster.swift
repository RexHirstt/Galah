import AppKit
import CoreGraphics

/// Applies spoken replacements ("new line" → "\n"), capitalises after line breaks and
/// optionally adds a trailing space so the next dictation doesn't run into this one.
enum TextCleanup {
    static func apply(_ text: String, replacements: [String: String], trailingSpace: Bool) -> String {
        var t = text
        // Longest phrases first, so "new paragraph" wins over a shorter overlapping phrase.
        for (spoken, written) in replacements.sorted(by: { $0.key.count > $1.key.count }) {
            let pattern = ",?\\s*\\b" + NSRegularExpression.escapedPattern(for: spoken) + "\\b[,.]?\\s*"
            if let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                t = re.stringByReplacingMatches(
                    in: t, range: NSRange(t.startIndex..., in: t),
                    withTemplate: NSRegularExpression.escapedTemplate(for: written)
                )
            }
        }
        // Capitalise the first letter after a line break.
        var out = ""
        var capNext = false
        for ch in t {
            if ch == "\n" { capNext = true; out.append(ch); continue }
            if capNext, ch.isLetter { out += ch.uppercased(); capNext = false; continue }
            if !ch.isWhitespace { capNext = false }
            out.append(ch)
        }
        if trailingSpace, let last = out.last, last != "\n", last != " " { out += " " }
        return out
    }
}

enum Paster {
    static func setClipboard(_ s: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(s, forType: .string)
    }

    /// Paste via the clipboard + ⌘V, then put the previous clipboard back.
    static func paste(_ text: String, restore: Bool) {
        let pb = NSPasteboard.general
        let previous = restore ? pb.string(forType: .string) : nil
        setClipboard(text)
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let ev = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: down)  // 9 = V
            ev?.flags = .maskCommand
            ev?.post(tap: .cghidEventTap)
        }
        if let previous {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { setClipboard(previous) }
        }
    }
}
