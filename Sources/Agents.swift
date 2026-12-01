import Cocoa

// MARK: - The agents page: one button per session, to switch between them

/// One session on the agents page: an Orca agent (jumps to its terminal) or a Claude Code session
/// the hooks report (brings its app forward).
struct AgentEntry: Equatable {
    var id: String
    var title: String       // workspace or project
    var detail: String      // "Claude", "Codex", "Terminal"...
    var state: String       // waiting | working | done | idle
    var terminalId: String?

    /// Most urgent first, the way the mascot picks its mood.
    var rank: Int {
        switch state {
        case "waiting": return 0
        case "working": return 1
        case "done": return 2
        default: return 3
        }
    }

    var color: NSColor {
        switch state {
        case "waiting": return NSColor(srgbRed: 0.98, green: 0.71, blue: 0.20, alpha: 1)   // amber: needs you
        case "working": return NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)   // Claude clay
        case "done": return NSColor(srgbRed: 0.40, green: 0.80, blue: 0.45, alpha: 1)      // green
        default: return NSColor(white: 1, alpha: 0.35)
        }
    }
}

final class AgentsPage: NSView, NSScrubberDataSource, NSScrubberFlowLayoutDelegate {
    private let scrubber = NSScrubber()
    private let empty = NSTextField(labelWithString: "No Claude sessions right now")
    private(set) var entries: [AgentEntry] = []
    var onPick: ((AgentEntry) -> Void)?
    private static let itemId = NSUserInterfaceItemIdentifier("agent")

    override init(frame: NSRect) {
        super.init(frame: frame)
        scrubber.translatesAutoresizingMaskIntoConstraints = false
        scrubber.dataSource = self
        scrubber.delegate = self
        scrubber.mode = .free
        scrubber.isContinuous = false   // sliding scrolls; only a tap switches
        scrubber.selectionBackgroundStyle = .roundedBackground
        scrubber.showsAdditionalContentIndicators = true
        let layout = NSScrubberFlowLayout()
        layout.itemSpacing = 6
        scrubber.scrubberLayout = layout
        scrubber.register(AgentItemView.self, forItemIdentifier: Self.itemId)
        addSubview(scrubber)

        empty.translatesAutoresizingMaskIntoConstraints = false
        empty.font = .systemFont(ofSize: 13, weight: .medium)
        empty.textColor = NSColor(white: 1, alpha: 0.5)
        empty.isHidden = true
        addSubview(empty)

        NSLayoutConstraint.activate([
            scrubber.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrubber.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrubber.topAnchor.constraint(equalTo: topAnchor),
            scrubber.bottomAnchor.constraint(equalTo: bottomAnchor),
            empty.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            empty.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func setEntries(_ list: [AgentEntry]) {
        let sorted = list.enumerated().sorted { a, b in
            a.element.rank != b.element.rank ? a.element.rank < b.element.rank : a.offset < b.offset
        }.map(\.element)
        empty.isHidden = !sorted.isEmpty
        guard sorted != entries else { return }
        let sameOrder = sorted.map(\.id) == entries.map(\.id)
        entries = sorted
        scrubber.reloadData()
        if !sameOrder { scrubber.scrollItem(at: 0, to: .leading) }
    }

    func numberOfItems(for scrubber: NSScrubber) -> Int { entries.count }

    func scrubber(_ scrubber: NSScrubber, viewForItemAt index: Int) -> NSScrubberItemView {
        let v = scrubber.makeItem(withIdentifier: Self.itemId, owner: nil) as? AgentItemView ?? AgentItemView()
        v.entry = entries[index]
        return v
    }

    func scrubber(_ scrubber: NSScrubber, layout: NSScrubberFlowLayout, sizeForItemAt index: Int) -> NSSize {
        NSSize(width: ceil(AgentItemView.width(of: entries[index])), height: 30)
    }

    func scrubber(_ scrubber: NSScrubber, didSelectItemAt index: Int) {
        guard entries.indices.contains(index) else { return }
        onPick?(entries[index])
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { scrubber.selectedIndex = -1 }
    }
}

final class AgentItemView: NSScrubberItemView {
    var entry: AgentEntry? { didSet { needsDisplay = true } }
    private static let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    private static let detailFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let dot: CGFloat = 8
    private static let padding: CGFloat = 10
    private static let maxTitle: CGFloat = 150

    private static func parts(_ e: AgentEntry) -> (NSAttributedString, NSAttributedString) {
        (NSAttributedString(string: e.title, attributes: [.font: titleFont, .foregroundColor: NSColor.white]),
         NSAttributedString(string: e.detail, attributes: [.font: detailFont, .foregroundColor: NSColor(white: 1, alpha: 0.55)]))
    }

    static func width(of e: AgentEntry) -> CGFloat {
        let (t, d) = parts(e)
        return padding + dot + 6 + min(t.size().width, maxTitle) + (e.detail.isEmpty ? 0 : 6 + d.size().width) + padding
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let e = entry else { return }
        let box = bounds
        (e.state == "waiting" ? e.color.withAlphaComponent(0.28) : NSColor(white: 1, alpha: 0.14)).setFill()
        NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).fill()
        var x = box.minX + Self.padding
        e.color.setFill()
        NSBezierPath(ovalIn: NSRect(x: x, y: box.midY - Self.dot / 2, width: Self.dot, height: Self.dot)).fill()
        x += Self.dot + 6
        let (t, d) = Self.parts(e)
        let tw = min(t.size().width, Self.maxTitle)
        t.draw(with: NSRect(x: x, y: box.midY - t.size().height / 2, width: tw, height: t.size().height),
               options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        x += tw + 6
        if !e.detail.isEmpty { d.draw(at: NSPoint(x: x, y: box.midY - d.size().height / 2)) }
    }
}

// MARK: - Permission prompt buttons (over the status page while an Orca agent asks)

final class PromptBar: NSView {
    private let stack = NSStackView()
    private(set) var prompt: OrcaBridge.Prompt?
    var onPick: ((OrcaBridge.Prompt.Option) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        stack.orientation = .horizontal
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    /// At most three choices fit next to the mascot; the rest stay for the keyboard.
    func set(_ p: OrcaBridge.Prompt?) {
        guard p != prompt else { return }
        prompt = p
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, o) in (p?.options.prefix(3) ?? []).enumerated() {
            let b = NSButton(title: o.short, target: self, action: #selector(tapped(_:)))
            b.tag = i
            b.bezelColor = Self.color(o.short)
            b.font = .systemFont(ofSize: 13, weight: .semibold)
            stack.addArrangedSubview(b)
        }
        isHidden = p == nil
    }

    /// Room the buttons take, for the mascot's text to stay clear of them.
    var width: CGFloat { isHidden ? 0 : stack.fittingSize.width + 8 }

    private static func color(_ short: String) -> NSColor? {
        switch short {
        case "Yes": return NSColor(srgbRed: 0.20, green: 0.60, blue: 0.30, alpha: 1)
        case "Always": return NSColor(srgbRed: 0.22, green: 0.45, blue: 0.75, alpha: 1)
        default: return nil   // the standard grey
        }
    }

    @objc private func tapped(_ b: NSButton) {
        guard let o = prompt?.options.prefix(3).dropFirst(b.tag).first else { return }
        onPick?(o)
    }
}
