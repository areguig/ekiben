import AppKit
import SwiftUI

/// A widget's icon: the picture on a button, which opens a searchable grid. Any other SF Symbol still works by its
/// exact name, typed in the search field.
struct IconPicker: View {
    @Binding var icon: String?
    /// What the widget shows: its own icon, or the one of its kind of source.
    let symbol: String
    let tint: Color
    @State private var choosing = false

    var body: some View {
        Button { choosing = true } label: {
            Image(systemName: IconChoices.drawable(symbol)).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint).frame(width: 28)
        }
        // Centred on the row's label; by its picture's own baseline it would hang below it.
        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
        .accessibilityLabel("Choose an icon")
        .accessibilityValue(symbol)
        .popover(isPresented: $choosing, arrowEdge: .bottom) {
            IconGrid(chosen: symbol, tint: tint, resets: icon != nil) { icon = $0; choosing = false }
        }
    }
}

struct IconGrid: View {
    let chosen: String
    let tint: Color
    /// Whether to offer the way back to the icon of the widget's kind of source, chosen as nil.
    var resets = false
    @State var search = ""
    let choose: (String?) -> Void

    var body: some View {
        let found = IconChoices.matching(search)
        VStack(spacing: 10) {
            TextField("Search icons", text: $search, prompt: Text("Search: money, home, chart…"))
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading) // The form it opens from aligns its fields to the end.
                .onSubmit { if let first = found.first { choose(first) } }
            if found.isEmpty {
                Text("No icon for “\(search)”").font(.callout).foregroundStyle(.secondary).frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(34), spacing: 4), count: 8), spacing: 4) {
                        ForEach(found, id: \.self) { name in
                            Button { choose(name) } label: {
                                Image(systemName: name).font(.system(size: 16)).frame(width: 34, height: 34)
                                    .foregroundStyle(name == chosen ? tint : .primary)
                                    .background(name == chosen ? AnyShapeStyle(tint.opacity(0.16)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(IconChoices.words(name))
                            .accessibilityLabel(IconChoices.words(name))
                            .accessibilityAddTraits(name == chosen ? .isSelected : [])
                        }
                    }
                }
            }
            if resets { Button("Use the default icon") { choose(nil) }.controlSize(.small) }
        }
        .padding(12)
        .frame(width: 328, height: 290)
    }
}

/// The icons on offer, each with the words that find it.
enum IconChoices {
    static let all: [(name: String, words: String)] = [
        ("gauge.with.dots.needle.50percent", "gauge usage speed limit"), ("chart.line.uptrend.xyaxis", "chart graph stock trend"),
        ("chart.bar", "bar chart statistics"), ("chart.pie", "pie chart share"), ("number.square", "number count"), ("percent", "percent rate"),
        ("dollarsign.circle", "money dollar price"), ("eurosign.circle", "money euro price"), ("creditcard", "card payment money"),
        ("banknote", "cash money bank"), ("bitcoinsign.circle", "bitcoin crypto money"), ("cart", "cart shopping orders"), ("bag", "bag shop sales"),
        ("shippingbox", "parcel package delivery"), ("calendar", "calendar date events"), ("checklist", "checklist tasks reminders"),
        ("clock", "clock time"), ("timer", "timer countdown"), ("alarm", "alarm wake"), ("hourglass", "hourglass waiting"), ("bell", "bell alert"),
        ("flag", "flag goal"), ("star", "star favorite"), ("heart", "heart health"), ("bolt", "bolt energy power"), ("flame", "flame streak calories"),
        ("figure.run", "run sport exercise"), ("bed.double", "bed sleep"), ("fork.knife", "food restaurant meal"), ("cup.and.saucer", "coffee tea cup"),
        ("leaf", "leaf plant nature"), ("pawprint", "pet dog cat"), ("sun.max", "sun weather"), ("cloud", "cloud weather"), ("cloud.rain", "rain weather"),
        ("snowflake", "snow cold"), ("wind", "wind air"), ("thermometer.medium", "temperature thermometer"), ("humidity", "humidity water"), ("drop", "water drop"),
        ("house", "home house"), ("lightbulb", "light lamp home"), ("lock", "lock security"), ("key", "key password"), ("car", "car drive"),
        ("tram", "train tram metro"), ("bicycle", "bike bicycle"), ("airplane", "plane flight travel"), ("map", "map place"), ("mappin.and.ellipse", "pin location place"),
        ("person", "person user"), ("person.2", "people team followers"), ("envelope", "mail email inbox"), ("message", "message chat"), ("phone", "phone call"),
        ("video", "video meeting"), ("play.rectangle", "video channel youtube"), ("music.note", "music song"), ("headphones", "audio podcast headphones"), ("camera", "camera photo"),
        ("photo", "photo picture"), ("gamecontroller", "game play"), ("tv", "tv screen"), ("book", "book read"), ("newspaper", "news article"),
        ("graduationcap", "school study"), ("doc.text", "document file"), ("folder", "folder files"), ("tray", "tray inbox"), ("paperplane", "send sent"),
        ("globe", "web site internet"), ("network", "network server"), ("wifi", "wifi internet"), ("antenna.radiowaves.left.and.right", "signal radio"),
        ("server.rack", "server homelab"), ("externaldrive", "disk drive backup"), ("internaldrive", "disk storage"), ("cpu", "processor chip"),
        ("memorychip", "memory chip"), ("desktopcomputer", "computer mac"), ("laptopcomputer", "laptop mac"), ("battery.100percent", "battery power"),
        ("printer", "printer print"), ("terminal", "terminal script command"), ("hammer", "build tools"), ("wrench.and.screwdriver", "tools repair"),
        ("gearshape", "settings gear"), ("ladybug", "bug issue"), ("arrow.triangle.branch", "branch git merge"), ("arrow.triangle.pull", "pull request git"),
        ("checkmark.seal", "done verified release"), ("checkmark.circle", "check done ok"), ("exclamationmark.triangle", "warning problem"), ("eye", "views watch"),
        ("sparkles", "sparkles ai agent"), ("brain", "brain ai model"), ("square.grid.2x2", "grid widgets"), ("cube", "cube container"), ("ferry", "ship kubernetes boat"),
        ("arrow.down.circle", "download"), ("arrow.up.circle", "upload deploy"), ("arrow.clockwise", "refresh sync"), ("link", "link url"), ("tag", "tag label version"),
        ("gift", "gift birthday"), ("trophy", "trophy win score"),
    ]

    static func exists(_ name: String) -> Bool { NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil }

    /// The icon to show for a name: a question mark when this Mac doesn't have it, as a newer macOS or a typo can leave.
    static func drawable(_ name: String) -> String { exists(name) ? name : "questionmark.square.dashed" }

    static func words(_ name: String) -> String { all.first { $0.name == name }?.words ?? name }

    /// The icons whose words or name start with every word typed, after the symbol with that exact name.
    static func matching(_ search: String) -> [String] {
        let typed = search.lowercased().split(separator: " ")
        guard !typed.isEmpty else { return all.map(\.name) }
        let found = all.filter { icon in
            let words = (icon.words + " " + icon.name).split { $0 == " " || $0 == "." }
            return typed.allSatisfy { part in words.contains { $0.hasPrefix(part) } }
        }
        let exact = search.trimmingCharacters(in: .whitespaces)
        guard exists(exact) else { return found.map(\.name) }
        return [exact] + found.map(\.name).filter { $0 != exact }
    }
}
