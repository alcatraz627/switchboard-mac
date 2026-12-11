import SwiftUI

/// Checks the look's promises: every space has a line, lamps stand out, text clears its floor,
/// and every tab and card page has one name.
func probeLook() -> [String] {
    var lines: [String] = []
    func check(_ name: String, _ ok: Bool, _ got: String = "") {
        lines.append("\(ok ? "ok  " : "FAIL") \(name)\(ok || got.isEmpty ? "" : " (got: \(got))")")
    }
    let look = Look.signal
    // the surfaces a lamp or a word sits on: the dark panel, and the light panel, card and board
    let darkPanel = NSColor.fromHex("#0F141D")!, lightPanel = NSColor.fromHex("#F7F3E8")!
    let lightCard = NSColor.fromHex("#FDFAF1")!, lightBoard = NSColor.fromHex("#F0EAD9")!
    let spaces = Visibility.spaces.map(\.id)
    check("every space has a line colour", spaces.allSatisfy { look.lines[$0] != nil },
          spaces.filter { look.lines[$0] == nil }.joined(separator: ","))
    let aspects = [("clear", look.aspect.clear), ("caution", look.aspect.caution), ("stop", look.aspect.stop)]
    let weakLamps = aspects.filter { contrastRatio($0.1.dark, darkPanel) < 3 || contrastRatio($0.1.light, lightPanel) < 3 }
    check("every signal lamp stands out at 3:1 in dark and light", weakLamps.isEmpty, weakLamps.map(\.0).joined(separator: ","))
    let faintDark = contrastRatio(look.faint.dark, darkPanel), faintLight = contrastRatio(look.faint.light, lightCard)
    check("the faintest text clears 4.5:1 in dark and light", faintDark >= 4.5 && faintLight >= 4.5,
          String(format: "%.2f, %.2f", faintDark, faintLight))
    let amber = contrastRatio(look.cautionText.light, lightBoard)
    check("amber words on a light board clear 4.5:1", amber >= 4.5, String(format: "%.2f", amber))
    let tabIds = Visibility.spaces.flatMap(\.tabs) + ["approvals"]
    check("every tab has a name", tabIds.allSatisfy { Names.tabs[$0] != nil }, tabIds.filter { Names.tabs[$0] == nil }.joined(separator: ","))
    check("every card page has a name", QuickPage.allCases.allSatisfy { Names.pages[$0.rawValue] != nil })
    check("Lights is called Lights in the panel and on the card", Names.tab("home") == "Lights" && Names.page("bulbs") == "Lights")
    return lines
}
