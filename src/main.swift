import AppKit
import UniformTypeIdentifiers

// MARK: - Small helpers

final class PrompterPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class PrompterTextView: NSTextView {
    var onTogglePlay: (() -> Void)?
    var onReset: (() -> Void)?
    var onRetake: (() -> Void)?
    var onManualScroll: ((CGFloat) -> Void)?
    var onUserScroll: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // The whole reading surface drags the window; a single click also makes the
    // panel key and this view the first responder so Space works at once.
    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        window?.performDrag(with: event)
    }

    // Any real wheel / trackpad scroll is a manual scroll: auto-scroll pauses
    // during the gesture and resumes from the new position when it ends.
    override func scrollWheel(with event: NSEvent) {
        onUserScroll?()
        super.scrollWheel(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control])
        if mods.isEmpty {
            switch event.keyCode {
            case 49: onTogglePlay?(); return                      // Space
            case 17: onRetake?(); return // T
            case 15: onReset?(); return                          // R
            case 125: onManualScroll?(72); return                // Down
            case 126: onManualScroll?(-72); return               // Up
            case 121: onManualScroll?(pageStep()); return        // Page Down
            case 116: onManualScroll?(-pageStep()); return       // Page Up
            default: break
            }
        }
        super.keyDown(with: event)
    }

    private func pageStep() -> CGFloat {
        max(120, (enclosingScrollView?.contentView.bounds.height ?? 400) * 0.8)
    }
}

// MARK: - Script library model

struct ScriptDocument: Codable, Equatable {
    var id: String
    var title: String
    var body: String
    var opacity: Double
    var fontSize: Double
    var speed: Double
    var showReadingLine: Bool
}

struct ScriptLibraryData: Codable {
    var version: Int
    var selectedID: String
    var scripts: [ScriptDocument]
}

enum DocumentImportError: LocalizedError, Equatable {
    case unsupportedFormat(String)
    case emptyFile
    case tooLarge(Int)
    case unreadable(String)
    case unrecognizedEncoding

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            let name = ext.isEmpty ? "无扩展名" : ".\(ext)"
            return "不支持的文件格式（\(name)）。目前支持 .txt、.md、.rtf、.docx。"
        case .emptyFile:
            return "文件内容为空，没有可导入的文字。"
        case .tooLarge(let limitBytes):
            if limitBytes >= 1024 * 1024 {
                let mb = Double(limitBytes) / 1024.0 / 1024.0
                let text = mb == floor(mb) ? "\(Int(mb)) MB" : String(format: "%.1f MB", mb)
                return "文件过大（超过 \(text)），未导入。"
            }
            return "文件过大（超过 \(limitBytes) 字节），未导入。"
        case .unreadable(let reason):
            return "读取文件失败：\(reason)"
        case .unrecognizedEncoding:
            return "无法识别文本编码。请将文件另存为 UTF-8、UTF-16 或 GBK 后重试。"
        }
    }
}

enum DocumentImporter {
    static let supportedExtensions: Set<String> = ["txt", "text", "md", "markdown", "rtf", "docx"]
    static let maxBytes = 5 * 1024 * 1024
    static let gb18030Encoding = String.Encoding(
        rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
    )

    static func readText(from url: URL, maxBytes: Int = DocumentImporter.maxBytes) throws -> String {
        let ext = url.pathExtension.lowercased()
        guard supportedExtensions.contains(ext) else {
            throw DocumentImportError.unsupportedFormat(ext)
        }
        let values: URLResourceValues
        do {
            values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        } catch {
            throw DocumentImportError.unreadable(error.localizedDescription)
        }
        guard values.isRegularFile == true else {
            throw DocumentImportError.unreadable("不是普通文件")
        }
        if let size = values.fileSize, size > maxBytes {
            throw DocumentImportError.tooLarge(maxBytes)
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw DocumentImportError.unreadable(error.localizedDescription)
        }
        guard data.count <= maxBytes else {
            throw DocumentImportError.tooLarge(maxBytes)
        }

        let text: String
        if ext == "rtf" || ext == "docx" {
            let documentType: NSAttributedString.DocumentType = ext == "rtf" ? .rtf : .officeOpenXML
            do {
                let attributed = try NSAttributedString(
                    url: url,
                    options: [.documentType: documentType],
                    documentAttributes: nil
                )
                text = attributed.string
            } catch {
                throw DocumentImportError.unreadable("无法解析 .\(ext) 文档（\(error.localizedDescription)）")
            }
        } else {
            text = try decodeText(data)
        }

        var normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        if normalized.hasPrefix("\u{FEFF}") {
            normalized.removeFirst()
        }
        // DOCX stores paragraph marks; drop the single trailing mark the system
        // reader appends so the imported script matches the authored paragraphs.
        if ext == "docx", normalized.hasSuffix("\n") {
            normalized.removeLast()
        }
        guard !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DocumentImportError.emptyFile
        }
        return normalized
    }

    static func decodeText(_ data: Data) throws -> String {
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            if let s = String(data: Data(data.dropFirst(3)), encoding: .utf8) { return s }
        }
        if data.starts(with: [0xFF, 0xFE]) {
            if let s = String(data: Data(data.dropFirst(2)), encoding: .utf16LittleEndian) { return s }
        }
        if data.starts(with: [0xFE, 0xFF]) {
            if let s = String(data: Data(data.dropFirst(2)), encoding: .utf16BigEndian) { return s }
        }

        // No BOM: use NUL-byte distribution to catch common UTF-16 text before
        // trying single-byte Chinese encodings.
        if data.count >= 2, data.count % 2 == 0 {
            var evenZeros = 0
            var oddZeros = 0
            for (index, byte) in data.enumerated() where byte == 0 {
                if index % 2 == 0 { evenZeros += 1 } else { oddZeros += 1 }
            }
            if oddZeros > evenZeros, let s = String(data: data, encoding: .utf16LittleEndian) {
                return s
            }
            if evenZeros > oddZeros, let s = String(data: data, encoding: .utf16BigEndian) {
                return s
            }
        }

        if let s = String(data: data, encoding: .utf8), !s.contains("\0") {
            return s
        }
        if let s = String(data: data, encoding: gb18030Encoding), !s.contains("\0") {
            return s
        }
        if data.count % 2 == 0 {
            if let s = String(data: data, encoding: .utf16LittleEndian), !s.contains("\0") { return s }
            if let s = String(data: data, encoding: .utf16BigEndian), !s.contains("\0") { return s }
        }
        throw DocumentImportError.unrecognizedEncoding
    }
}

enum Palette {
    static let bg = NSColor(calibratedRed: 0.980, green: 0.968, blue: 0.953, alpha: 1)
    static let ink = NSColor(calibratedRed: 0.176, green: 0.137, blue: 0.118, alpha: 1)
    static let sub = NSColor(calibratedRed: 0.549, green: 0.482, blue: 0.443, alpha: 1)
    static let accent = NSColor(calibratedRed: 0.894, green: 0.325, blue: 0.169, alpha: 1)
    static let accentDark = NSColor(calibratedRed: 0.769, green: 0.239, blue: 0.106, alpha: 1)
    static let card = NSColor.white
    static let line = NSColor(calibratedRed: 0.918, green: 0.871, blue: 0.835, alpha: 1)
    static let track = NSColor(calibratedRed: 0.945, green: 0.886, blue: 0.851, alpha: 1)
}

final class LayoutView: NSView {
    var onLayout: (() -> Void)?
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        Palette.bg.setFill()
        bounds.fill()
        // Subtle warm orange-red glow accents, clean and quiet.
        let glow = NSBezierPath(ovalIn: NSRect(x: bounds.width - 170, y: -120, width: 280, height: 280))
        Palette.accent.withAlphaComponent(0.07).setFill()
        glow.fill()
        let glow2 = NSBezierPath(ovalIn: NSRect(x: -140, y: bounds.height - 150, width: 260, height: 260))
        Palette.accent.withAlphaComponent(0.05).setFill()
        glow2.fill()
        let hairline = NSBezierPath()
        hairline.move(to: NSPoint(x: 20, y: 0.5))
        hairline.line(to: NSPoint(x: bounds.width - 20, y: 0.5))
        Palette.line.withAlphaComponent(0.7).setStroke()
        hairline.lineWidth = 1
        hairline.stroke()
    }
    override func layout() {
        super.layout()
        onLayout?()
    }
}

final class CardView: NSView {
    init(radius: CGFloat = 14) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Palette.card.cgColor
        layer?.cornerRadius = radius
        layer?.borderWidth = 1
        layer?.borderColor = Palette.line.cgColor
        layer?.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
}

final class CoralSlider: NSSlider {
    override func draw(_ dirtyRect: NSRect) {
        let h = bounds.height
        let trackH: CGFloat = 6
        let trackY = (h - trackH) / 2
        let minV = CGFloat(minValue)
        let maxV = CGFloat(maxValue)
        let value = min(max(CGFloat(doubleValue), minV), maxV)
        let frac = (value - minV) / max(0.0001, maxV - minV)
        let knobD: CGFloat = 16
        let knobX = frac * max(0, bounds.width - knobD)

        Palette.track.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: trackY, width: bounds.width, height: trackH), xRadius: 3, yRadius: 3).fill()

        Palette.accent.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: trackY, width: knobX + knobD / 2, height: trackH), xRadius: 3, yRadius: 3).fill()

        let knobRect = NSRect(x: knobX, y: (h - knobD) / 2, width: knobD, height: knobD)
        let knob = NSBezierPath(ovalIn: knobRect)
        NSColor.white.setFill()
        knob.fill()
        Palette.accent.setStroke()
        knob.lineWidth = 2
        knob.stroke()
    }
}

final class CoralButton: NSButton {
    enum Style { case primary, secondary, active }
    private(set) var style: Style = .secondary

    init(title: String, style: Style, target: AnyObject?, action: Selector?) {
        super.init(frame: .zero)
        self.title = title
        self.style = style
        self.target = target
        self.action = action
        self.isBordered = false
        self.setButtonType(.momentaryChange)
        self.focusRingType = .none
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        switch style {
        case .primary:
            (isHighlighted ? Palette.accentDark : Palette.accent).setFill()
            path.fill()
            drawCenteredTitle(attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white])
        case .secondary:
            (isHighlighted ? Palette.track : Palette.card).setFill()
            path.fill()
            Palette.line.setStroke()
            path.lineWidth = 1
            path.stroke()
            drawCenteredTitle(attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: Palette.ink])
        case .active:
            (isHighlighted ? Palette.track : Palette.accent.withAlphaComponent(0.12)).setFill()
            path.fill()
            Palette.accent.withAlphaComponent(0.75).setStroke()
            path.lineWidth = 1
            path.stroke()
            drawCenteredTitle(attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: Palette.accentDark])
        }
    }

    func setStyle(_ newStyle: Style) {
        guard newStyle != style else { return }
        style = newStyle
        needsDisplay = true
    }

    private func drawCenteredTitle(attributes: [NSAttributedString.Key: Any]) {
        var attrs = attributes
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byTruncatingTail
        attrs[.paragraphStyle] = para
        let str = NSAttributedString(string: title, attributes: attrs)
        let availableW = max(0, bounds.width - 16)
        let size = str.boundingRect(with: NSSize(width: availableW, height: bounds.height),
                                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]).size
        let rect = NSRect(x: 8, y: (bounds.height - size.height) / 2,
                          width: availableW, height: size.height)
        str.draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// Layer-backed action button used inside NSPopover, where custom NSButton
/// drawing can be bypassed by the popover's hosting view. Background color and
/// attributed title are rendered by AppKit's normal button cell.
final class PopoverActionButton: NSButton {
    enum Style { case primary, secondary }
    private let style: Style

    init(title: String, style: Style, target: AnyObject?, action: Selector?) {
        self.style = style
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        isBordered = false
        bezelStyle = .regularSquare
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        layer?.masksToBounds = true
        applyAppearance(highlighted: false)
        applyTitle()
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func applyTitle() {
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byTruncatingTail
        let color: NSColor = style == .primary ? .white : Palette.ink
        let weight: NSFont.Weight = style == .primary ? .semibold : .medium
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: weight),
            .foregroundColor: color,
            .paragraphStyle: para,
        ])
    }

    private func applyAppearance(highlighted: Bool) {
        switch style {
        case .primary:
            layer?.backgroundColor = (highlighted ? Palette.accentDark : Palette.accent).cgColor
            layer?.borderWidth = 0
            layer?.borderColor = nil
        case .secondary:
            layer?.backgroundColor = (highlighted ? Palette.track : Palette.card).cgColor
            layer?.borderWidth = 1
            layer?.borderColor = Palette.line.cgColor
        }
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        applyAppearance(highlighted: flag)
    }

    func setTitleText(_ text: String) {
        title = text
        applyTitle()
        setAccessibilityLabel(text)
    }
}

// Fixed viewport guide at the same vertical position where T places the start
// of a section. It is purely visual: hitTest returns nil so mouse/scroll events
// reach the prompter surface underneath.
final class ReadingLineView: NSView {
    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let color = NSColor(calibratedRed: 1.0, green: 0.60, blue: 0.48, alpha: 1.0)
        // Core line sits at the top edge (the reading boundary); a soft halo
        // fades downward so it never washes over the upcoming text.
        color.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: bounds.minY, width: bounds.width, height: bounds.height - 2), xRadius: 3, yRadius: 3).fill()
        color.withAlphaComponent(0.78).setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: bounds.maxY - 2, width: bounds.width, height: 2), xRadius: 1, yRadius: 1).fill()
    }
}


// MARK: - Script library controls

/// Compact left-aligned picker used for the script library row.
final class ScriptPickerButton: NSButton {
    static let indicatorGlyph = "▾"

    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        setAccessibilityLabel("选择稿件")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let radius = min(10, rect.height / 2)
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        (isHighlighted ? Palette.track : Palette.card).setFill()
        path.fill()
        Palette.line.setStroke()
        path.lineWidth = 1
        path.stroke()

        let indicator = NSAttributedString(string: Self.indicatorGlyph, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: Palette.sub,
        ])
        let indicatorSize = indicator.size()
        let indicatorX = bounds.width - 12 - indicatorSize.width
        indicator.draw(at: NSPoint(x: indicatorX,
                                   y: (bounds.height - indicatorSize.height) / 2))

        let titleH: CGFloat = 17
        let textRect = NSRect(x: 12, y: (bounds.height - titleH) / 2,
                              width: max(0, indicatorX - 4 - 12), height: titleH)
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        para.alignment = .left
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: Palette.ink,
            .paragraphStyle: para,
        ]
        NSAttributedString(string: title, attributes: attrs).draw(with: textRect,
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// One row of the custom script dropdown. Shows a check mark for the current script.
final class ScriptOptionRow: NSButton {
    var representedID = ""
    var isCurrent = false { didSet { needsDisplay = true } }
    var isActive = false { didSet { needsDisplay = true } }
    private(set) var isHovered = false
    private var hoverTrackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        target = nil
        action = nil
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    func setHovered(_ value: Bool) {
        guard isHovered != value else { return }
        isHovered = value
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 4, dy: 1.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
        if isActive || isCurrent {
            Palette.accent.withAlphaComponent(isActive ? 0.16 : 0.10).setFill()
            path.fill()
            if isActive {
                Palette.accent.withAlphaComponent(0.65).setStroke()
                path.lineWidth = 1
                path.stroke()
            }
        } else if isHovered {
            Palette.track.withAlphaComponent(0.9).setFill()
            path.fill()
        }

        let titleH: CGFloat = 17
        let rightReserve: CGFloat = isCurrent ? 30 : 14
        let textRect = NSRect(x: 16, y: (bounds.height - titleH) / 2,
                              width: max(0, bounds.width - 16 - rightReserve), height: titleH)
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        para.alignment = .left
        let color = (isCurrent || isActive) ? Palette.accentDark : Palette.ink
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12.5, weight: isCurrent ? .semibold : .medium),
            .foregroundColor: color,
            .paragraphStyle: para,
        ]
        NSAttributedString(string: title, attributes: attrs).draw(with: textRect,
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])

        if isCurrent {
            let checkAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12.5, weight: .bold),
                .foregroundColor: Palette.accent,
            ]
            let check = NSAttributedString(string: "✓", attributes: checkAttrs)
            let size = check.size()
            check.draw(at: NSPoint(x: bounds.width - 14 - size.width,
                                   y: (bounds.height - size.height) / 2))
        }
    }
}

/// Custom popup list for switching scripts. The list scrolls when it has more than
/// six entries; the current script starts highlighted; ↑/↓/Enter/Esc work without
/// touching the system menu.
final class ScriptDropdownView: NSView {
    static let rowHeight: CGFloat = 34
    static let verticalPadding: CGFloat = 5
    static let maxVisibleRows = 6

    var onSelect: ((String) -> Void)?
    var onCancel: (() -> Void)?
    private(set) var rows: [ScriptOptionRow] = []
    private(set) var activeIndex: Int = 0
    let scrollView = NSScrollView()
    let documentView = FlippedView()

    init(scripts: [ScriptDocument], currentID: String) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Palette.card.cgColor
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        layer?.borderColor = Palette.line.cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.16
        layer?.shadowRadius = 14
        layer?.shadowOffset = NSSize(width: 0, height: -6)
        layer?.masksToBounds = false

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.autoresizingMask = [.width, .height]
        scrollView.documentView = documentView
        addSubview(scrollView)

        for (index, script) in scripts.enumerated() {
            let row = ScriptOptionRow(frame: .zero)
            row.title = script.title
            row.representedID = script.id
            row.isCurrent = script.id == currentID
            row.tag = index
            row.target = self
            row.action = #selector(rowClicked(_:))
            row.setAccessibilityLabel("切换到 \(script.title)")
            documentView.addSubview(row)
            rows.append(row)
        }
        activeIndex = scripts.firstIndex(where: { $0.id == currentID }) ?? 0
        updateRowStates()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool { true }

    func preferredHeight() -> CGFloat {
        let visible = min(max(rows.count, 1), ScriptDropdownView.maxVisibleRows)
        return CGFloat(visible) * ScriptDropdownView.rowHeight + ScriptDropdownView.verticalPadding * 2
    }

    func contentHeight() -> CGFloat {
        CGFloat(rows.count) * ScriptDropdownView.rowHeight + ScriptDropdownView.verticalPadding * 2
    }

    override func layout() {
        super.layout()
        scrollView.frame = bounds.insetBy(dx: 3, dy: 3)
        let docW = max(1, scrollView.contentSize.width)
        let docH = max(contentHeight(), scrollView.contentSize.height)
        documentView.frame = NSRect(x: 0, y: 0, width: docW, height: docH)
        for (index, row) in rows.enumerated() {
            row.frame = NSRect(x: 0,
                               y: ScriptDropdownView.verticalPadding + CGFloat(index) * ScriptDropdownView.rowHeight,
                               width: docW, height: ScriptDropdownView.rowHeight)
        }
    }

    private func updateRowStates() {
        for (index, row) in rows.enumerated() {
            row.isActive = index == activeIndex
        }
    }

    func setActiveIndex(_ index: Int, scroll: Bool = true) {
        guard !rows.isEmpty else { return }
        activeIndex = min(max(index, 0), rows.count - 1)
        updateRowStates()
        if scroll { revealActiveRow() }
    }

    func moveSelection(by delta: Int) {
        setActiveIndex(activeIndex + delta)
    }

    func commitActiveSelection() {
        guard rows.indices.contains(activeIndex) else { return }
        onSelect?(rows[activeIndex].representedID)
    }

    func revealActiveRow() {
        guard rows.indices.contains(activeIndex) else { return }
        layoutSubtreeIfNeeded()
        let row = rows[activeIndex]
        row.scrollToVisible(row.bounds)
    }

    @objc private func rowClicked(_ sender: ScriptOptionRow) {
        guard let index = rows.firstIndex(where: { $0 === sender }) else { return }
        activeIndex = index
        updateRowStates()
        onSelect?(sender.representedID)
    }

    func handleKeyCode(_ keyCode: UInt16) -> Bool {
        switch keyCode {
        case 125:
            moveSelection(by: 1)
            return true
        case 126:
            moveSelection(by: -1)
            return true
        case 36, 76:
            commitActiveSelection()
            return true
        case 53:
            onCancel?()
            return true
        default:
            return false
        }
    }

    override func keyDown(with event: NSEvent) {
        if !handleKeyCode(event.keyCode) {
            super.keyDown(with: event)
        }
    }
}

// MARK: - Themed modal overlays

class ModalBackdropView: NSView {
    var onBackdropClick: (() -> Void)?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 0.12, green: 0.10, blue: 0.09, alpha: 0.32).setFill()
        bounds.fill()
    }

    override func mouseDown(with event: NSEvent) {
        onBackdropClick?()
    }
}

final class ModalCardView: NSView {
    init(radius: CGFloat = 16) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Palette.card.cgColor
        layer?.cornerRadius = radius
        layer?.borderWidth = 1
        layer?.borderColor = Palette.line.cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.20
        layer?.shadowRadius = 22
        layer?.shadowOffset = NSSize(width: 0, height: -8)
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    // Clicks on the card body must not reach the backdrop.
    override func mouseDown(with event: NSEvent) {}
}

/// In-window rename dialog, styled with the same warm card, coral primary button
/// and muted secondary button as the rest of the console. Validation errors stay
/// inside the dialog and never dismiss it.
final class RenameOverlayView: ModalBackdropView, NSTextFieldDelegate {
    let card = ModalCardView()
    let titleLabel = NSTextField(labelWithString: "重命名稿件")
    let subtitleLabel = NSTextField(labelWithString: "输入新的稿件名称。")
    let fieldBox = NSView(frame: .zero)
    let textField = NSTextField(frame: .zero)
    let errorLabel = NSTextField(labelWithString: "")
    var primaryButton: CoralButton!
    var secondaryButton: CoralButton!

    private let validator: (String) -> String?
    private let commit: (String) -> Void
    private let cancelAction: () -> Void
    private let cardSize = NSSize(width: 360, height: 194)

    init(currentTitle: String, validator: @escaping (String) -> String?,
         onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.validator = validator
        self.commit = onCommit
        self.cancelAction = onCancel
        super.init(frame: .zero)
        build(currentTitle: currentTitle)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build(currentTitle: String) {
        addSubview(card)
        card.addSubview(titleLabel)
        card.addSubview(subtitleLabel)

        titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = Palette.ink
        subtitleLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        subtitleLabel.textColor = Palette.sub

        fieldBox.wantsLayer = true
        fieldBox.layer?.backgroundColor = Palette.bg.cgColor
        fieldBox.layer?.cornerRadius = 9
        fieldBox.layer?.borderWidth = 1
        fieldBox.layer?.borderColor = Palette.line.cgColor
        card.addSubview(fieldBox)

        textField.isEditable = true
        textField.isSelectable = true
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        textField.textColor = Palette.ink
        textField.placeholderString = "稿件名称"
        textField.stringValue = currentTitle
        textField.delegate = self
        fieldBox.addSubview(textField)

        errorLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        errorLabel.textColor = NSColor(calibratedRed: 0.72, green: 0.18, blue: 0.12, alpha: 1)
        errorLabel.maximumNumberOfLines = 1
        errorLabel.lineBreakMode = .byTruncatingTail
        errorLabel.isHidden = true
        card.addSubview(errorLabel)

        primaryButton = CoralButton(title: "重命名", style: .primary, target: self, action: #selector(confirmPressed(_:)))
        secondaryButton = CoralButton(title: "取消", style: .secondary, target: self, action: #selector(cancelPressed(_:)))
        card.addSubview(primaryButton)
        card.addSubview(secondaryButton)
    }

    override func layout() {
        super.layout()
        card.frame = NSRect(x: round((bounds.width - cardSize.width) / 2),
                            y: round((bounds.height - cardSize.height) / 2),
                            width: cardSize.width, height: cardSize.height)
        titleLabel.frame = NSRect(x: 22, y: 18, width: 316, height: 22)
        subtitleLabel.frame = NSRect(x: 22, y: 42, width: 316, height: 16)
        fieldBox.frame = NSRect(x: 22, y: 66, width: 316, height: 36)
        textField.frame = NSRect(x: 10, y: 8, width: 296, height: 20)
        errorLabel.frame = NSRect(x: 22, y: 108, width: 316, height: 16)
        let primaryW: CGFloat = 88
        let secondaryW: CGFloat = 72
        let gap: CGFloat = 8
        let buttonY = cardSize.height - 20 - 32
        primaryButton.frame = NSRect(x: cardSize.width - 22 - primaryW, y: buttonY, width: primaryW, height: 32)
        secondaryButton.frame = NSRect(x: primaryButton.frame.minX - gap - secondaryW, y: buttonY,
                                       width: secondaryW, height: 32)
    }

    private func updateFieldBorder(focused: Bool) {
        fieldBox.layer?.borderColor = (focused ? Palette.accent : Palette.line).cgColor
        fieldBox.layer?.borderWidth = focused ? 1.5 : 1
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        updateFieldBorder(focused: true)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        updateFieldBorder(focused: false)
    }

    func controlTextDidChange(_ obj: Notification) {
        errorLabel.isHidden = true
        errorLabel.stringValue = ""
        updateFieldBorder(focused: true)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            attemptConfirm()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancel()
            return true
        }
        return false
    }

    @objc private func confirmPressed(_ sender: Any?) {
        attemptConfirm()
    }

    @objc private func cancelPressed(_ sender: Any?) {
        cancel()
    }

    func attemptConfirm() {
        let value = textField.stringValue
        if let message = validator(value) {
            errorLabel.stringValue = message
            errorLabel.isHidden = false
            updateFieldBorder(focused: true)
            window?.makeFirstResponder(textField)
            return
        }
        commit(value)
    }

    func cancel() {
        cancelAction()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            cancel()
        } else if event.keyCode == 36 || event.keyCode == 76 {
            attemptConfirm()
        } else {
            super.keyDown(with: event)
        }
    }
}

/// Themed notice used by the manual update check. It intentionally has no
/// progress spinner or countdown: one request, one clear result, one action.
final class UpdateNoticeOverlayView: ModalBackdropView {
    let card = ModalCardView()
    let titleLabel: NSTextField
    let messageLabel: NSTextField
    var primaryButton: CoralButton!
    var secondaryButton: CoralButton?
    var onPrimary: (() -> Void)?
    var onSecondary: (() -> Void)?

    init(title: String, message: String, primaryTitle: String, secondaryTitle: String?) {
        titleLabel = NSTextField(labelWithString: title)
        messageLabel = NSTextField(wrappingLabelWithString: message)
        super.init(frame: .zero)
        addSubview(card)
        card.addSubview(titleLabel)
        card.addSubview(messageLabel)

        titleLabel.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = Palette.ink
        messageLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        messageLabel.textColor = Palette.sub
        messageLabel.maximumNumberOfLines = 3
        messageLabel.lineBreakMode = .byWordWrapping

        primaryButton = CoralButton(title: primaryTitle, style: .primary, target: self, action: #selector(primaryPressed(_:)))
        card.addSubview(primaryButton)
        if let secondaryTitle {
            let button = CoralButton(title: secondaryTitle, style: .secondary, target: self, action: #selector(secondaryPressed(_:)))
            secondaryButton = button
            card.addSubview(button)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let cardSize = NSSize(width: 360, height: secondaryButton == nil ? 172 : 196)
        card.frame = NSRect(x: round((bounds.width - cardSize.width) / 2),
                            y: round((bounds.height - cardSize.height) / 2),
                            width: cardSize.width, height: cardSize.height)
        titleLabel.frame = NSRect(x: 22, y: 20, width: 316, height: 22)
        messageLabel.frame = NSRect(x: 22, y: 48, width: 316, height: 48)
        let primaryW: CGFloat = 88
        let secondaryW: CGFloat = 72
        let gap: CGFloat = 8
        let buttonY = cardSize.height - 20 - 32
        primaryButton.frame = NSRect(x: cardSize.width - 22 - primaryW, y: buttonY, width: primaryW, height: 32)
        if let secondaryButton {
            secondaryButton.frame = NSRect(x: primaryButton.frame.minX - gap - secondaryW, y: buttonY,
                                           width: secondaryW, height: 32)
        }
    }

    @objc private func primaryPressed(_ sender: Any?) {
        onPrimary?()
    }

    @objc private func secondaryPressed(_ sender: Any?) {
        onSecondary?()
    }
}

// MARK: - Manual update check

/// Semantic version with optional leading "v" and optional prerelease suffix.
/// Build metadata is ignored for ordering. Comparison is numeric component by
/// component, so 1.10.0 is newer than 1.9.0.
struct SemanticVersion: Comparable, Equatable, CustomStringConvertible {
    let components: [Int]
    let prerelease: String?

    init?(_ raw: String) {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("v") || value.hasPrefix("V") {
            value.removeFirst()
        }
        if let plus = value.firstIndex(of: "+") {
            value = String(value[..<plus])
        }
        var pre: String?
        if let dash = value.firstIndex(of: "-") {
            pre = String(value[value.index(after: dash)...])
            value = String(value[..<dash])
        }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard (1...3).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isNumber }), let number = Int(part) else { return nil }
            numbers.append(number)
        }
        while numbers.count < 3 { numbers.append(0) }
        components = numbers
        prerelease = (pre?.isEmpty == false) ? pre : nil
    }

    var description: String {
        let base = components.map(String.init).joined(separator: ".")
        if let prerelease { return "\(base)-\(prerelease)" }
        return base
    }

    static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        for index in 0..<3 where lhs.components[index] != rhs.components[index] {
            return lhs.components[index] < rhs.components[index]
        }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil):
            return false
        case (nil, _):
            return false
        case (_, nil):
            return true
        case let (left?, right?):
            return comparePrerelease(left, right)
        }
    }

    private static func comparePrerelease(_ lhs: String, _ rhs: String) -> Bool {
        let left = lhs.split(separator: ".").map(String.init)
        let right = rhs.split(separator: ".").map(String.init)
        for index in 0..<max(left.count, right.count) {
            if index >= left.count { return true }
            if index >= right.count { return false }
            let a = left[index]
            let b = right[index]
            let an = Int(a)
            let bn = Int(b)
            switch (an, bn) {
            case let (x?, y?):
                if x != y { return x < y }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                if a != b { return a < b }
            }
        }
        return false
    }
}

struct UpdateRelease: Equatable {
    let version: SemanticVersion
    let releaseURL: URL
    let downloadURL: URL?
}

enum UpdateCheckOutcome: Equatable {
    case updateAvailable(current: String, latest: String, releaseURL: URL)
    case upToDate(current: String, latest: String)
    case failed(message: String)
}

enum UpdateCheckError: LocalizedError, Equatable {
    case network
    case http(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .network:
            return "无法检查更新，请检查网络连接后重试。"
        case .http(let status):
            return "更新服务暂时不可用（HTTP \(status)），请稍后再试。"
        case .invalidResponse:
            return "更新信息格式异常，请稍后再试。"
        }
    }
}

enum UpdateChecker {
    static let latestReleaseURL = URL(string: "https://api.github.com/repos/mazaoshe/mac-teleprompter/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/mazaoshe/mac-teleprompter/releases/latest")!

    private struct Payload: Decodable {
        struct Asset: Decodable {
            let name: String?
            let browser_download_url: String?
        }
        let tag_name: String?
        let html_url: String?
        let assets: [Asset]?
    }

    static func parseRelease(data: Data) throws -> UpdateRelease {
        let payload: Payload
        do {
            payload = try JSONDecoder().decode(Payload.self, from: data)
        } catch {
            throw UpdateCheckError.invalidResponse
        }
        guard let tag = payload.tag_name?.trimmingCharacters(in: .whitespacesAndNewlines),
              let version = SemanticVersion(tag) else {
            throw UpdateCheckError.invalidResponse
        }
        let releaseString = payload.html_url?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let releaseURL = URL(string: releaseString) ?? releasesPageURL
        let assets = payload.assets ?? []
        let zipURL = assets.compactMap { asset -> URL? in
            guard let raw = asset.browser_download_url else { return nil }
            return URL(string: raw)
        }.first(where: { $0.lastPathComponent.lowercased().contains("teleprompter-macos.zip") })
        return UpdateRelease(version: version, releaseURL: releaseURL, downloadURL: zipURL)
    }

    static func evaluate(currentVersion: String, release: UpdateRelease) throws -> UpdateCheckOutcome {
        guard let current = SemanticVersion(currentVersion) else {
            throw UpdateCheckError.invalidResponse
        }
        if release.version > current {
            return .updateAvailable(current: current.description, latest: release.version.description,
                                    releaseURL: release.releaseURL)
        }
        return .upToDate(current: current.description, latest: release.version.description)
    }

    static func fetchReleaseData(from url: URL,
                                 completion: @escaping (Result<Data, UpdateCheckError>) -> Void) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Teleprompter-macOS", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, response, error in
            if error != nil {
                completion(.failure(.network))
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completion(.failure(.invalidResponse))
                return
            }
            guard (200..<300).contains(http.statusCode) else {
                completion(.failure(.http(http.statusCode)))
                return
            }
            guard let data else {
                completion(.failure(.invalidResponse))
                return
            }
            completion(.success(data))
        }.resume()
    }
}

// MARK: - App controller

final class AppController: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSWindowDelegate {
    static let displayVersion = "1.6.1"
    static let sampleScript = """
    欢迎使用本地提词器。

    稿件库：控制台顶部可新建、切换、重命名和删除稿件，点「导入文档…」可从 .txt、.md、.rtf、.docx 导入本地文件作为新稿件；每篇稿件独立记住字号、速度、不透明度和阅读线。

    把这一段替换成你的口播稿，可以直接粘贴多行文字。

    开始：点击「开始 (Space)」按钮，或点一下提词窗后按空格。
    暂停 / 继续：提词窗内按空格；控制台焦点不在编辑区时按空格也可以。编辑区里按空格照常输入文字。
    手动滚动：在提词窗内用滚轮、触控板或方向键，自动滚动会暂时停下，松手后从当前位置继续。
    回到开头：按 R 或点击「回到顶部」。
    拖动窗口：按住提词窗内任意位置拖动；拖动边缘可调整大小。
    编辑器里的空格会正常输入文字。
    """

    private let defaults: UserDefaults
    private let loadSettings: Bool
    private let libraryURL: URL
    private(set) var scripts: [ScriptDocument] = []
    private(set) var currentScriptID = ""
    private var isApplyingScript = false

    var editorWindow: NSWindow!
    var editorTextView: NSTextView!
    var editorScroll: NSScrollView!

    var prompterWindow: PrompterPanel!
    var prompterScroll: NSScrollView!
    var prompterTextView: PrompterTextView!
    var readingLineView: ReadingLineView!

    var titleLabel: NSTextField!
    var subtitleLabel: NSTextField!
    var sectionLabel: NSTextField!
    var headerIcon: NSImageView!
    var editorCard: CardView!
    var slidersCard: CardView!
    var statusLabel: NSTextField!
    var hintLabel: NSTextField!
    var opacityLabel: NSTextField!
    var fontLabel: NSTextField!
    var speedLabel: NSTextField!
    var opacitySlider: NSSlider!
    var fontSlider: NSSlider!
    var speedSlider: NSSlider!
    var opacityValueLabel: NSTextField!
    var fontValueLabel: NSTextField!
    var speedValueLabel: NSTextField!
    var playButton: NSButton!
    var libraryButton: ScriptPickerButton!
    var newScriptButton: CoralButton!
    var renameScriptButton: CoralButton!
    var deleteScriptButton: CoralButton!
    var moreScriptButton: CoralButton!
    var importButton: CoralButton!
    var checkUpdatesMenuItem: NSMenuItem!
    var narrowPresetButton: CoralButton!
    var readingLineButton: CoralButton!
    var signatureButton: NSButton!
    private var profilePopover: NSPopover?
    var profileStatusLabel: NSTextField?
    var profileCheckButton: PopoverActionButton?
    var updateBannerButton: CoralButton!
    private(set) var hasStartedAutomaticUpdateCheck = false

    var scriptDropdown: ScriptDropdownView?
    private(set) var isScriptDropdownOpen = false
    private var dropdownMouseMonitor: Any?
    private var consoleSpaceMonitor: Any?
    private var consoleBackgroundClickMonitor: Any?
    var renameOverlay: RenameOverlayView?
    var updateNoticeOverlay: UpdateNoticeOverlayView?
    private(set) var isCheckingForUpdates = false
    private(set) var lastUpdateOutcome: UpdateCheckOutcome?
    var updateDataProvider: ((URL, @escaping (Result<Data, UpdateCheckError>) -> Void) -> Void)?
    var openURLAction: (URL) -> Void = { NSWorkspace.shared.open($0) }

    private(set) var isPlaying = false
    private var timer: Timer?
    private var manualScrollResumeWork: DispatchWorkItem?
    private(set) var isManualScrollSuspended = false

    private(set) var opacity: CGFloat = 0.88
    private(set) var fontSize: CGFloat = 48
    private(set) var speed: CGFloat = 60
    private(set) var isNarrowPresetActive = false
    private(set) var isReadingLineVisible = true
    private var savedNormalPrompterFrame: NSRect?

    static let narrowPresetSize = NSSize(width: 460, height: 300)
    static let readingLineHeight: CGFloat = 4
    static let libraryRowOverflowThreshold: CGFloat = 444
    static let pickerMaxWidth: CGFloat = 190

    init(loadSettings: Bool, storageURL: URL? = nil, defaults: UserDefaults = .standard) {
        self.loadSettings = loadSettings
        self.defaults = defaults
        self.libraryURL = storageURL ?? AppController.defaultLibraryURL()
        super.init()
        opacity = min(max(opacity, 0.25), 1.0)
        fontSize = min(max(fontSize, 24), 96)
        speed = min(max(speed, 10), 200)
        loadLibrary()
    }

    // MARK: Script library

    static func defaultLibraryURL() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("Teleprompter", isDirectory: true).appendingPathComponent("library.json")
    }

    var currentScript: ScriptDocument? {
        scripts.first(where: { $0.id == currentScriptID })
    }

    private func sanitized(_ script: ScriptDocument) -> ScriptDocument {
        var copy = script
        let trimmed = copy.title.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.title = trimmed.isEmpty ? "未命名稿件" : trimmed
        copy.opacity = Double(min(max(copy.opacity, 0.25), 1.0))
        copy.fontSize = Double(min(max(copy.fontSize, 24), 96))
        copy.speed = Double(min(max(copy.speed, 10), 200))
        return copy
    }

    private func makeMigratedOrFreshScript() -> ScriptDocument {
        let body = defaults.string(forKey: "script") ?? AppController.sampleScript
        let legacyOpacity = defaults.object(forKey: "opacity") != nil ? defaults.double(forKey: "opacity") : 0.88
        let legacyFont = defaults.object(forKey: "fontSize") != nil ? defaults.double(forKey: "fontSize") : 48
        let legacySpeed = defaults.object(forKey: "speed") != nil ? defaults.double(forKey: "speed") : 60
        let legacyLine = defaults.object(forKey: "showReadingLine") != nil ? defaults.bool(forKey: "showReadingLine") : true
        return sanitized(ScriptDocument(id: UUID().uuidString, title: "稿件 1", body: body,
                                        opacity: legacyOpacity, fontSize: legacyFont, speed: legacySpeed,
                                        showReadingLine: legacyLine))
    }

    private func backupCorruptLibrary() {
        let backup = libraryURL.deletingLastPathComponent()
            .appendingPathComponent("library.corrupt-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: libraryURL, to: backup)
    }

    private func loadLibrary() {
        if !loadSettings {
            let initial = sanitized(ScriptDocument(id: UUID().uuidString, title: "稿件 1", body: AppController.sampleScript,
                                                   opacity: Double(opacity), fontSize: Double(fontSize), speed: Double(speed),
                                                   showReadingLine: isReadingLineVisible))
            scripts = [initial]
            currentScriptID = initial.id
            applyRuntimeSettings(from: initial)
            return
        }

        if let data = try? Data(contentsOf: libraryURL) {
            if let decoded = try? JSONDecoder().decode(ScriptLibraryData.self, from: data), !decoded.scripts.isEmpty {
                var seen = Set<String>()
                scripts = decoded.scripts.map { raw in
                    var item = sanitized(raw)
                    if item.id.isEmpty || seen.contains(item.id) {
                        item.id = UUID().uuidString
                    }
                    seen.insert(item.id)
                    return item
                }
                currentScriptID = scripts.contains(where: { $0.id == decoded.selectedID }) ? decoded.selectedID : scripts[0].id
                if let selected = currentScript {
                    applyRuntimeSettings(from: selected)
                }
                return
            }
            backupCorruptLibrary()
        }

        // First v1.3 launch: migrate the v1.2 single script (or seed the sample).
        let initial = makeMigratedOrFreshScript()
        scripts = [initial]
        currentScriptID = initial.id
        applyRuntimeSettings(from: initial)
        persistLibrary()
    }

    private func applyRuntimeSettings(from script: ScriptDocument) {
        opacity = CGFloat(min(max(script.opacity, 0.25), 1.0))
        fontSize = CGFloat(min(max(script.fontSize, 24), 96))
        speed = CGFloat(min(max(script.speed, 10), 200))
        isReadingLineVisible = script.showReadingLine
    }

    private func applyCurrentScriptToUI(resetScroll: Bool) {
        guard let script = currentScript else { return }
        applyRuntimeSettings(from: script)
        opacitySlider?.doubleValue = Double(opacity)
        fontSlider?.doubleValue = Double(fontSize)
        speedSlider?.doubleValue = Double(speed)
        prompterWindow?.alphaValue = opacity
        updateControlLabels()
        updatePresetButtons()
        if editorTextView != nil {
            isApplyingScript = true
            editorTextView.string = script.body
            editorTextView.undoManager?.removeAllActions()
            editorTextView.setSelectedRange(NSRange(location: 0, length: 0))
            editorTextView.scrollToBeginningOfDocument(nil)
            isApplyingScript = false
        }
        renderPrompter(resetScroll: resetScroll)
        updateFooterStatus()
    }

    private func captureRuntimeIntoCurrentScript() {
        guard let idx = scripts.firstIndex(where: { $0.id == currentScriptID }) else { return }
        if let editor = editorTextView {
            scripts[idx].body = editor.string
        }
        scripts[idx].opacity = Double(opacity)
        scripts[idx].fontSize = Double(fontSize)
        scripts[idx].speed = Double(speed)
        scripts[idx].showReadingLine = isReadingLineVisible
    }

    private func persistLibrary() {
        guard loadSettings else { return }
        let payload = ScriptLibraryData(version: 1, selectedID: currentScriptID, scripts: scripts)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: libraryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try encoder.encode(payload)
            try data.write(to: libraryURL, options: .atomic)
        } catch {
            FileHandle.standardError.write(Data("提词器：保存稿件库失败：\(error)\n".utf8))
        }
    }

    private func nextDefaultTitle() -> String {
        let used = Set(scripts.map { $0.title })
        var number = 1
        while used.contains("稿件 \(number)") {
            number += 1
        }
        return "稿件 \(number)"
    }

    func newScript() {
        closeScriptDropdown()
        saveSettings()
        let new = sanitized(ScriptDocument(id: UUID().uuidString, title: nextDefaultTitle(), body: "",
                                           opacity: Double(opacity), fontSize: Double(fontSize), speed: Double(speed),
                                           showReadingLine: isReadingLineVisible))
        scripts.append(new)
        currentScriptID = new.id
        setPlaying(false)
        applyCurrentScriptToUI(resetScroll: true)
        updateLibraryUI()
        persistLibrary()
    }

    private func uniqueImportedTitle(_ rawTitle: String) -> String {
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "未命名稿件" : trimmed
        let used = Set(scripts.map { $0.title })
        if !used.contains(base) { return base }
        var suffix = 2
        while used.contains("\(base) \(suffix)") { suffix += 1 }
        return "\(base) \(suffix)"
    }

    @discardableResult
    func importDocument(from url: URL, maxBytes: Int = DocumentImporter.maxBytes) throws -> ScriptDocument {
        // Read and validate before touching the library so failures change nothing.
        let body = try DocumentImporter.readText(from: url, maxBytes: maxBytes)
        closeScriptDropdown()
        let title = uniqueImportedTitle(url.deletingPathExtension().lastPathComponent)
        let imported = sanitized(ScriptDocument(id: UUID().uuidString, title: title, body: body,
                                                opacity: Double(opacity), fontSize: Double(fontSize), speed: Double(speed),
                                                showReadingLine: isReadingLineVisible))
        captureRuntimeIntoCurrentScript()
        scripts.append(imported)
        currentScriptID = imported.id
        setPlaying(false)
        applyCurrentScriptToUI(resetScroll: true)
        updateLibraryUI()
        persistLibrary()
        return imported
    }

    @discardableResult
    func switchToScript(id: String) -> Bool {
        guard id != currentScriptID, scripts.contains(where: { $0.id == id }) else { return false }
        closeScriptDropdown()
        saveSettings()
        setPlaying(false)
        currentScriptID = id
        applyCurrentScriptToUI(resetScroll: true)
        updateLibraryUI()
        persistLibrary()
        return true
    }

    @discardableResult
    func renameCurrentScript(to rawTitle: String) -> Bool {
        guard let idx = scripts.firstIndex(where: { $0.id == currentScriptID }) else { return false }
        closeScriptDropdown()
        captureRuntimeIntoCurrentScript()
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        scripts[idx].title = trimmed.isEmpty ? "未命名稿件" : trimmed
        updateLibraryUI()
        persistLibrary()
        return true
    }

    func performDeleteCurrentScript() {
        guard let idx = scripts.firstIndex(where: { $0.id == currentScriptID }) else { return }
        closeScriptDropdown()
        dismissRenameModal()
        captureRuntimeIntoCurrentScript()
        setPlaying(false)
        scripts.remove(at: idx)
        if scripts.isEmpty {
            let fallback = sanitized(ScriptDocument(id: UUID().uuidString, title: "未命名稿件", body: "",
                                                    opacity: Double(opacity), fontSize: Double(fontSize), speed: Double(speed),
                                                    showReadingLine: isReadingLineVisible))
            scripts = [fallback]
            currentScriptID = fallback.id
        } else {
            currentScriptID = scripts[min(idx, scripts.count - 1)].id
        }
        applyCurrentScriptToUI(resetScroll: true)
        updateLibraryUI()
        persistLibrary()
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        buildUI()
        showInitialWindows()
        startAutomaticUpdateCheck()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        removeConsoleSpaceMonitor()
        saveSettings()
    }

    func windowWillClose(_ notification: Notification) {
        guard let win = notification.object as? NSWindow else { return }
        if win === prompterWindow {
            setPlaying(false)
        }
    }

    // MARK: Menu (needed so paste / copy / undo work in the editor)

    func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu(title: "提词器")
        appMenu.addItem(withTitle: "关于提词器", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let checkUpdates = NSMenuItem(title: "检查更新…", action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        checkUpdates.target = self
        checkUpdates.tag = 120
        appMenu.addItem(checkUpdates)
        checkUpdatesMenuItem = checkUpdates
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏提词器", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出提词器", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit

        NSApp.mainMenu = main
    }

    // MARK: UI construction

    func buildUI() {
        buildPrompterWindow()
        buildEditorWindow()
        updateControlLabels()
        updatePlayButton()
        updatePresetButtons()
        updateLibraryUI()
        updateFooterStatus()
        renderPrompter(resetScroll: true)
        installConsoleSpaceMonitor()
    }

    private func makeScrollTextView(editable: Bool, prompter: Bool) -> (NSScrollView, NSTextView) {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = !prompter
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = prompter ? .black : .white
        scroll.borderType = .noBorder

        let tv: NSTextView = prompter ? PrompterTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
                                      : NSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.isRichText = false
        tv.isEditable = editable
        tv.isSelectable = editable
        tv.allowsUndo = editable
        tv.drawsBackground = !prompter
        tv.backgroundColor = prompter ? .black : .white
        tv.textColor = prompter ? .white : Palette.ink
        if !prompter {
            tv.insertionPointColor = Palette.accent
        }
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false

        scroll.documentView = tv
        return (scroll, tv)
    }

    private func buildPrompterWindow() {
        prompterWindow = PrompterPanel(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 400),
            styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        prompterWindow.title = "提词窗口"
        prompterWindow.titleVisibility = .hidden
        prompterWindow.titlebarAppearsTransparent = true
        prompterWindow.isOpaque = true
        prompterWindow.backgroundColor = .black
        prompterWindow.alphaValue = opacity
        prompterWindow.level = .floating
        prompterWindow.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        prompterWindow.isMovableByWindowBackground = true
        prompterWindow.hidesOnDeactivate = false
        prompterWindow.isReleasedWhenClosed = false
        prompterWindow.minSize = NSSize(width: 320, height: 180)
        prompterWindow.delegate = self

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 400))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.cgColor
        root.autoresizingMask = [.width, .height]

        let (scroll, tv) = makeScrollTextView(editable: false, prompter: true)
        prompterScroll = scroll
        prompterTextView = tv as? PrompterTextView
        prompterScroll.frame = root.bounds
        prompterScroll.autoresizingMask = [.width, .height]
        prompterScroll.contentView.postsFrameChangedNotifications = true
        prompterTextView.textContainerInset = NSSize(width: 48, height: 120)
        prompterTextView.insertionPointColor = .clear
        root.addSubview(prompterScroll)
        readingLineView = ReadingLineView(frame: .zero)
        readingLineView.isHidden = !isReadingLineVisible
        root.addSubview(readingLineView)
        prompterWindow.contentView = root
        prompterWindow.initialFirstResponder = prompterTextView

        prompterTextView.onTogglePlay = { [weak self] in self?.togglePlay() }
        prompterTextView.onRetake = { [weak self] in self?.retakeSection() }
        prompterTextView.onReset = { [weak self] in self?.resetToTop() }
        prompterTextView.onManualScroll = { [weak self] delta in self?.manualScroll(by: delta) }
        prompterTextView.onUserScroll = { [weak self] in self?.noteManualScroll() }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(prompterClipFrameChanged(_:)),
            name: NSView.frameDidChangeNotification,
            object: prompterScroll.contentView
        )
    }

    private func buildEditorWindow() {
        editorWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        editorWindow.title = "提词器 · 控制台"
        editorWindow.minSize = NSSize(width: 430, height: 540)
        editorWindow.isReleasedWhenClosed = false
        editorWindow.delegate = self
        editorWindow.backgroundColor = Palette.bg
        editorWindow.titlebarAppearsTransparent = true

        let root = LayoutView(frame: NSRect(x: 0, y: 0, width: 500, height: 680))
        root.onLayout = { [weak self] in self?.layoutControls() }
        editorWindow.contentView = root

        headerIcon = NSImageView(frame: NSRect(x: 20, y: 18, width: 34, height: 34))
        headerIcon.image = NSApp.applicationIconImage
        headerIcon.imageScaling = .scaleProportionallyUpOrDown
        headerIcon.wantsLayer = true
        headerIcon.layer?.cornerRadius = 8
        headerIcon.layer?.masksToBounds = true
        root.addSubview(headerIcon)

        titleLabel = NSTextField(labelWithString: "提词器")
        titleLabel.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        titleLabel.textColor = Palette.ink
        root.addSubview(titleLabel)

        subtitleLabel = NSTextField(labelWithString: "本地提词 · 简洁 · 无后台联网")
        subtitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = Palette.sub
        root.addSubview(subtitleLabel)

        sectionLabel = NSTextField(labelWithString: "提词脚本")
        sectionLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        sectionLabel.textColor = Palette.sub
        root.addSubview(sectionLabel)

        libraryButton = ScriptPickerButton()
        libraryButton.title = "稿件 1"
        libraryButton.target = self
        libraryButton.action = #selector(libraryButtonPressed(_:))
        libraryButton.tag = 108
        libraryButton.toolTip = "切换稿件"
        newScriptButton = CoralButton(title: "新建", style: .secondary, target: self, action: #selector(newScriptPressed(_:)))
        newScriptButton.tag = 109
        newScriptButton.toolTip = "新建空白稿件，默认继承当前阅读参数"
        renameScriptButton = CoralButton(title: "重命名", style: .secondary, target: self, action: #selector(renameScriptPressed(_:)))
        renameScriptButton.tag = 110
        renameScriptButton.toolTip = "重命名当前稿件"
        deleteScriptButton = CoralButton(title: "删除", style: .secondary, target: self, action: #selector(deleteScriptPressed(_:)))
        deleteScriptButton.tag = 111
        deleteScriptButton.toolTip = "删除当前稿件；删除前会确认"
        importButton = CoralButton(title: "导入文档…", style: .secondary, target: self, action: #selector(importDocumentPressed(_:)))
        importButton.tag = 112
        importButton.toolTip = "从本地 .txt、.md、.rtf 或 .docx 文件导入为新稿件"
        moreScriptButton = CoralButton(title: "更多 ▾", style: .secondary, target: self, action: #selector(moreScriptsPressed(_:)))
        moreScriptButton.tag = 115
        moreScriptButton.toolTip = "更多操作（重命名、删除）"
        for b in [libraryButton!, newScriptButton!, importButton!, renameScriptButton!, deleteScriptButton!, moreScriptButton!] {
            root.addSubview(b)
        }

        let (scroll, tv) = makeScrollTextView(editable: true, prompter: false)
        editorScroll = scroll
        editorTextView = tv
        editorTextView.delegate = self
        editorTextView.font = NSFont.systemFont(ofSize: 14.5)
        editorTextView.textContainerInset = NSSize(width: 4, height: 4)
        editorTextView.string = currentScript?.body ?? AppController.sampleScript

        editorCard = CardView()
        editorCard.addSubview(editorScroll)
        root.addSubview(editorCard)

        slidersCard = CardView()
        root.addSubview(slidersCard)

        opacityLabel = makeSliderLabel("不透明度")
        fontLabel = makeSliderLabel("字号")
        speedLabel = makeSliderLabel("滚动速度")
        opacityValueLabel = makeValueLabel()
        fontValueLabel = makeValueLabel()
        speedValueLabel = makeValueLabel()
        for v in [opacityLabel!, fontLabel!, speedLabel!, opacityValueLabel!, fontValueLabel!, speedValueLabel!] {
            slidersCard.addSubview(v)
        }

        opacitySlider = CoralSlider(value: Double(opacity), minValue: 0.25, maxValue: 1.0, target: self, action: #selector(opacityChanged(_:)))
        fontSlider = CoralSlider(value: Double(fontSize), minValue: 24, maxValue: 96, target: self, action: #selector(fontSizeChanged(_:)))
        speedSlider = CoralSlider(value: Double(speed), minValue: 10, maxValue: 200, target: self, action: #selector(speedChanged(_:)))
        for s in [opacitySlider!, fontSlider!, speedSlider!] {
            s.isContinuous = true
            slidersCard.addSubview(s)
        }

        playButton = CoralButton(title: "开始 (Space)", style: .primary, target: self, action: #selector(playButtonPressed(_:)))
        let resetButton = CoralButton(title: "回到顶部 (R)", style: .secondary, target: self, action: #selector(resetButtonPressed(_:)))
        let showButton = CoralButton(title: "显示提词窗", style: .secondary, target: self, action: #selector(showPrompterPressed(_:)))
        let retakeButton = CoralButton(title: "重录本段 (T)", style: .secondary, target: self, action: #selector(retakePressed(_:)))
        retakeButton.tag = 105
        retakeButton.toolTip = "按空白行分段，回到当前段开头并在顶部留出约两行起读空间；保持播放或暂停"

        narrowPresetButton = CoralButton(title: "镜头下窄窗", style: .secondary, target: self, action: #selector(narrowPresetPressed(_:)))
        narrowPresetButton.tag = 106
        narrowPresetButton.toolTip = "把提词窗移到当前屏幕上方居中的窄窗；可继续拖动摆位，退出后恢复原窗口尺寸和位置"
        readingLineButton = CoralButton(title: "隐藏阅读线", style: .secondary, target: self, action: #selector(readingLinePressed(_:)))
        readingLineButton.tag = 107
        readingLineButton.toolTip = "显示或隐藏与 T 重录起读位置对齐的固定淡橙红阅读线；不影响文字和鼠标操作"

        for b in [playButton!, resetButton, showButton, retakeButton, narrowPresetButton!, readingLineButton!] {
            root.addSubview(b)
        }
        playButton.tag = 101
        resetButton.tag = 102
        showButton.tag = 103

        signatureButton = NSButton(title: "社长杨鹏鹏 · 版本 \(AppController.displayVersion)", target: self, action: #selector(signaturePressed(_:)))
        signatureButton.isBordered = false
        signatureButton.focusRingType = .none
        signatureButton.alignment = .right
        signatureButton.attributedTitle = NSAttributedString(
            string: "社长杨鹏鹏 · 版本 \(AppController.displayVersion)",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: Palette.accent,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
            ]
        )
        signatureButton.toolTip = "点击查看简介与 GitHub"
        signatureButton.tag = 104
        root.addSubview(signatureButton)

        statusLabel = NSTextField(labelWithString: "")
        statusLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = Palette.sub
        statusLabel.maximumNumberOfLines = 1
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.tag = 113
        statusLabel.toolTip = "编辑内容自动保存到本机；字数不含空白字符，段数按空白行分隔"
        root.addSubview(statusLabel)

        hintLabel = NSTextField(labelWithString: "Space 开始/暂停（编辑区除外） · T 重录 · R 顶部 · 拖动提词窗可移动")
        hintLabel.font = NSFont.systemFont(ofSize: 11)
        hintLabel.textColor = Palette.sub
        hintLabel.maximumNumberOfLines = 1
        hintLabel.lineBreakMode = .byTruncatingTail
        hintLabel.tag = 114
        root.addSubview(hintLabel)

        updateBannerButton = CoralButton(title: "", style: .primary, target: self, action: #selector(updateBannerPressed(_:)))
        updateBannerButton.tag = 121
        updateBannerButton.toolTip = "发现新版本，点击查看并前往下载"
        updateBannerButton.isHidden = true
        root.addSubview(updateBannerButton)
    }

    private func makeSliderLabel(_ title: String) -> NSTextField {
        let l = NSTextField(labelWithString: title)
        l.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        l.textColor = Palette.ink
        l.alignment = .left
        return l
    }

    private func makeValueLabel() -> NSTextField {
        let l = NSTextField(labelWithString: "")
        l.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        l.textColor = Palette.sub
        l.alignment = .right
        return l
    }

    func layoutControls() {
        guard let root = editorWindow.contentView else { return }
        let b = root.bounds
        let pad: CGFloat = 20
        let w = b.width

        headerIcon.frame = NSRect(x: pad, y: 16, width: 36, height: 36)
        titleLabel.frame = NSRect(x: pad + 46, y: 14, width: w - 2 * pad - 46, height: 22)
        subtitleLabel.frame = NSRect(x: pad + 46, y: 36, width: w - 2 * pad - 46, height: 15)

        // Library row: compact picker, New, Rename, Delete and Import all share
        // one row at the default width. Only Rename/Delete collapse into More
        // when the window is genuinely too narrow for the full row.
        let libraryY: CGFloat = 62
        let libraryH: CGFloat = 30
        let gap: CGFloat = 6
        let newW: CGFloat = 52
        let renameW: CGFloat = 52
        let deleteW: CGFloat = 52
        let moreW: CGFloat = 68
        let importW: CGFloat = 84
        let overflow = w < AppController.libraryRowOverflowThreshold

        if overflow {
            let fixed = newW + moreW + importW + gap * 3
            let pickerW = min(AppController.pickerMaxWidth, max(120, w - 2 * pad - fixed))
            libraryButton.frame = NSRect(x: pad, y: libraryY, width: pickerW, height: libraryH)
            newScriptButton.frame = NSRect(x: libraryButton.frame.maxX + gap, y: libraryY, width: newW, height: libraryH)
            moreScriptButton.frame = NSRect(x: newScriptButton.frame.maxX + gap, y: libraryY, width: moreW, height: libraryH)
            importButton.frame = NSRect(x: moreScriptButton.frame.maxX + gap, y: libraryY, width: importW, height: libraryH)
            renameScriptButton.frame = .zero
            deleteScriptButton.frame = .zero
            renameScriptButton.isHidden = true
            deleteScriptButton.isHidden = true
            moreScriptButton.isHidden = false
        } else {
            let fixed = newW + renameW + deleteW + importW + gap * 4
            let pickerW = min(AppController.pickerMaxWidth, max(120, w - 2 * pad - fixed))
            libraryButton.frame = NSRect(x: pad, y: libraryY, width: pickerW, height: libraryH)
            newScriptButton.frame = NSRect(x: libraryButton.frame.maxX + gap, y: libraryY, width: newW, height: libraryH)
            renameScriptButton.frame = NSRect(x: newScriptButton.frame.maxX + gap, y: libraryY, width: renameW, height: libraryH)
            deleteScriptButton.frame = NSRect(x: renameScriptButton.frame.maxX + gap, y: libraryY, width: deleteW, height: libraryH)
            importButton.frame = NSRect(x: deleteScriptButton.frame.maxX + gap, y: libraryY, width: importW, height: libraryH)
            moreScriptButton.frame = .zero
            renameScriptButton.isHidden = false
            deleteScriptButton.isHidden = false
            moreScriptButton.isHidden = true
        }
        importButton.isHidden = false

        let sectionY: CGFloat = 102
        sectionLabel.frame = NSRect(x: pad + 2, y: sectionY, width: 160, height: 14)
        let editorTop: CGFloat = sectionY + 20

        let slidersH: CGFloat = 112
        let presetsH: CGFloat = 34
        let buttonsH: CGFloat = 34
        let footerH: CGFloat = 36
        let bottomPad: CGFloat = 14
        let gaps: CGFloat = 14 + 8 + 8 + 8
        let editorH = max(120, b.height - editorTop - slidersH - presetsH - buttonsH - footerH - gaps - bottomPad)

        editorCard.frame = NSRect(x: pad, y: editorTop, width: w - 2 * pad, height: editorH)
        let innerInset: CGFloat = 10
        editorScroll.frame = NSRect(x: innerInset, y: innerInset, width: w - 2 * pad - innerInset * 2, height: editorH - innerInset * 2)
        editorScroll.wantsLayer = true
        editorScroll.layer?.cornerRadius = 8

        var y = editorTop + editorH + 14
        slidersCard.frame = NSRect(x: pad, y: y, width: w - 2 * pad, height: slidersH)
        let rowH: CGFloat = 34
        let rowInsetX: CGFloat = 14
        let labelW: CGFloat = 70
        let valueW: CGFloat = 62
        let sliderW = w - 2 * pad - rowInsetX * 2 - labelW - valueW - 16
        for (i, pair) in [(opacitySlider!, opacityLabel!, opacityValueLabel!), (fontSlider!, fontLabel!, fontValueLabel!), (speedSlider!, speedLabel!, speedValueLabel!)].enumerated() {
            let rowY: CGFloat = 8 + CGFloat(i) * rowH
            pair.1.frame = NSRect(x: rowInsetX, y: rowY + 8, width: labelW, height: 18)
            pair.0.frame = NSRect(x: rowInsetX + labelW + 8, y: rowY + 5, width: sliderW, height: 24)
            pair.2.frame = NSRect(x: w - 2 * pad - rowInsetX - valueW, y: rowY + 8, width: valueW, height: 18)
        }
        y += slidersH + 8

        let buttonGap: CGFloat = 8
        let totalW = w - 2 * pad
        let presetW = (totalW - buttonGap) / 2
        narrowPresetButton.frame = NSRect(x: pad, y: y, width: presetW, height: presetsH)
        readingLineButton.frame = NSRect(x: pad + presetW + buttonGap, y: y, width: presetW, height: presetsH)
        y += presetsH + 8

        let primaryW = (totalW - buttonGap * 3) / 4
        let sideW = primaryW
        playButton.frame = NSRect(x: pad, y: y, width: primaryW, height: buttonsH)
        if let reset = root.viewWithTag(102) {
            reset.frame = NSRect(x: pad + primaryW + buttonGap, y: y, width: sideW, height: buttonsH)
        }
        if let show = root.viewWithTag(103) {
            show.frame = NSRect(x: pad + primaryW + buttonGap + sideW + buttonGap, y: y, width: sideW, height: buttonsH)
        }
        root.viewWithTag(105)?.frame = NSRect(x: pad + (primaryW + buttonGap) * 3, y: y, width: sideW, height: buttonsH)
        y += buttonsH + 8

        let footerY = b.height - bottomPad - footerH
        let sigSize = signatureButton.attributedTitle.size()
        let sigW = min(w - 2 * pad, ceil(sigSize.width) + 8)
        signatureButton.frame = NSRect(x: w - pad - sigW, y: footerY + footerH - 18, width: sigW, height: 18)
        let leftX = pad + 2
        let leftW = max(0, signatureButton.frame.minX - 12 - leftX)
        statusLabel.frame = NSRect(x: leftX, y: footerY, width: leftW, height: 16)
        hintLabel.frame = NSRect(x: leftX, y: footerY + 18, width: leftW, height: 15)
        updateBannerButton.frame = NSRect(x: w - pad - 186, y: 12, width: 186, height: 28)
    }

    private func showInitialWindows() {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let ew = editorWindow.frame
        let ex = visible.minX + 20
        let ey = visible.minY + 20
        editorWindow.setFrameOrigin(NSPoint(x: ex, y: ey))

        let pw = prompterWindow.frame
        let px = max(visible.minX + 20, visible.maxX - pw.width - 20)
        let py = max(visible.minY + 20, visible.maxY - pw.height - 20)
        prompterWindow.setFrameOrigin(NSPoint(x: px, y: py))
        _ = ew

        NSApp.activate(ignoringOtherApps: true)
        editorWindow.makeKeyAndOrderFront(nil)
        editorWindow.makeFirstResponder(editorTextView)
        prompterWindow.orderFront(nil)
    }

    // MARK: Rendering

    private func updateControlLabels() {
        opacityValueLabel.stringValue = "\(Int((opacity * 100).rounded()))%"
        fontValueLabel.stringValue = "\(Int(fontSize)) pt"
        speedValueLabel.stringValue = "\(Int(speed)) pt/s"
        opacitySlider?.needsDisplay = true
        fontSlider?.needsDisplay = true
        speedSlider?.needsDisplay = true
    }

    private func updatePlayButton() {
        playButton?.title = isPlaying ? "暂停 (Space)" : "开始 (Space)"
    }

    private func updatePresetButtons() {
        narrowPresetButton?.title = isNarrowPresetActive ? "退出窄窗" : "镜头下窄窗"
        narrowPresetButton?.setStyle(isNarrowPresetActive ? .active : .secondary)
        readingLineButton?.title = isReadingLineVisible ? "隐藏阅读线" : "显示阅读线"
        readingLineButton?.setStyle(isReadingLineVisible ? .active : .secondary)
    }

    func updateLibraryUI() {
        let title = currentScript?.title ?? "未命名稿件"
        libraryButton?.title = title
        libraryButton?.setAccessibilityLabel("选择稿件：\(title)")
        libraryButton?.toolTip = scripts.count > 1 ? "切换稿件（共 \(scripts.count) 篇）" : "当前只有一篇稿件；点「新建」添加"
    }

    static func promptSections(in text: String) -> [Int] {
        let source = text as NSString
        var starts: [Int] = []
        var offset = 0
        var needsStart = true
        while offset < source.length {
            let range = source.lineRange(for: NSRange(location: offset, length: 0))
            let blank = source.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !blank && needsStart { starts.append(range.location) }
            needsStart = blank
            offset = NSMaxRange(range)
        }
        return starts
    }

    /// Non-whitespace character count and blank-line-delimited section count for the footer.
    func scriptStats(for text: String) -> (characters: Int, sections: Int) {
        let characters = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
        return (characters, AppController.promptSections(in: text).count)
    }

    func updateFooterStatus() {
        guard statusLabel != nil, editorTextView != nil else { return }
        let stats = scriptStats(for: editorTextView.string)
        let name = "字数 \(stats.characters) · 段数 \(stats.sections)"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11, weight: .regular),
            .foregroundColor: Palette.sub,
        ]
        statusLabel.attributedStringValue = NSAttributedString(string: name, attributes: attributes)
        statusLabel.toolTip = "编辑内容自动保存到本机；字数不含空白字符，段数按空白行分隔"
    }

    func makeDeleteConfirmationAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "删除稿件「\(currentScript?.title ?? "未命名稿件")」？"
        alert.informativeText = "删除后无法恢复。如果这是最后一篇稿件，会自动新建一篇空白稿。"
        alert.addButton(withTitle: "取消")
        let deleteButton = alert.addButton(withTitle: "删除")
        deleteButton.hasDestructiveAction = true
        return alert
    }

    func renderPrompter(resetScroll: Bool) {
        guard prompterTextView != nil, editorTextView != nil else { return }
        let keepY = prompterScroll.contentView.bounds.origin.y
        let text = editorTextView.string

        let para = NSMutableParagraphStyle()
        para.lineSpacing = max(8, fontSize * 0.28)
        para.paragraphSpacing = max(10, fontSize * 0.35)
        para.lineBreakMode = .byWordWrapping
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .paragraphStyle: para,
        ]
        prompterTextView.defaultParagraphStyle = para
        prompterTextView.font = font
        prompterTextView.textColor = .white
        prompterTextView.typingAttributes = attrs
        prompterTextView.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: attrs))

        updatePrompterHeight()
        programmaticScroll(to: resetScroll ? 0 : keepY)
    }

    func updatePrompterHeight() {
        guard prompterTextView != nil, prompterScroll != nil else { return }
        let clip = prompterScroll.contentView
        let clipW = max(clip.bounds.width, 1)
        if abs(prompterTextView.frame.width - clipW) > 0.5 {
            var f = prompterTextView.frame
            f.size.width = clipW
            prompterTextView.frame = f
        }
        // Keep enough top padding for the two-line retake lead even at large font sizes.
        let lead = readingLeadOffset()
        let topInset = max(120, lead)
        if abs(prompterTextView.textContainerInset.height - topInset) > 0.5 {
            prompterTextView.textContainerInset = NSSize(width: prompterTextView.textContainerInset.width, height: topInset)
        }
        guard let lm = prompterTextView.layoutManager, let tc = prompterTextView.textContainer else { return }
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc)
        let inset = prompterTextView.textContainerInset
        let needed = ceil(used.height + inset.height * 2 + 8)
        // Leave enough trailing space to bring even a one-line final section to the reading edge.
        let lastStartY = sectionStarts().last.map { sectionY($0) } ?? 0
        let h = max(needed, clip.bounds.height + lastStartY)
        if abs(prompterTextView.frame.height - h) > 0.5 {
            var f = prompterTextView.frame
            f.size.height = h
            prompterTextView.frame = f
        }
        updateReadingLine()
    }

    func maxScrollY() -> CGFloat {
        let clipH = prompterScroll.contentView.bounds.height
        return max(0, prompterTextView.frame.height - clipH)
    }

    func programmaticScroll(to y: CGFloat) {
        let clip = prompterScroll.contentView
        let clamped = max(0, min(y, maxScrollY()))
        clip.scroll(to: NSPoint(x: 0, y: clamped))
        prompterScroll.reflectScrolledClipView(clip)
    }

    // MARK: Reading line & narrow camera preset

    // Viewport-fixed guide whose top edge matches the exact T retake lead.
    func updateReadingLine() {
        guard let root = prompterWindow?.contentView,
              readingLineView != nil,
              prompterScroll != nil
        else { return }
        let lead = readingLeadOffset()
        // The viewport guide is fixed to the scroll view's top edge, so it does
        // not depend on the document's current scroll offset. AppKit's root view
        // is non-flipped, hence distance-from-top maps to frame.maxY - lead.
        let boundaryY = prompterScroll.frame.maxY - lead
        let insetX: CGFloat = root.bounds.width < 420 ? 18 : 28
        let lineHeight = AppController.readingLineHeight
        let clampInset = max(0, insetX)
        let frame = NSRect(x: clampInset,
                           y: boundaryY - lineHeight,
                           width: max(0, root.bounds.width - clampInset * 2),
                           height: lineHeight)
        readingLineView.frame = frame
        // Hide only when the reading boundary itself falls outside a very short viewport.
        readingLineView.isHidden = !isReadingLineVisible || boundaryY < -0.5 || boundaryY > root.bounds.height + 0.5
        readingLineView.needsDisplay = true
    }

    func narrowPresetTargetFrame() -> NSRect {
        let screen = prompterWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let width = min(AppController.narrowPresetSize.width, max(320, visible.width - 40))
        let height = min(AppController.narrowPresetSize.height, max(180, visible.height - 40))
        let topInset: CGFloat = 8
        let x = visible.midX - width / 2
        let y = visible.maxY - topInset - height
        return NSRect(x: round(x), y: round(y), width: round(width), height: round(height))
    }

    func toggleNarrowPreset() {
        if isNarrowPresetActive {
            exitNarrowPreset()
        } else {
            enterNarrowPreset()
        }
    }

    func enterNarrowPreset() {
        guard !isNarrowPresetActive else { return }
        savedNormalPrompterFrame = prompterWindow.frame
        let keepY = prompterScroll.contentView.bounds.origin.y
        let target = narrowPresetTargetFrame()
        isNarrowPresetActive = true
        prompterWindow.setFrame(target, display: true)
        prompterWindow.contentView?.layoutSubtreeIfNeeded()
        updatePrompterHeight()
        // Window resizing can make AppKit chase the prior focus/first responder;
        // pin the reading position so text never jumps under the titlebar.
        programmaticScroll(to: keepY)
        updatePresetButtons()
        updateReadingLine()
    }

    func exitNarrowPreset() {
        guard isNarrowPresetActive else { return }
        let keepY = prompterScroll.contentView.bounds.origin.y
        isNarrowPresetActive = false
        if let restore = savedNormalPrompterFrame {
            prompterWindow.setFrame(restore, display: true)
        }
        savedNormalPrompterFrame = nil
        prompterWindow.contentView?.layoutSubtreeIfNeeded()
        updatePrompterHeight()
        programmaticScroll(to: keepY)
        updatePresetButtons()
        updateReadingLine()
    }

    func setReadingLineVisible(_ visible: Bool) {
        guard isReadingLineVisible != visible else {
            updateReadingLine()
            return
        }
        isReadingLineVisible = visible
        updatePresetButtons()
        updateReadingLine()
        saveSettings()
    }

    func toggleReadingLine() {
        setReadingLineVisible(!isReadingLineVisible)
    }

    @objc private func narrowPresetPressed(_ sender: Any?) {
        toggleNarrowPreset()
    }

    @objc private func readingLinePressed(_ sender: Any?) {
        toggleReadingLine()
    }

    @objc private func prompterClipFrameChanged(_ note: Notification) {
        // Keep content height in sync when the reading window is resized.
        guard prompterTextView != nil else { return }
        updatePrompterHeight()
        let y = prompterScroll.contentView.bounds.origin.y
        if y > maxScrollY() {
            programmaticScroll(to: maxScrollY())
        }
        updateReadingLine()
    }

    // MARK: Playback

    private func startTimer() {
        timer?.invalidate()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.advance(dt: 1.0 / 60.0)
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    func setPlaying(_ playing: Bool) {
        guard isPlaying != playing else {
            updatePlayButton()
            return
        }
        isPlaying = playing
        if playing {
            startTimer()
        } else {
            cancelManualScrollResume()
            stopTimer()
        }
        updatePlayButton()
    }

    func advance(dt: CGFloat) {
        guard isPlaying else { return }
        let maxY = maxScrollY()
        let current = prompterScroll.contentView.bounds.origin.y
        let next = current + speed * dt
        if next >= maxY - 0.01 {
            programmaticScroll(to: maxY)
            setPlaying(false)
        } else {
            programmaticScroll(to: next)
        }
    }

    func togglePlay() {
        if isPlaying {
            setPlaying(false)
            return
        }
        updatePrompterHeight()
        let maxY = maxScrollY()
        if maxY > 0 && prompterScroll.contentView.bounds.origin.y >= maxY - 1 {
            programmaticScroll(to: 0)
        }
        setPlaying(true)
    }

    // Blank lines delimit sections; soft wrapping never creates a section.
    func sectionStarts() -> [Int] {
        let text = prompterTextView.string as NSString
        var starts: [Int] = []
        var offset = 0
        var needsStart = true
        while offset < text.length {
            let range = text.lineRange(for: NSRange(location: offset, length: 0))
            let blank = text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !blank && needsStart { starts.append(range.location) }
            needsStart = blank
            offset = NSMaxRange(range)
        }
        return starts
    }

    func sectionY(_ index: Int) -> CGFloat {
        guard let lm = prompterTextView.layoutManager, let tc = prompterTextView.textContainer else { return 0 }
        lm.ensureLayout(for: tc)
        let glyph = lm.glyphIndexForCharacter(at: index)
        return lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + prompterTextView.textContainerOrigin.y
    }

    // Height of one rendered line at the given character, including line spacing.
    func readingLineHeight(atCharacter index: Int) -> CGFloat {
        guard let lm = prompterTextView.layoutManager, let tc = prompterTextView.textContainer else { return 0 }
        lm.ensureLayout(for: tc)
        let length = (prompterTextView.string as NSString).length
        if length > 0 {
            let charIndex = min(max(index, 0), length - 1)
            let glyph = lm.glyphIndexForCharacter(at: charIndex)
            if glyph < lm.numberOfGlyphs {
                return lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).height
            }
        }
        let font = prompterTextView.font ?? NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let spacing = prompterTextView.defaultParagraphStyle?.lineSpacing ?? max(8, fontSize * 0.28)
        return lm.defaultLineHeight(for: font) + spacing
    }

    // Section starts land two rendered lines below the viewport top so reading
    // has a little lead-in space; the offset scales with the current font size.
    func readingLeadOffset() -> CGFloat {
        readingLineHeight(atCharacter: sectionStarts().first ?? 0) * 2
    }

    @objc private func retakePressed(_ sender: Any?) { retakeSection() }

    func retakeSection() {
        updatePrompterHeight()
        let y = prompterScroll.contentView.bounds.minY
        let starts = sectionStarts()
        guard let first = starts.first else { return }
        let lead = readingLeadOffset()
        let anchor = y + lead
        let start = starts.last(where: { sectionY($0) <= anchor + 0.5 }) ?? first
        let target = max(0, sectionY(start) - lead)
        programmaticScroll(to: target)
        if isPlaying {
            cancelManualScrollResume()
            startTimer()
        }
    }

    func resetToTop() {
        setPlaying(false)
        programmaticScroll(to: 0)
    }

    func manualScroll(by delta: CGFloat) {
        programmaticScroll(to: prompterScroll.contentView.bounds.origin.y + delta)
    }

    // User wheel / trackpad scroll: pause the timer only while the gesture is
    // active, then continue automatic scrolling from wherever they landed.
    func noteManualScroll() {
        guard isPlaying else { return }
        stopTimer()
        isManualScrollSuspended = true
        manualScrollResumeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.finishManualScroll() }
        manualScrollResumeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    func finishManualScroll() {
        manualScrollResumeWork = nil
        guard isManualScrollSuspended, isPlaying else { return }
        isManualScrollSuspended = false
        startTimer()
    }

    private func cancelManualScrollResume() {
        manualScrollResumeWork?.cancel()
        manualScrollResumeWork = nil
        isManualScrollSuspended = false
    }

    // MARK: Script library actions

    @objc private func libraryButtonPressed(_ sender: Any?) {
        if isScriptDropdownOpen {
            closeScriptDropdown()
        } else {
            openScriptDropdown()
        }
    }

    func makeMoreScriptsMenu() -> NSMenu {
        let menu = NSMenu(title: "更多")
        let rename = NSMenuItem(title: "重命名…", action: #selector(renameScriptPressed(_:)), keyEquivalent: "")
        rename.target = self
        let delete = NSMenuItem(title: "删除…", action: #selector(deleteScriptPressed(_:)), keyEquivalent: "")
        delete.target = self
        menu.addItem(rename)
        menu.addItem(delete)
        return menu
    }

    @objc private func moreScriptsPressed(_ sender: Any?) {
        guard let button = moreScriptButton, let root = editorWindow?.contentView else { return }
        closeScriptDropdown()
        let menu = makeMoreScriptsMenu()
        let origin = root.convert(NSPoint(x: button.frame.minX, y: button.frame.maxY + 2), from: button.superview)
        menu.popUp(positioning: nil, at: origin, in: root)
    }

    func openScriptDropdown() {
        guard renameOverlay == nil, updateNoticeOverlay == nil,
              let root = editorWindow?.contentView, libraryButton != nil else { return }
        closeScriptDropdown()
        let dropdown = ScriptDropdownView(scripts: scripts, currentID: currentScriptID)
        dropdown.onSelect = { [weak self] id in
            self?.closeScriptDropdown()
            _ = self?.switchToScript(id: id)
            self?.editorWindow?.makeFirstResponder(self?.editorTextView)
        }
        dropdown.onCancel = { [weak self] in
            self?.closeScriptDropdown()
            self?.editorWindow?.makeFirstResponder(self?.editorTextView)
        }
        root.addSubview(dropdown)
        scriptDropdown = dropdown
        isScriptDropdownOpen = true
        positionScriptDropdown()
        dropdown.layoutSubtreeIfNeeded()
        dropdown.revealActiveRow()
        editorWindow?.makeFirstResponder(dropdown)
        installDropdownMouseMonitor()
    }

    private func positionScriptDropdown() {
        guard let dropdown = scriptDropdown, let root = editorWindow?.contentView else { return }
        let pickerFrame = libraryButton.frame
        let width = min(max(pickerFrame.width, 210), max(120, root.bounds.width - pickerFrame.minX - 12))
        let y = pickerFrame.maxY + 4
        let availableHeight = max(70, root.bounds.height - y - 10)
        let height = min(dropdown.preferredHeight(), availableHeight)
        dropdown.frame = NSRect(x: pickerFrame.minX, y: y, width: width, height: height)
    }

    private func installDropdownMouseMonitor() {
        if let monitor = dropdownMouseMonitor {
            NSEvent.removeMonitor(monitor)
        }
        dropdownMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] event in
            guard let self, self.isScriptDropdownOpen,
                  let window = self.editorWindow, event.window === window,
                  let root = window.contentView else { return event }
            let point = root.convert(event.locationInWindow, from: nil)
            if let dropdown = self.scriptDropdown, dropdown.frame.contains(point) { return event }
            if self.libraryButton.frame.contains(point) { return event }
            self.closeScriptDropdown()
            return event
        }
    }

    func closeScriptDropdown() {
        if let monitor = dropdownMouseMonitor {
            NSEvent.removeMonitor(monitor)
            dropdownMouseMonitor = nil
        }
        scriptDropdown?.removeFromSuperview()
        scriptDropdown = nil
        isScriptDropdownOpen = false
    }

    @objc private func newScriptPressed(_ sender: Any?) {
        newScript()
        editorWindow?.makeFirstResponder(editorTextView)
    }

    @objc private func renameScriptPressed(_ sender: Any?) {
        requestRenameCurrentScript()
    }

    @objc private func deleteScriptPressed(_ sender: Any?) {
        requestDeleteCurrentScript()
    }

    @objc private func importDocumentPressed(_ sender: Any?) {
        guard let window = editorWindow else { return }
        let panel = NSOpenPanel()
        panel.title = "导入文档"
        panel.prompt = "导入"
        panel.message = "选择要导入的文档（支持 .txt、.md、.rtf、.docx，最大 5 MB）"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.plainText, .rtf]
        for ext in ["txt", "md", "markdown", "docx"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        panel.allowedContentTypes = types
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                try self.importDocument(from: url)
                self.editorWindow?.makeFirstResponder(self.editorTextView)
            } catch {
                self.makeImportErrorAlert(for: url, error: error).runModal()
            }
        }
    }

    func makeImportErrorAlert(for url: URL, error: Error) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "无法导入「\(url.lastPathComponent)」"
        alert.informativeText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        alert.addButton(withTitle: "好")
        return alert
    }

    func renameValidationMessage(for rawTitle: String) -> String? {
        guard let script = currentScript else { return nil }
        let trimmed = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "名称不能为空，请输入稿件名称。" }
        if scripts.contains(where: { $0.id != script.id && $0.title == trimmed }) {
            return "已有同名稿件，请换一个名称。"
        }
        return nil
    }

    func requestRenameCurrentScript() {
        closeScriptDropdown()
        dismissRenameModal()
        guard let script = currentScript, let root = editorWindow?.contentView else { return }
        let overlay = RenameOverlayView(
            currentTitle: script.title,
            validator: { [weak self] raw in self?.renameValidationMessage(for: raw) },
            onCommit: { [weak self] raw in
                guard let self else { return }
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                _ = self.renameCurrentScript(to: trimmed)
                self.dismissRenameModal()
                self.editorWindow?.makeFirstResponder(self.editorTextView)
            },
            onCancel: { [weak self] in
                self?.dismissRenameModal()
                self?.editorWindow?.makeFirstResponder(self?.editorTextView)
            })
        overlay.frame = root.bounds
        overlay.autoresizingMask = [.width, .height]
        overlay.onBackdropClick = { [weak self] in
            self?.dismissRenameModal()
            self?.editorWindow?.makeFirstResponder(self?.editorTextView)
        }
        root.addSubview(overlay)
        renameOverlay = overlay
        root.layoutSubtreeIfNeeded()
        editorWindow?.makeFirstResponder(overlay.textField)
        overlay.textField.selectText(nil)
    }

    func dismissRenameModal() {
        renameOverlay?.removeFromSuperview()
        renameOverlay = nil
    }

    func requestDeleteCurrentScript() {
        let alert = makeDeleteConfirmationAlert()
        if alert.runModal() == .alertSecondButtonReturn {
            performDeleteCurrentScript()
        }
    }

    // MARK: Manual update check

    /// Runs once per app launch after the UI is up. The request itself is the
    /// same asynchronous GitHub latest-release fetch as the manual command; a
    /// failure or up-to-date result stays silent and never interrupts recording.
    func startAutomaticUpdateCheck() {
        guard !hasStartedAutomaticUpdateCheck else { return }
        hasStartedAutomaticUpdateCheck = true
        performUpdateCheck(isAutomatic: true)
    }

    @objc func checkForUpdates(_ sender: Any?) {
        performUpdateCheck(isAutomatic: false)
    }

    private func performUpdateCheck(isAutomatic: Bool) {
        guard !isCheckingForUpdates else { return }
        if !isAutomatic { closeScriptDropdown() }
        isCheckingForUpdates = true
        checkUpdatesMenuItem?.title = "正在检查更新…"
        checkUpdatesMenuItem?.isEnabled = false
        updateProfileUpdateStatus()
        let endpoint = UpdateChecker.latestReleaseURL
        let fetch = updateDataProvider ?? { url, completion in
            UpdateChecker.fetchReleaseData(from: url, completion: completion)
        }
        let finish: (Result<Data, UpdateCheckError>) -> Void = { [weak self] result in
            if Thread.isMainThread {
                self?.finishUpdateCheck(result, isAutomatic: isAutomatic)
            } else {
                DispatchQueue.main.async { self?.finishUpdateCheck(result, isAutomatic: isAutomatic) }
            }
        }
        fetch(endpoint, finish)
    }

    private func finishUpdateCheck(_ result: Result<Data, UpdateCheckError>, isAutomatic: Bool) {
        isCheckingForUpdates = false
        checkUpdatesMenuItem?.title = "检查更新…"
        checkUpdatesMenuItem?.isEnabled = true
        let outcome: UpdateCheckOutcome
        switch result {
        case .failure(let error):
            outcome = .failed(message: error.errorDescription ?? "无法检查更新，请稍后再试。")
        case .success(let data):
            do {
                let release = try UpdateChecker.parseRelease(data: data)
                outcome = try UpdateChecker.evaluate(currentVersion: AppController.displayVersion, release: release)
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? "更新信息格式异常，请稍后再试。"
                outcome = .failed(message: message)
            }
        }
        lastUpdateOutcome = outcome
        updateProfileUpdateStatus()
        if !isAutomatic {
            presentUpdateNotice(for: outcome)
        }
    }

    func profileUpdateStatusText() -> String {
        if isCheckingForUpdates { return "正在检查更新…" }
        guard let outcome = lastUpdateOutcome else { return "可手动检查新版本" }
        switch outcome {
        case .updateAvailable(_, let latest, _):
            return "有新版本 v\(latest)"
        case .upToDate:
            return "已是最新版本"
        case .failed:
            return "检查失败，请稍后重试"
        }
    }

    func updateProfileUpdateStatus() {
        profileStatusLabel?.stringValue = profileUpdateStatusText()
        profileCheckButton?.setTitleText(isCheckingForUpdates ? "检查中…" : "检查更新")
        profileCheckButton?.isEnabled = !isCheckingForUpdates
        updateUpdateBanner()
    }

    /// The console only shows a visible banner after a successful check that
    /// found a newer version. Up-to-date, failed, and pending states hide it.
    func updateUpdateBanner() {
        guard updateBannerButton != nil else { return }
        if case .updateAvailable(_, let latest, _)? = lastUpdateOutcome {
            updateBannerButton.title = "发现新版本 v\(latest) · 查看"
            updateBannerButton.isHidden = false
            updateBannerButton.setAccessibilityLabel("发现新版本 v\(latest)，查看更新")
        } else {
            updateBannerButton.title = ""
            updateBannerButton.isHidden = true
        }
    }

    @objc private func updateBannerPressed(_ sender: Any?) {
        guard let outcome = lastUpdateOutcome, case .updateAvailable = outcome else { return }
        profilePopover?.performClose(nil)
        presentUpdateNotice(for: outcome)
    }

    func presentUpdateNotice(for outcome: UpdateCheckOutcome) {
        dismissUpdateNotice()
        let overlay: UpdateNoticeOverlayView
        switch outcome {
        case .updateAvailable(let current, let latest, let url):
            overlay = UpdateNoticeOverlayView(
                title: "发现新版本 \(latest)",
                message: "当前版本 \(current)，最新版本 \(latest)。是否前往 GitHub 发布页下载？",
                primaryTitle: "前往下载",
                secondaryTitle: "稍后")
            overlay.onPrimary = { [weak self] in
                self?.openURLAction(url)
                self?.dismissUpdateNotice()
            }
            overlay.onSecondary = { [weak self] in
                self?.dismissUpdateNotice()
            }
        case .upToDate(let current, _):
            overlay = UpdateNoticeOverlayView(
                title: "已是最新版本",
                message: "当前版本 \(current) 已是最新版本。",
                primaryTitle: "好",
                secondaryTitle: nil)
            overlay.onPrimary = { [weak self] in self?.dismissUpdateNotice() }
        case .failed(let message):
            overlay = UpdateNoticeOverlayView(
                title: "无法检查更新",
                message: message,
                primaryTitle: "好",
                secondaryTitle: nil)
            overlay.onPrimary = { [weak self] in self?.dismissUpdateNotice() }
        }
        overlay.onBackdropClick = { [weak self] in self?.dismissUpdateNotice() }
        guard let root = editorWindow?.contentView else { return }
        overlay.frame = root.bounds
        overlay.autoresizingMask = [.width, .height]
        root.addSubview(overlay)
        updateNoticeOverlay = overlay
        root.layoutSubtreeIfNeeded()
    }

    func dismissUpdateNotice() {
        updateNoticeOverlay?.removeFromSuperview()
        updateNoticeOverlay = nil
    }

    // MARK: About signature

    @objc private func signaturePressed(_ sender: Any?) {
        if profilePopover == nil {
            profilePopover = makeProfilePopover()
        }
        updateProfileUpdateStatus()
        guard let button = signatureButton else { return }
        profilePopover?.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
    }

    func makeProfilePopover() -> NSPopover {
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true

        let vc = NSViewController()
        let v = LayoutView(frame: NSRect(x: 0, y: 0, width: 360, height: 218))
        vc.view = v

        let name = NSTextField(labelWithString: "社长杨鹏鹏")
        name.font = NSFont.systemFont(ofSize: 17, weight: .bold)
        name.textColor = Palette.ink
        name.frame = NSRect(x: 20, y: 18, width: 210, height: 24)
        v.addSubview(name)

        let ver = NSTextField(labelWithString: "版本 \(AppController.displayVersion)")
        ver.font = NSFont.systemFont(ofSize: 10)
        ver.textColor = Palette.sub
        ver.alignment = .right
        ver.frame = NSRect(x: 236, y: 22, width: 104, height: 16)
        v.addSubview(ver)

        let accent = NSView(frame: NSRect(x: 20, y: 46, width: 28, height: 3))
        accent.wantsLayer = true
        accent.layer?.backgroundColor = Palette.accent.cgColor
        accent.layer?.cornerRadius = 1.5
        v.addSubview(accent)

        let bio = NSTextField(wrappingLabelWithString: "码造社社长，独立开发者，15 年全栈开发经验。\n专注 AI 工具、Obsidian 与个人知识管理，持续做产品、写代码、记录实践。")
        bio.font = NSFont.systemFont(ofSize: 12)
        bio.textColor = Palette.sub
        bio.frame = NSRect(x: 20, y: 58, width: 320, height: 58)
        v.addSubview(bio)

        let link = PopoverActionButton(title: "GitHub · github.com/mazaoshe", style: .primary,
                                       target: self, action: #selector(openGitHub(_:)))
        link.frame = NSRect(x: 20, y: 126, width: 320, height: 32)
        v.addSubview(link)

        let checkButton = PopoverActionButton(title: "检查更新", style: .secondary,
                                              target: self, action: #selector(checkUpdatesFromProfile(_:)))
        checkButton.frame = NSRect(x: 20, y: 168, width: 104, height: 30)
        v.addSubview(checkButton)

        let status = NSTextField(labelWithString: "")
        status.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        status.textColor = Palette.sub
        status.alignment = .left
        status.maximumNumberOfLines = 1
        status.lineBreakMode = .byTruncatingTail
        status.frame = NSRect(x: 136, y: 175, width: 204, height: 16)
        v.addSubview(status)

        profileStatusLabel = status
        profileCheckButton = checkButton
        updateProfileUpdateStatus()

        pop.contentViewController = vc
        return pop
    }

    @objc private func checkUpdatesFromProfile(_ sender: Any?) {
        profilePopover?.performClose(nil)
        checkForUpdates(sender)
    }

    @objc private func openGitHub(_ sender: Any?) {
        if let url = URL(string: "https://github.com/mazaoshe") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Actions

    // MARK: Console Space shortcut

    /// Installs one local key monitor for the console window. Space toggles
    /// playback unless text is being edited or a dropdown/overlay/popover is
    /// active. Consuming the event here also prevents a focused button from
    /// activating a second time.
    func installConsoleSpaceMonitor() {
        guard consoleSpaceMonitor == nil else { return }
        consoleSpaceMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleConsoleSpaceEvent(event) ? nil : event
        }
        consoleBackgroundClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, event.window === self.editorWindow else { return event }
            self.clearEditorFocusForBackgroundClick(event)
            return event
        }
    }

    func removeConsoleSpaceMonitor() {
        if let monitor = consoleSpaceMonitor {
            NSEvent.removeMonitor(monitor)
            consoleSpaceMonitor = nil
        }
        if let monitor = consoleBackgroundClickMonitor {
            NSEvent.removeMonitor(monitor)
            consoleBackgroundClickMonitor = nil
        }
    }

    var isConsoleSpaceMonitorInstalled: Bool { consoleSpaceMonitor != nil && consoleBackgroundClickMonitor != nil }

    /// Clicking blank console areas leaves text editing so Space can control
    /// playback there. Clicks on the editor card, buttons, sliders, text fields
    /// and overlays keep their normal focus behavior.
    func clearEditorFocusForBackgroundClick(_ event: NSEvent) {
        guard let window = editorWindow, let root = window.contentView,
              let responder = window.firstResponder as? NSTextView, responder.isEditable else { return }
        let point = root.convert(event.locationInWindow, from: nil)
        if editorCard.frame.contains(point) { return }
        guard let hit = root.hitTest(point) else { return }
        var view: NSView? = hit
        while let current = view {
            if current is NSButton || current is NSSlider || current is NSTextView || current is NSScrollView { return }
            if let field = current as? NSTextField, field.isEditable { return }
            if current === editorCard || current === scriptDropdown
                || current === renameOverlay || current === updateNoticeOverlay { return }
            view = current.superview
        }
        window.makeFirstResponder(nil)
    }

    func hasActiveConsoleModalOrPopup() -> Bool {
        isScriptDropdownOpen || renameOverlay != nil || updateNoticeOverlay != nil
            || profilePopover?.isShown == true || editorWindow?.attachedSheet != nil
            || NSApp.modalWindow != nil
    }

    func isEditingTextInConsole() -> Bool {
        guard let window = editorWindow, let responder = window.firstResponder else { return false }
        if let textView = responder as? NSTextView, textView.isEditable { return true }
        if let textField = responder as? NSTextField, textField.isEditable { return true }
        if let fieldEditor = window.fieldEditor(false, for: nil) as? NSTextView,
           responder === fieldEditor, fieldEditor.isEditable { return true }
        return false
    }

    /// Returns true when the event was consumed as the console play/pause
    /// shortcut. Non-Space events, modified Space, other windows, text editing,
    /// and modal/popup states pass through untouched.
    @discardableResult
    func handleConsoleSpaceEvent(_ event: NSEvent, in targetWindow: NSWindow? = nil) -> Bool {
        guard event.type == .keyDown, event.keyCode == 49 else { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control])
        guard mods.isEmpty else { return false }
        guard let window = targetWindow ?? event.window, window === editorWindow else { return false }
        guard !hasActiveConsoleModalOrPopup() else { return false }
        guard !isEditingTextInConsole() else { return false }
        if event.isARepeat { return true }
        togglePlay()
        return true
    }

    @objc private func playButtonPressed(_ sender: Any?) {
        togglePlay()
        if isPlaying {
            // Hand keyboard focus to the reading window so Space pauses.
            prompterWindow.makeKeyAndOrderFront(nil)
            prompterWindow.makeFirstResponder(prompterTextView)
        }
    }

    @objc private func resetButtonPressed(_ sender: Any?) {
        resetToTop()
    }

    @objc private func showPrompterPressed(_ sender: Any?) {
        prompterWindow.makeKeyAndOrderFront(nil)
        prompterWindow.makeFirstResponder(prompterTextView)
    }

    @objc func opacityChanged(_ sender: NSSlider) {
        opacity = min(max(CGFloat(sender.doubleValue), 0.25), 1.0)
        prompterWindow.alphaValue = opacity
        updateControlLabels()
        saveSettings()
    }

    @objc func fontSizeChanged(_ sender: NSSlider) {
        let newValue = min(max(CGFloat(sender.doubleValue.rounded()), 24), 96)
        guard newValue != fontSize else { return }
        fontSize = newValue
        updateControlLabels()
        renderPrompter(resetScroll: false)
        saveSettings()
    }

    @objc func speedChanged(_ sender: NSSlider) {
        speed = min(max(CGFloat(sender.doubleValue.rounded()), 10), 200)
        updateControlLabels()
        saveSettings()
    }

    func windowDidResignKey(_ notification: Notification) {
        if let w = notification.object as? NSWindow, w === prompterWindow {
            setPlaying(false)
        }
    }

    // MARK: Editor delegate

    func textDidChange(_ notification: Notification) {
        guard !isApplyingScript, (notification.object as? NSTextView) === editorTextView else { return }
        setPlaying(false)
        renderPrompter(resetScroll: true)
        updateFooterStatus()
        saveSettings()
    }

    private func saveSettings() {
        captureRuntimeIntoCurrentScript()
        persistLibrary()
    }
}

// MARK: - Self test (headless: windows are never ordered on screen)

enum SelfTest {
    static func run(_ c: AppController) -> Bool {
        var failures: [String] = []
        func check(_ condition: Bool, _ name: String) {
            print("\(condition ? "PASS" : "FAIL")  \(name)")
            if !condition { failures.append(name) }
        }

        c.editorWindow.contentView?.layoutSubtreeIfNeeded()
        c.editorWindow.contentView?.layout()
        c.prompterWindow.contentView?.layoutSubtreeIfNeeded()

        // 1. Window character
        check(c.prompterWindow.level == .floating, "prompter window level is .floating (always on top)")
        check(c.prompterWindow.styleMask.contains(.resizable), "prompter window is resizable")
        check(c.prompterWindow.styleMask.contains(.fullSizeContentView) && c.prompterWindow.titleVisibility == .hidden, "prompter window uses full-size hidden-titlebar surface")
        check(c.prompterWindow.isMovableByWindowBackground, "prompter window movable by background drag")
        check(c.prompterWindow.collectionBehavior.contains(.canJoinAllSpaces) && c.prompterWindow.collectionBehavior.contains(.fullScreenAuxiliary), "prompter joins all spaces / full-screen auxiliary")
        check(c.prompterWindow is PrompterPanel && c.prompterWindow.canBecomeKey, "prompter is a key-capable NSPanel")
        check(abs(c.prompterWindow.alphaValue - 0.88) < 0.001, "default opacity is applied to window (0.88)")

        // 2. Opacity slider
        c.opacitySlider.doubleValue = 0.5
        c.opacityChanged(c.opacitySlider)
        check(abs(c.prompterWindow.alphaValue - 0.5) < 0.001, "opacity slider changes window alpha to 0.5")
        c.opacitySlider.doubleValue = 0.88
        c.opacityChanged(c.opacitySlider)

        // 3. Editor -> prompter text sync with a long script
        let long = (1...40).map { "第\($0)行：这是用于验证自动滚动行为的测试脚本内容。" }.joined(separator: "\n")
        c.editorTextView.string = long
        c.textDidChange(Notification(name: NSText.didChangeNotification, object: c.editorTextView))
        c.prompterWindow.contentView?.layoutSubtreeIfNeeded()
        check(c.prompterTextView.string == long, "editor text syncs to prompter text")
        check(c.maxScrollY() > 300, "long script produces scrollable content (maxScrollY=\(Int(c.maxScrollY())))")
        check(abs(c.prompterScroll.contentView.bounds.origin.y) < 0.01, "new text resets reading position to top")

        // 4. Space in prompter toggles playback on/off
        func spaceEvent() -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                             windowNumber: c.prompterWindow.windowNumber, context: nil,
                             characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!
        }
        check(c.prompterTextView.acceptsFirstResponder, "prompter text view accepts first responder (Space reaches it)")
        check(c.prompterWindow.makeFirstResponder(c.prompterTextView), "prompter text view can become first responder")
        c.prompterTextView.keyDown(with: spaceEvent())
        check(c.isPlaying, "Space in prompter starts playback")
        check(c.playButton.title.contains("暂停"), "play button shows 暂停 while playing")

        // 5. Auto scroll amount over 1 second at 60 pt/s
        c.speedSlider.doubleValue = 60
        c.speedChanged(c.speedSlider)
        check(c.speed == 60, "speed slider updates speed to 60 pt/s")
        let startY = c.prompterScroll.contentView.bounds.origin.y
        for _ in 0..<60 { c.advance(dt: 1.0 / 60.0) }
        let afterY = c.prompterScroll.contentView.bounds.origin.y
        check(abs((afterY - startY) - 60) <= 1.5, "auto-scroll advances 60 pt in 1 s at 60 pt/s (moved \(Int(afterY - startY)))")

        // 6. Manual wheel scroll suspends then resumes auto-scroll from new position
        if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -12, wheel2: 0, wheel3: 0),
           let wheel = NSEvent(cgEvent: cg) {
            let beforeWheel = c.prompterScroll.contentView.bounds.origin.y
            c.prompterTextView.scrollWheel(with: wheel)
            check(c.isPlaying, "wheel / trackpad scroll keeps playback intent (still playing)")
            check(c.isManualScrollSuspended, "wheel / trackpad scroll suspends auto-scroll during gesture")
            c.finishManualScroll()
            let afterWheel = c.prompterScroll.contentView.bounds.origin.y
            check(c.isPlaying && !c.isManualScrollSuspended, "auto-scroll resumes after wheel scroll ends")
            _ = (beforeWheel, afterWheel)
        } else {
            c.noteManualScroll()
            check(c.isPlaying && c.isManualScrollSuspended, "noteManualScroll suspends playback (synthetic wheel event unavailable)")
            c.finishManualScroll()
            check(c.isPlaying && !c.isManualScrollSuspended, "auto-scroll resumes after manual scroll ends")
        }

        // 7. Arrow-key manual scroll moves position and keeps auto-scroll running
        let beforeManual = c.prompterScroll.contentView.bounds.origin.y
        c.manualScroll(by: 100)
        check(c.isPlaying, "arrow manual scroll keeps auto-scroll running")
        let manualY = c.prompterScroll.contentView.bounds.origin.y
        check(abs((manualY - beforeManual) - 100) <= 1.0, "manual scroll moves reading position by 100 pt")
        c.advance(dt: 1.0 / 60.0)
        let afterManualAdvance = c.prompterScroll.contentView.bounds.origin.y
        check(afterManualAdvance > manualY, "auto-scroll continues from manual scroll position")

        // 8. Pause with Space
        c.prompterTextView.keyDown(with: spaceEvent())
        check(!c.isPlaying, "Space in prompter pauses playback")

        // 9. Manual scroll while paused does not start playback
        let pausedY = c.prompterScroll.contentView.bounds.origin.y
        c.noteManualScroll()
        c.finishManualScroll()
        check(!c.isPlaying, "manual scroll while paused does not auto-start playback")
        _ = pausedY

        // 10. R resets to top and pauses
        c.setPlaying(true)
        c.prompterTextView.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                          windowNumber: c.prompterWindow.windowNumber, context: nil,
                                                          characters: "r", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15)!)
        check(!c.isPlaying && c.prompterScroll.contentView.bounds.origin.y < 0.01, "R stops playback and returns to top")

        // 11. Reaching the end stops playback at the bottom
        c.speedSlider.doubleValue = 200
        c.speedChanged(c.speedSlider)
        c.togglePlay()
        var guardCount = 0
        while c.isPlaying && guardCount < 20000 {
            c.advance(dt: 1.0 / 60.0)
            guardCount += 1
        }
        check(!c.isPlaying, "playback stops automatically at the end of the script")
        check(abs(c.prompterScroll.contentView.bounds.origin.y - c.maxScrollY()) < 0.5, "final position is clamped to the bottom")

        // 12. Pressing Space at the end restarts from the top
        c.prompterTextView.keyDown(with: spaceEvent())
        check(c.isPlaying && c.prompterScroll.contentView.bounds.origin.y < 0.01, "Space at end restarts from top")
        c.setPlaying(false)

        // 13. Editor uses a normal editable NSTextView and does not toggle playback on Space
        check(c.editorTextView.isEditable && !(c.editorTextView is PrompterTextView), "editor is a standard editable NSTextView")
        c.editorTextView.string = "AB"
        c.editorTextView.setSelectedRange(NSRange(location: 1, length: 0))
        c.editorTextView.insertText(" ", replacementRange: NSRange(location: 1, length: 0))
        check(c.editorTextView.string == "A B" && !c.isPlaying, "normal space inserts in editor without toggling playback")

        // 13b. Console Space shortcut: non-text focus toggles, editor and modals do not.
        func consoleSpaceEvent(repeat isRepeat: Bool = false, modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                             windowNumber: c.editorWindow.windowNumber, context: nil,
                             characters: " ", charactersIgnoringModifiers: " ", isARepeat: isRepeat, keyCode: 49)!
        }
        check(c.isConsoleSpaceMonitorInstalled, "console installs a local key monitor for Space")
        c.setPlaying(false)
        check(c.editorWindow.makeFirstResponder(c.editorTextView), "editor can become console first responder")
        check(!c.handleConsoleSpaceEvent(consoleSpaceEvent()), "Space event passes through while editor is focused")
        check(!c.isPlaying, "Space with editor focus does not toggle playback")
        let editorBefore = c.editorTextView.string
        let insertSpot = (editorBefore as NSString).length
        c.editorTextView.insertText(" ", replacementRange: NSRange(location: insertSpot, length: 0))
        check(c.editorTextView.string == editorBefore + " " && !c.isPlaying,
              "Space typed in editor inserts a space without toggling playback")

        // Clicking a blank console area releases text focus so Space toggles playback there.
        if let rootView = c.editorWindow.contentView {
            func clickEvent(atRoot point: NSPoint) -> NSEvent {
                NSEvent.mouseEvent(with: .leftMouseDown, location: rootView.convert(point, to: nil),
                                   modifierFlags: [], timestamp: 0, windowNumber: c.editorWindow.windowNumber,
                                   context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            check(c.editorWindow.makeFirstResponder(c.editorTextView), "editor focused before background click")
            let insideCard = NSPoint(x: c.editorCard.frame.midX, y: c.editorCard.frame.midY)
            c.clearEditorFocusForBackgroundClick(clickEvent(atRoot: insideCard))
            check(c.editorWindow.firstResponder === c.editorTextView,
                  "clicking inside the editor card keeps text focus")
            c.clearEditorFocusForBackgroundClick(clickEvent(atRoot: NSPoint(x: 4, y: 4)))
            check(!(c.editorWindow.firstResponder is NSTextView),
                  "clicking a blank console area releases editor focus")
            let consumedBlank = c.handleConsoleSpaceEvent(consoleSpaceEvent(), in: c.editorWindow)
            check(consumedBlank && c.isPlaying,
                  "Space after clicking a blank console area starts playback")
            _ = c.handleConsoleSpaceEvent(consoleSpaceEvent(), in: c.editorWindow)
            check(!c.isPlaying, "Space in blank console area pauses playback")
        }

        let focusButton = c.editorWindow.makeFirstResponder(c.playButton)
        check(focusButton && c.editorWindow.firstResponder === c.playButton,
              "play button can hold console keyboard focus")
        let consumedStart = c.handleConsoleSpaceEvent(consoleSpaceEvent(), in: c.editorWindow)
        check(consumedStart && c.isPlaying && c.playButton.title.contains("暂停"),
              "Space on focused console button starts playback once and updates the button title")
        let consumedStop = c.handleConsoleSpaceEvent(consoleSpaceEvent(), in: c.editorWindow)
        check(consumedStop && !c.isPlaying && c.playButton.title.contains("开始"),
              "second Space in console pauses playback instead of double-toggling")

        // Shared playback state: a console start is visible to the prompter, and prompter Space pauses it.
        _ = c.handleConsoleSpaceEvent(consoleSpaceEvent(), in: c.editorWindow)
        check(c.isPlaying, "console Space starts shared playback")
        c.prompterTextView.keyDown(with: spaceEvent())
        check(!c.isPlaying && c.playButton.title.contains("开始"),
              "prompter Space pauses playback started from the console and syncs the button")
        c.prompterTextView.keyDown(with: spaceEvent())
        check(c.isPlaying && c.playButton.title.contains("暂停"),
              "prompter Space starts playback and syncs the console button")
        _ = c.handleConsoleSpaceEvent(consoleSpaceEvent(), in: c.editorWindow)
        check(!c.isPlaying && c.playButton.title.contains("开始"),
              "console Space pauses playback started from the prompter")

        // Key repeat is consumed but never toggles again.
        check(c.handleConsoleSpaceEvent(consoleSpaceEvent(repeat: true), in: c.editorWindow) && !c.isPlaying,
              "repeated Space key events are consumed without toggling playback")
        // Modified Space and events from the prompter window are left alone.
        check(!c.handleConsoleSpaceEvent(consoleSpaceEvent(modifiers: .command), in: c.editorWindow) && !c.isPlaying,
              "Command-Space is not treated as the console play shortcut")
        check(!c.handleConsoleSpaceEvent(consoleSpaceEvent(), in: c.prompterWindow) && !c.isPlaying,
              "console shortcut ignores events targeted at the prompter window")

        // Dropdown open blocks the shortcut while it owns the keyboard.
        c.openScriptDropdown()
        check(c.editorWindow.makeFirstResponder(c.playButton) || c.isScriptDropdownOpen,
              "dropdown opens for modal Space check")
        check(!c.handleConsoleSpaceEvent(consoleSpaceEvent(), in: c.editorWindow) && !c.isPlaying,
              "Space while script dropdown is open does not toggle playback")
        c.closeScriptDropdown()

        // Rename overlay blocks the shortcut.
        _ = c.editorWindow.makeFirstResponder(c.playButton)
        c.requestRenameCurrentScript()
        check(!c.handleConsoleSpaceEvent(consoleSpaceEvent(), in: c.editorWindow) && !c.isPlaying,
              "Space while rename overlay is open does not toggle playback")
        c.dismissRenameModal()

        // Update notice overlay blocks the shortcut.
        _ = c.editorWindow.makeFirstResponder(c.playButton)
        c.presentUpdateNotice(for: .upToDate(current: "1.6.1", latest: "1.6.1"))
        check(!c.handleConsoleSpaceEvent(consoleSpaceEvent(), in: c.editorWindow) && !c.isPlaying,
              "Space while update notice overlay is open does not toggle playback")
        c.dismissUpdateNotice()
        _ = c.editorWindow.makeFirstResponder(c.editorTextView)
        c.setPlaying(false)

        // 14. Font size control updates prompter font
        c.fontSlider.doubleValue = 64
        c.fontSizeChanged(c.fontSlider)
        let font = c.prompterTextView.font?.pointSize ?? 0
        check(abs(font - 64) < 0.5, "font size slider updates prompter font to 64 pt (got \(font))")

        // 15. Signature mark in bottom-right of script editor area
        c.editorWindow.contentView?.layoutSubtreeIfNeeded()
        c.editorWindow.contentView?.layout()
        let sig = c.signatureButton!
        check(sig.attributedTitle.string.contains("社长杨鹏鹏") && sig.attributedTitle.string.contains("版本 1.6.1"), "signature mark shows 社长杨鹏鹏 and 版本 1.6.1")
        let winH = c.editorWindow.contentView?.bounds.height ?? 0
        check(sig.frame.maxX <= (c.editorWindow.contentView?.bounds.width ?? 0) + 0.5 && sig.frame.minY > c.editorScroll.frame.maxY && sig.frame.maxY <= winH, "signature mark sits at bottom-right of the script editor area")
        let pop = c.makeProfilePopover()
        let subviews = pop.contentViewController?.view.subviews ?? []
        let texts = subviews.compactMap { ($0 as? NSTextField)?.stringValue } + subviews.compactMap { ($0 as? NSButton)?.title }
        check(texts.contains(where: { $0.contains("码造社") }), "profile popover contains concise bio")
        check(texts.contains(where: { $0.contains("github.com/mazaoshe") }), "profile popover contains GitHub link")
        check(texts.contains(where: { $0.contains("版本 1.6.1") }), "profile popover shows version 1.6.1")
        let profileButtons = subviews.compactMap { $0 as? PopoverActionButton }
        let gitHubButton = profileButtons.first(where: { $0.title.contains("github.com/mazaoshe") })
        let profileCheck = profileButtons.first(where: { $0.title == "检查更新" })
        let profileBounds = pop.contentViewController?.view.bounds ?? .zero
        check(profileButtons.count == 2 && gitHubButton != nil && profileCheck != nil,
              "profile popover exposes visible GitHub and Check for Updates buttons")
        if let gitHubButton, let profileCheck {
            check(gitHubButton.frame.width > 100 && gitHubButton.frame.height >= 28
                  && gitHubButton.frame.minX >= 0 && gitHubButton.frame.maxX <= profileBounds.maxX
                  && gitHubButton.frame.maxY <= profileBounds.maxY
                  && gitHubButton.attributedTitle.string.contains("github.com/mazaoshe")
                  && gitHubButton.attributedTitle.attributes(at: 0, effectiveRange: nil)[.foregroundColor] as? NSColor == .white
                  && gitHubButton.layer?.backgroundColor == Palette.accent.cgColor,
                  "GitHub button in profile popover has visible accent background and white title")
            check(profileCheck.frame.width >= 80 && profileCheck.frame.height >= 28
                  && profileCheck.frame.maxX <= profileBounds.maxX && profileCheck.frame.maxY <= profileBounds.maxY
                  && profileCheck.attributedTitle.string == "检查更新"
                  && profileCheck.layer?.backgroundColor == Palette.card.cgColor,
                  "Check for Updates button in profile popover is visible and labelled")
        }
        let profileTexts = (pop.contentViewController?.view.subviews ?? []).compactMap { ($0 as? NSTextField)?.stringValue }
        check(profileTexts.contains(where: { $0.contains("检查") || $0.contains("更新") }),
              "profile popover shows a short update status line")

        c.setPlaying(false)
        c.fontSlider.doubleValue = 48
        c.fontSizeChanged(c.fontSlider)
        func yNow() -> CGFloat { c.prompterScroll.contentView.bounds.minY }
        let script = [String(repeating: "中文自动换行测试。", count: 30),
                      String(repeating: "第二段内容。", count: 30),
                      String(repeating: "第三段重录内容。", count: 40),
                      String(repeating: "末段。", count: 40)].joined(separator: "\n \n")
        c.editorTextView.string = script
        c.renderPrompter(resetScroll: true)
        let sections = c.sectionStarts()
        check(sections.count == 4, "Chinese wrapped text uses blank-line sections")
        let lead48 = c.readingLeadOffset()
        check(lead48 > 80, "retake lead covers about two rendered lines at 48 pt (lead=\(Int(lead48)))")

        // Third section, paused: start lands two lines below viewport top.
        c.programmaticScroll(to: c.sectionY(sections[2]) + 80)
        c.retakeSection()
        let expected3 = max(0, c.sectionY(sections[2]) - c.readingLeadOffset())
        check(abs(yNow() - expected3) < 1, "retake third section scrolls to its start minus lead")
        check(abs((c.sectionY(sections[2]) - yNow()) - c.readingLeadOffset()) < 1, "third section start sits two lines below viewport top")
        check(!c.isPlaying, "paused retake stays paused")
        c.retakeSection()
        check(abs(yNow() - expected3) < 1, "consecutive T presses stay on the same section")

        // First section also gets the reading lead.
        c.programmaticScroll(to: c.sectionY(sections[0]) + 40)
        c.retakeSection()
        check(abs((c.sectionY(sections[0]) - yNow()) - c.readingLeadOffset()) < 1, "first section start also sits two lines below viewport top")
        check(!c.isPlaying, "first section retake stays paused")

        // Lead scales with font size.
        var leads: [CGFloat] = []
        for size in [24.0, 80.0] {
            c.fontSlider.doubleValue = size
            c.fontSizeChanged(c.fontSlider)
            c.renderPrompter(resetScroll: true)
            let starts = c.sectionStarts()
            let lead = c.readingLeadOffset()
            leads.append(lead)
            c.programmaticScroll(to: c.sectionY(starts[2]) + 60)
            c.retakeSection()
            check(abs((c.sectionY(starts[2]) - yNow()) - lead) < 1, "retake lead scales with \(Int(size)) pt font")
        }
        check(leads[0] < lead48 && lead48 < leads[1], "retake lead grows with font size (\(Int(leads[0])) < \(Int(lead48)) < \(Int(leads[1])))")

        // Playing retake keeps playing and cancels any manual-scroll pause.
        c.fontSlider.doubleValue = 48
        c.fontSizeChanged(c.fontSlider)
        c.renderPrompter(resetScroll: true)
        let playingSections = c.sectionStarts()
        c.programmaticScroll(to: c.sectionY(playingSections[2]) + 80)
        c.setPlaying(true)
        c.noteManualScroll()
        c.retakeSection()
        check(c.isPlaying && !c.isManualScrollSuspended, "playing retake keeps playing and clears manual scroll suspension")
        check(abs((c.sectionY(playingSections[2]) - yNow()) - c.readingLeadOffset()) < 1, "playing retake lands with the same reading lead")
        let afterRetakeY = yNow()
        c.advance(dt: 1.0 / 60.0)
        check(yNow() > afterRetakeY, "auto-scroll continues after playing retake")
        c.setPlaying(false)

        // One-line final section can reach the reading position from the bottom and via button/T.
        c.editorTextView.string = String(repeating: "前段中文内容。", count: 60) + "\n\n短末段。"
        c.renderPrompter(resetScroll: true)
        let shortStarts = c.sectionStarts()
        let lastY = c.sectionY(shortStarts.last!)
        let finalLead = c.readingLeadOffset()
        let expectedLast = max(0, lastY - finalLead)
        check(c.maxScrollY() >= lastY, "single-line final section can reach reading edge")
        c.programmaticScroll(to: c.maxScrollY())
        c.editorWindow.contentView?.viewWithTag(105).map { ($0 as? NSButton)?.performClick(nil) }
        check(abs(yNow() - expectedLast) < 1 && !c.isPlaying, "button at bottom selects short final section with lead and stays paused")
        check(abs((lastY - yNow()) - finalLead) < 1, "single-line final section sits two lines below viewport top")
        c.retakeSection()
        check(abs(yNow() - expectedLast) < 1, "consecutive retake keeps single-line final section in place")

        // Anchor boundary: just before final start (relative to reading line) selects preceding section.
        c.programmaticScroll(to: max(0, lastY - finalLead - 2))
        c.retakeSection()
        let expectedFirst = max(0, c.sectionY(shortStarts[0]) - c.readingLeadOffset())
        check(abs(yNow() - expectedFirst) < 1, "before section boundary selects preceding section")

        // T at final section while playing keeps playback and uses lead.
        c.programmaticScroll(to: lastY)
        c.setPlaying(true)
        let tEvent = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: c.prompterWindow.windowNumber, context: nil, characters: "t", charactersIgnoringModifiers: "t", isARepeat: false, keyCode: 17)!
        c.prompterTextView.keyDown(with: tEvent)
        check(abs(yNow() - expectedLast) < 1 && c.isPlaying, "T at final boundary selects final section with lead and keeps playing")
        c.setPlaying(false)

        // Reading line: fixed at the same lead T uses, follows font & window.
        let root = c.prompterWindow.contentView!
        func lineLeadDistance() -> CGFloat {
            c.prompterScroll.frame.maxY - c.readingLineView.frame.maxY
        }
        func verifyLineMatchesT(_ name: String) {
            c.prompterWindow.contentView?.layoutSubtreeIfNeeded()
            c.updateReadingLine()
            c.retakeSection()
            let lead = c.readingLeadOffset()
            check(c.readingLineView != nil && !c.readingLineView.isHidden, "\(name): reading line is visible")
            check(abs(lineLeadDistance() - lead) < 1.5, "\(name): reading line aligns with T lead (line=\(Int(lineLeadDistance())) lead=\(Int(lead)))")
            check(abs((c.sectionY(c.sectionStarts().first!) - yNow()) - lead) < 1.5, "\(name): first section starts at the reading line after T (offset=\(Int(c.sectionY(c.sectionStarts().first!) - yNow())) lead=\(Int(lead)))")
            check(c.readingLineView.hitTest(NSPoint(x: 10, y: 1)) == nil, "\(name): reading line does not intercept mouse events")
        }
        c.fontSlider.doubleValue = 48
        c.fontSizeChanged(c.fontSlider)
        c.editorTextView.string = script
        c.renderPrompter(resetScroll: true)
        verifyLineMatchesT("normal 48 pt")
        let normalLineWidth = c.readingLineView.frame.width
        c.fontSlider.doubleValue = 24
        c.fontSizeChanged(c.fontSlider)
        c.renderPrompter(resetScroll: true)
        verifyLineMatchesT("normal 24 pt")
        c.fontSlider.doubleValue = 80
        c.fontSizeChanged(c.fontSlider)
        c.renderPrompter(resetScroll: true)
        verifyLineMatchesT("normal 80 pt")
        c.fontSlider.doubleValue = 48
        c.fontSizeChanged(c.fontSlider)
        c.renderPrompter(resetScroll: true)

        // Independent reading-line toggle.
        let lineButton = c.editorWindow.contentView?.viewWithTag(107) as? CoralButton
        check(lineButton?.title == "隐藏阅读线", "reading line toggle starts enabled and labelled 隐藏阅读线")
        lineButton?.performClick(nil)
        check(!c.isReadingLineVisible && c.readingLineView.isHidden && lineButton?.title == "显示阅读线", "reading line toggle hides guide independently")
        check(!c.isNarrowPresetActive, "toggling reading line does not change narrow preset")
        lineButton?.performClick(nil)
        check(c.isReadingLineVisible && !c.readingLineView.isHidden && lineButton?.title == "隐藏阅读线", "reading line toggle restores guide")

        // Narrow camera preset: save normal frame, place near top center of current screen.
        let normalFrame = NSRect(x: 160, y: 140, width: 900, height: 400)
        c.prompterWindow.setFrame(normalFrame, display: true)
        c.prompterWindow.contentView?.layoutSubtreeIfNeeded()
        c.renderPrompter(resetScroll: true)
        let narrowButton = c.editorWindow.contentView?.viewWithTag(106) as? CoralButton
        let visible = (c.prompterWindow.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let target = c.narrowPresetTargetFrame()
        narrowButton?.performClick(nil)
        c.prompterWindow.contentView?.layoutSubtreeIfNeeded()
        let narrowFrame = c.prompterWindow.frame
        check(abs(yNow()) < 0.01, "entering narrow preset keeps reading position at top")
        check(abs((c.sectionY(c.sectionStarts().first!) - yNow()) - c.readingLeadOffset()) < 1.5, "first section stays aligned with reading line after entering narrow preset")
        check(c.isNarrowPresetActive && narrowButton?.title == "退出窄窗", "narrow preset activates from console button")
        check(abs(narrowFrame.width - target.width) < 0.5 && abs(narrowFrame.height - target.height) < 0.5, "narrow preset uses compact 460x300 size")
        check(narrowFrame.width < normalFrame.width && narrowFrame.height < normalFrame.height, "narrow preset is smaller than normal window")
        check(abs(narrowFrame.maxY - (visible.maxY - 8)) < 1.0 && narrowFrame.maxY <= visible.maxY, "narrow preset sits just below top edge near camera")
        check(abs(narrowFrame.midX - visible.midX) < 1.0, "narrow preset is centered horizontally near camera")
        check(c.prompterWindow.isMovableByWindowBackground, "narrow preset still supports background drag")
        verifyLineMatchesT("narrow 48 pt")
        check(c.readingLineView.frame.width < normalLineWidth, "reading line follows narrower window width")

        // Different font size and short final section inside the narrow preset.
        c.fontSlider.doubleValue = 72
        c.fontSizeChanged(c.fontSlider)
        c.renderPrompter(resetScroll: true)
        verifyLineMatchesT("narrow 72 pt")
        c.editorTextView.string = String(repeating: "窄窗前段内容。", count: 60) + "\n\n短末段。"
        c.renderPrompter(resetScroll: true)
        let narrowShortStarts = c.sectionStarts()
        let narrowLastY = c.sectionY(narrowShortStarts.last!)
        let narrowLead = c.readingLeadOffset()
        c.programmaticScroll(to: c.maxScrollY())
        c.retakeSection()
        check(abs((narrowLastY - yNow()) - narrowLead) < 1 && abs(lineLeadDistance() - narrowLead) < 1.5, "narrow short final section aligns with reading line (offset=\(Int(narrowLastY - yNow())) lead=\(Int(narrowLead)) line=\(Int(lineLeadDistance())) max=\(Int(c.maxScrollY())) lastY=\(Int(narrowLastY)))")

        // Playing T inside narrow preset keeps playback; Space still pauses; R resets.
        c.fontSlider.doubleValue = 48
        c.fontSizeChanged(c.fontSlider)
        c.editorTextView.string = script
        c.renderPrompter(resetScroll: true)
        c.setPlaying(true)
        c.retakeSection()
        check(c.isPlaying, "T in narrow preset keeps playback")
        c.prompterTextView.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                          windowNumber: c.prompterWindow.windowNumber, context: nil,
                                                          characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)!)
        check(!c.isPlaying, "Space in narrow preset still pauses")
        c.prompterTextView.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                          windowNumber: c.prompterWindow.windowNumber, context: nil,
                                                          characters: "r", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15)!)
        check(!c.isPlaying && yNow() < 0.01, "R in narrow preset still resets and pauses")

        // Simulate a drag while active, then exit: original size and position return.
        let movedNarrowFrame = NSRect(x: narrowFrame.minX + 73, y: narrowFrame.minY - 41, width: narrowFrame.width, height: narrowFrame.height)
        c.prompterWindow.setFrame(movedNarrowFrame, display: true)
        check(abs(c.prompterWindow.frame.minX - movedNarrowFrame.minX) < 0.5, "narrow preset window can be dragged away from camera position")
        narrowButton?.performClick(nil)
        c.prompterWindow.contentView?.layoutSubtreeIfNeeded()
        check(!c.isNarrowPresetActive && narrowButton?.title == "镜头下窄窗", "narrow preset exits from console button")
        check(abs(c.prompterWindow.frame.minX - normalFrame.minX) < 0.5 && abs(c.prompterWindow.frame.minY - normalFrame.minY) < 0.5, "exiting narrow preset restores original position")
        check(abs(c.prompterWindow.frame.width - normalFrame.width) < 0.5 && abs(c.prompterWindow.frame.height - normalFrame.height) < 0.5, "exiting narrow preset restores original size")
        check(c.isReadingLineVisible && !c.readingLineView.isHidden, "reading line remains independent after exiting narrow preset")

        c.setPlaying(false)
        c.editorTextView.string = " \n\n"
        c.renderPrompter(resetScroll: true)
        c.retakeSection()
        check(c.sectionStarts().isEmpty && !c.isPlaying, "empty script retake is harmless")

        // MARK: Script library
        let fm = FileManager.default
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("teleprompter-selftest-\(UUID().uuidString)", isDirectory: true)
        let libraryURL = tempDir.appendingPathComponent("library.json")
        let suiteName = "local.mac-teleprompter.selftest.\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        testDefaults.removePersistentDomain(forName: suiteName)
        defer {
            try? fm.removeItem(at: tempDir)
            testDefaults.removePersistentDomain(forName: suiteName)
        }

        let legacyBody = "旧稿第一段。\n\n旧稿第二段。"
        testDefaults.set(legacyBody, forKey: "script")
        testDefaults.set(0.7, forKey: "opacity")
        testDefaults.set(72.0, forKey: "fontSize")
        testDefaults.set(120.0, forKey: "speed")
        testDefaults.set(false, forKey: "showReadingLine")

        let lib = AppController(loadSettings: true, storageURL: libraryURL, defaults: testDefaults)
        lib.buildUI()
        check(lib.scripts.count == 1 && lib.currentScript?.body == legacyBody,
              "v1.2 single script migrates into first library document without losing content")
        check(lib.currentScript?.title == "稿件 1", "migrated script gets the default first title")
        check(abs(lib.opacity - 0.7) < 0.001 && abs(lib.fontSize - 72) < 0.001
              && abs(lib.speed - 120) < 0.001 && !lib.isReadingLineVisible,
              "v1.2 reading parameters migrate with the script")
        check(lib.editorTextView.string == legacyBody && lib.prompterTextView.string == legacyBody,
              "migrated script appears in both editor and prompter")
        check(fm.fileExists(atPath: libraryURL.path), "migrated library is written to local JSON immediately")

        let firstID = lib.currentScriptID
        let picker = lib.editorWindow.contentView?.viewWithTag(108) as? ScriptPickerButton
        let newButton = lib.editorWindow.contentView?.viewWithTag(109) as? CoralButton
        let renameButton = lib.editorWindow.contentView?.viewWithTag(110) as? CoralButton
        let deleteButton = lib.editorWindow.contentView?.viewWithTag(111) as? CoralButton
        let libLineButton = lib.editorWindow.contentView?.viewWithTag(107) as? CoralButton
        check(picker?.title == "稿件 1" && newButton?.title == "新建"
              && renameButton?.title == "重命名" && deleteButton?.title == "删除",
              "console exposes library picker without redundant prefix, new, rename and delete controls")
        check(lib.editorWindow.contentView!.bounds.contains(picker!.frame)
              && picker!.frame.minY < lib.editorWindow.contentView!.bounds.height / 2,
              "library row stays inside the console above the script editor")

        testDefaults.set("不应再次迁移", forKey: "script")
        let existingLibrary = AppController(loadSettings: true, storageURL: libraryURL, defaults: testDefaults)
        check(existingLibrary.scripts.count == 1 && existingLibrary.currentScript?.body == legacyBody,
              "existing JSON library wins over legacy defaults on next launch")

        lib.openScriptDropdown()
        check(lib.isScriptDropdownOpen && lib.scriptDropdown?.rows.count == 1
              && lib.scriptDropdown?.rows.first?.isCurrent == true,
              "custom dropdown opens from the picker and marks the current script")
        lib.scriptDropdown?.handleKeyCode(53)
        check(!lib.isScriptDropdownOpen, "Escape closes the dropdown without switching")
        lib.newScript()
        check(lib.scripts.count == 2 && lib.currentScript?.title == "稿件 2" && lib.currentScript?.body == "",
              "new creates a blank second script and selects it")
        check(picker?.title == "稿件 2", "library button updates to the newly selected script")
        check(abs(lib.fontSize - 72) < 0.001 && !lib.isReadingLineVisible,
              "new script inherits current reading parameters")
        lib.openScriptDropdown()
        check(lib.scriptDropdown?.rows.count == 2 && lib.scriptDropdown?.rows.filter({ $0.isCurrent }).count == 1
              && lib.scriptDropdown?.activeIndex == 1,
              "dropdown lists scripts, marks the current one and highlights it")
        lib.scriptDropdown?.handleKeyCode(126)
        check(lib.scriptDropdown?.activeIndex == 0, "up arrow moves the dropdown highlight")
        lib.scriptDropdown?.handleKeyCode(36)
        check(!lib.isScriptDropdownOpen && lib.currentScriptID == firstID,
              "Enter in the dropdown switches to a script via the custom picker")

        let secondID = lib.scripts.first(where: { $0.title == "稿件 2" })!.id
        _ = lib.switchToScript(id: secondID)
        let secondBody = "第二篇稿件的正文。\n\n第二段。"
        lib.editorTextView.string = secondBody
        lib.textDidChange(Notification(name: NSText.didChangeNotification, object: lib.editorTextView))
        check(lib.prompterTextView.string == secondBody && lib.currentScript?.body == secondBody,
              "editing updates current script and prompter live")
        lib.opacitySlider.doubleValue = 0.6
        lib.opacityChanged(lib.opacitySlider)
        lib.fontSlider.doubleValue = 80
        lib.fontSizeChanged(lib.fontSlider)
        lib.speedSlider.doubleValue = 90
        lib.speedChanged(lib.speedSlider)
        lib.toggleReadingLine()
        check(lib.isReadingLineVisible && lib.currentScript?.showReadingLine == true,
              "reading line toggle is saved in the current script")

        let switched = lib.switchToScript(id: firstID)
        check(switched && lib.currentScriptID == firstID, "switching selects the chosen script")
        check(lib.currentScript?.body == legacyBody && lib.editorTextView.string == legacyBody
              && lib.prompterTextView.string == legacyBody,
              "switching restores that script's body in editor and prompter")
        check(abs(lib.opacity - 0.7) < 0.001 && abs(lib.fontSize - 72) < 0.001
              && abs(lib.speed - 120) < 0.001 && !lib.isReadingLineVisible,
              "switching restores that script's reading parameters")
        check(abs(lib.opacitySlider.doubleValue - 0.7) < 0.001
              && abs(lib.fontSlider.doubleValue - 72) < 0.5
              && abs(lib.speedSlider.doubleValue - 120) < 0.5
              && libLineButton?.title == "显示阅读线",
              "controls reflect the switched script's saved parameters")
        check(picker?.title.contains("稿件 1") == true, "library button reflects the switched script")

        let editedFirstBody = "旧稿第一段（切换前自动保存）。\n\n旧稿第二段。"
        lib.editorTextView.string = editedFirstBody
        lib.switchToScript(id: secondID)
        let savedFirst = lib.scripts.first(where: { $0.id == firstID })
        check(savedFirst?.body == editedFirstBody,
              "switching auto-saves the current script before leaving it")
        check(lib.currentScriptID == secondID && lib.currentScript?.body == secondBody
              && lib.editorTextView.string == secondBody,
              "returning to another script restores its saved body")
        check(abs(lib.opacity - 0.6) < 0.001 && abs(lib.fontSize - 80) < 0.001
              && abs(lib.speed - 90) < 0.001 && lib.isReadingLineVisible,
              "returning to another script restores its own parameters")

        lib.enterNarrowPreset()
        let libNarrowFrame = lib.prompterWindow.frame
        lib.switchToScript(id: firstID)
        check(lib.isNarrowPresetActive && lib.prompterWindow.frame.equalTo(libNarrowFrame),
              "switching scripts keeps the global narrow window placement")
        lib.exitNarrowPreset()

        lib.newScript()
        let thirdID = lib.currentScriptID
        check(lib.scripts.count == 3 && lib.currentScript?.title == "稿件 3" && lib.currentScript?.body == "",
              "a third script is appended with a fresh default title")

        lib.switchToScript(id: secondID)
        let deleteAlert = lib.makeDeleteConfirmationAlert()
        check(deleteAlert.buttons.count == 2 && deleteAlert.buttons[0].title == "取消"
              && deleteAlert.buttons[1].title == "删除" && deleteAlert.buttons[1].hasDestructiveAction,
              "delete asks for confirmation with cancel as the safe default")
        lib.performDeleteCurrentScript()
        check(lib.scripts.count == 2 && lib.currentScriptID == thirdID && lib.currentScript?.title == "稿件 3",
              "deleting a middle script falls back to its next neighbour")
        lib.performDeleteCurrentScript()
        check(lib.scripts.count == 1 && lib.currentScriptID == firstID && lib.currentScript?.body == editedFirstBody,
              "deleting the last-position script falls back to its previous neighbour")

        lib.renameCurrentScript(to: "  口播主稿  ")
        check(lib.currentScript?.title == "口播主稿" && picker?.title.contains("口播主稿") == true,
              "rename trims and updates the script title and library button")
        lib.renameCurrentScript(to: "   ")
        check(lib.currentScript?.title == "未命名稿件", "empty rename falls back to 未命名稿件")
        lib.renameCurrentScript(to: "口播主稿")

        lib.performDeleteCurrentScript()
        check(lib.scripts.count == 1 && lib.currentScript?.title == "未命名稿件"
              && lib.currentScript?.body == "" && lib.editorTextView.string == "",
              "deleting the only remaining script creates a blank fallback document")
        check(abs(lib.opacity - 0.7) < 0.001 && abs(lib.fontSize - 72) < 0.001
              && abs(lib.speed - 120) < 0.001 && !lib.isReadingLineVisible,
              "blank fallback keeps the deleted script's reading parameters")

        lib.renameCurrentScript(to: "终稿 A")
        let finalABody = "终稿甲正文。\n\n段落二。"
        lib.editorTextView.string = finalABody
        lib.textDidChange(Notification(name: NSText.didChangeNotification, object: lib.editorTextView))
        lib.opacitySlider.doubleValue = 0.55
        lib.opacityChanged(lib.opacitySlider)
        lib.fontSlider.doubleValue = 66
        lib.fontSizeChanged(lib.fontSlider)
        lib.speedSlider.doubleValue = 75
        lib.speedChanged(lib.speedSlider)
        lib.toggleReadingLine()
        let finalAID = lib.currentScriptID

        lib.newScript()
        lib.renameCurrentScript(to: "终稿 B")
        let finalBBody = "终稿乙正文。"
        lib.editorTextView.string = finalBBody
        lib.textDidChange(Notification(name: NSText.didChangeNotification, object: lib.editorTextView))
        lib.opacitySlider.doubleValue = 0.9
        lib.opacityChanged(lib.opacitySlider)
        lib.fontSlider.doubleValue = 44
        lib.fontSizeChanged(lib.fontSlider)
        lib.speedSlider.doubleValue = 140
        lib.speedChanged(lib.speedSlider)
        lib.toggleReadingLine()
        let finalBID = lib.currentScriptID
        check(lib.scripts.count == 2 && lib.scripts.map({ $0.title }) == ["终稿 A", "终稿 B"],
              "final trial library holds two independently named scripts")

        if let data = try? Data(contentsOf: libraryURL),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let items = object["scripts"] as? [[String: Any]] {
            let titles = items.compactMap({ $0["title"] as? String })
            check((object["version"] as? Int) == 1 && (object["selectedID"] as? String) == finalBID
                  && items.count == 2 && titles == ["终稿 A", "终稿 B"],
                  "local JSON library stores version, selected id and both scripts")
        } else {
            check(false, "local JSON library is readable by JSONSerialization")
        }

        let reloaded = AppController(loadSettings: true, storageURL: libraryURL, defaults: testDefaults)
        reloaded.buildUI()
        check(reloaded.scripts.count == 2 && reloaded.scripts.map({ $0.title }) == ["终稿 A", "终稿 B"]
              && reloaded.currentScriptID == finalBID,
              "refresh restores both scripts and the selected script")
        check(reloaded.editorTextView.string == finalBBody && reloaded.prompterTextView.string == finalBBody
              && reloaded.currentScript?.body == finalBBody,
              "refresh restores the selected script body in editor and prompter")
        check(abs(reloaded.opacity - 0.9) < 0.001 && abs(reloaded.fontSize - 44) < 0.001
              && abs(reloaded.speed - 140) < 0.001 && !reloaded.isReadingLineVisible
              && abs(reloaded.opacitySlider.doubleValue - 0.9) < 0.001,
              "refresh restores the selected script's reading parameters and controls")
        let reloadedPicker = reloaded.editorWindow.contentView?.viewWithTag(108) as? ScriptPickerButton
        check(reloadedPicker?.title.contains("终稿 B") == true, "refreshed console labels the selected script")
        reloaded.switchToScript(id: finalAID)
        check(reloaded.currentScript?.body == finalABody && reloaded.editorTextView.string == finalABody
              && abs(reloaded.opacity - 0.55) < 0.001 && abs(reloaded.fontSize - 66) < 0.001
              && abs(reloaded.speed - 75) < 0.001 && reloaded.isReadingLineVisible,
              "refresh keeps each script's independent reading parameters")
        reloaded.switchToScript(id: finalBID)

        testDefaults.set("", forKey: "script")
        let emptyLibraryURL = tempDir.appendingPathComponent("empty-library.json")
        let emptyLib = AppController(loadSettings: true, storageURL: emptyLibraryURL, defaults: testDefaults)
        check(emptyLib.scripts.count == 1 && emptyLib.currentScript?.body == "",
              "empty v1.2 script migrates as an empty first document instead of being replaced")

        // MARK: Document import
        let importDir = tempDir.appendingPathComponent("imports", isDirectory: true)
        try? fm.createDirectory(at: importDir, withIntermediateDirectories: true)
        let importLibraryURL = tempDir.appendingPathComponent("import-library.json")
        let importController = AppController(loadSettings: true, storageURL: importLibraryURL, defaults: testDefaults)
        importController.buildUI()
        let existingBody = "原有稿件正文。\n\n原有第二段。"
        importController.editorTextView.string = existingBody
        importController.textDidChange(Notification(name: NSText.didChangeNotification, object: importController.editorTextView))
        let existingID = importController.currentScriptID
        let importButton = importController.editorWindow.contentView?.viewWithTag(112) as? CoralButton
        check(importButton?.title == "导入文档…", "console exposes the import document button")
        importController.editorWindow.contentView?.layoutSubtreeIfNeeded()
        if let importButton, let rootView = importController.editorWindow.contentView {
            check(importButton.frame.width >= 60 && importButton.frame.maxX <= rootView.bounds.maxX,
                  "import document button is fully inside the console bounds")
        } else {
            check(false, "import document button exists in console")
        }
        func importFile(_ name: String, _ data: Data) -> URL {
            let url = importDir.appendingPathComponent(name)
            try? data.write(to: url)
            return url
        }

        let utf8Body = "导入第一段第一行\r\n导入第一段第二行\r\n\r\n第二段\r\n\r\n\r\n第三段\r\n"
        let utf8Expected = "导入第一段第一行\n导入第一段第二行\n\n第二段\n\n\n第三段\n"
        let firstURL = importFile("周报草稿.txt", Data(utf8Body.utf8))
        let firstImport = try? importController.importDocument(from: firstURL)
        check(firstImport != nil && importController.scripts.count == 2
              && importController.currentScriptID == firstImport?.id,
              "importing a text document appends a new script and selects it")
        check(importController.currentScript?.title == "周报草稿",
              "imported script title comes from the file name without extension")
        check(importController.currentScript?.body == utf8Expected
              && importController.editorTextView.string == utf8Expected
              && importController.prompterTextView.string == utf8Expected,
              "imported text preserves paragraphs and blank lines and syncs to prompter")
        check(importController.scripts.first?.id == existingID && importController.scripts.first?.body == existingBody,
              "importing does not overwrite the existing script")

        let duplicateImport = try? importController.importDocument(from: firstURL)
        check(duplicateImport != nil && importController.currentScript?.title == "周报草稿 2"
              && importController.scripts.count == 3,
              "duplicate file name gets a numeric suffix instead of overwriting")

        let mdText = "标题\n\n- 第一项\n- 第二项\n"
        var mdData = Data([0xEF, 0xBB, 0xBF])
        mdData.append(Data(mdText.utf8))
        let mdImport = try? importController.importDocument(from: importFile("提纲.md", mdData))
        check(mdImport?.title == "提纲" && importController.currentScript?.body == mdText,
              "UTF-8 BOM markdown import strips BOM and keeps markdown lines")

        let utf16LEText = "双字节第一段\n\n双字节第二段"
        var utf16LEData = Data([0xFF, 0xFE])
        utf16LEData.append(utf16LEText.data(using: .utf16LittleEndian)!)
        let utf16LEImport = try? importController.importDocument(from: importFile("utf16le.txt", utf16LEData))
        check(utf16LEImport?.title == "utf16le" && importController.currentScript?.body == utf16LEText,
              "UTF-16 LE with BOM imports without losing Chinese text")

        let utf16BEText = "大端第一段\n\n大端第二段"
        var utf16BEData = Data([0xFE, 0xFF])
        utf16BEData.append(utf16BEText.data(using: .utf16BigEndian)!)
        let utf16BEImport = try? importController.importDocument(from: importFile("utf16be.txt", utf16BEData))
        check(utf16BEImport?.title == "utf16be" && importController.currentScript?.body == utf16BEText,
              "UTF-16 BE with BOM imports without losing Chinese text")

        let noBomText = "无BOM第一段\n\n无BOM第二段"
        let noBomImport = try? importController.importDocument(
            from: importFile("utf16nobom.txt", noBomText.data(using: .utf16LittleEndian)!))
        check(noBomImport != nil && importController.currentScript?.body == noBomText,
              "UTF-16 LE without BOM is detected and decoded")

        let gbText = "国标第一段\n\n国标第二段"
        let gbImport = try? importController.importDocument(
            from: importFile("国标编码.txt", gbText.data(using: DocumentImporter.gb18030Encoding)!))
        check(gbImport?.title == "国标编码" && importController.currentScript?.body == gbText,
              "GBK/GB18030 encoded Chinese text imports correctly")

        let rtfText = "富文本第一段\n\n富文本第二段"
        if let rtfData = try? NSAttributedString(string: rtfText).data(
            from: NSRange(location: 0, length: (rtfText as NSString).length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            let rtfImport = try? importController.importDocument(from: importFile("富文本.rtf", rtfData))
            check(rtfImport?.title == "富文本" && importController.currentScript?.body == rtfText,
                  "RTF document imports through the system reader with blank lines intact")
        } else {
            check(false, "RTF fixture can be generated by the system reader")
        }

        let docxText = "Word第一段\n\nWord第二段"
        if let docxData = try? NSAttributedString(string: docxText).data(
            from: NSRange(location: 0, length: (docxText as NSString).length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML]) {
            let docxImport = try? importController.importDocument(from: importFile("文档示例.docx", docxData))
            check(docxImport?.title == "文档示例" && importController.currentScript?.body == docxText,
                  "DOCX document imports through the system reader with blank lines intact")
        } else {
            check(false, "DOCX fixture can be generated by the system reader")
        }

        let failedCount = importController.scripts.count
        let failedID = importController.currentScriptID
        let failedBody = importController.currentScript?.body ?? ""
        func expectImportFailure(_ url: URL, contains messagePart: String, maxBytes: Int = DocumentImporter.maxBytes, _ name: String) {
            let countBefore = importController.scripts.count
            let idBefore = importController.currentScriptID
            let bodyBefore = importController.currentScript?.body
            do {
                _ = try importController.importDocument(from: url, maxBytes: maxBytes)
                check(false, name)
            } catch {
                let message = error.localizedDescription
                check(message.contains(messagePart) && importController.scripts.count == countBefore
                      && importController.currentScriptID == idBefore
                      && importController.currentScript?.body == bodyBefore
                      && importController.editorTextView.string == (bodyBefore ?? "") && importController.prompterTextView.string == (bodyBefore ?? ""),
                      name)
            }
        }
        expectImportFailure(importFile("报告.pdf", Data("%PDF-1.4".utf8)), contains: "不支持",
                            "unsupported file format is rejected without changing the library")
        expectImportFailure(importFile("空文件.txt", Data()), contains: "为空",
                            "empty text file is rejected without leaving an empty script")
        expectImportFailure(importFile("超限.txt", Data(repeating: 0x41, count: 200)), contains: "过大", maxBytes: 50,
                            "oversized text file is rejected without changing the current script")
        expectImportFailure(importFile("乱码.txt", Data([0xFF, 0xFF, 0xFF])), contains: "编码",
                            "undecodable text bytes are reported clearly without library changes")
        expectImportFailure(importFile("损坏.docx", Data("not a docx".utf8)), contains: "无法解析",
                            "malformed DOCX is rejected with a clear message and no library changes")
        let folderURL = importDir.appendingPathComponent("文件夹.txt", isDirectory: true)
        try? fm.createDirectory(at: folderURL, withIntermediateDirectories: true)
        expectImportFailure(folderURL, contains: "不是普通文件",
                            "file-read failure on a directory path leaves current script untouched")
        check(importController.scripts.count == failedCount && importController.currentScriptID == failedID
              && importController.currentScript?.body == failedBody,
              "all failed imports leave the selected script, editor and prompter unchanged")

        let importReloaded = AppController(loadSettings: true, storageURL: importLibraryURL, defaults: testDefaults)
        importReloaded.buildUI()
        check(importReloaded.scripts.count == importController.scripts.count
              && importReloaded.currentScriptID == importController.currentScriptID
              && importReloaded.currentScript?.body == docxText
              && importReloaded.editorTextView.string == docxText,
              "refresh keeps all imported scripts and the selected document")
        if let data = try? Data(contentsOf: importLibraryURL),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let items = object["scripts"] as? [[String: Any]] {
            let titles = items.compactMap({ $0["title"] as? String })
            check(titles.contains("周报草稿") && titles.contains("周报草稿 2") && titles.contains("文档示例")
                  && (object["selectedID"] as? String) == importController.currentScriptID,
                  "imported titles and selected id are persisted in the local JSON library")
        } else {
            check(false, "imported library JSON is readable")
        }


        // MARK: v1.5 controls, footer, rename modal and update check
        let ui = AppController(loadSettings: false)
        ui.buildUI()
        ui.buildMenu()
        ui.layoutControls()
        ui.editorWindow.contentView?.layoutSubtreeIfNeeded()
        guard let uiRoot = ui.editorWindow.contentView else { fatalError("missing console root") }
        let uiPicker = uiRoot.viewWithTag(108) as? ScriptPickerButton
        let uiNew = uiRoot.viewWithTag(109) as? CoralButton
        let uiRename = uiRoot.viewWithTag(110) as? CoralButton
        let uiDelete = uiRoot.viewWithTag(111) as? CoralButton
        let uiImport = uiRoot.viewWithTag(112) as? CoralButton
        let uiMore = uiRoot.viewWithTag(115) as? CoralButton
        let uiRetake = uiRoot.viewWithTag(105) as? CoralButton

        // Picker keeps the clean title while drawing a separate dropdown indicator.
        let uiPickerTitle = (uiPicker as NSButton?)?.title ?? ""
        check(uiPickerTitle == "稿件 1" && !uiPickerTitle.contains("稿件：")
              && ScriptPickerButton.indicatorGlyph == "▾",
              "picker button shows only the script title and draws an independent dropdown indicator")
        check(uiRename?.isHidden == false && uiDelete?.isHidden == false && uiMore?.isHidden == true
              && uiNew?.isHidden == false && uiImport?.isHidden == false,
              "default width shows new, rename, delete and import and hides the overflow menu")
        let defaultTop = [uiPicker, uiNew, uiRename, uiDelete, uiImport].compactMap { $0 }.filter { !$0.isHidden }
        let sortedTop = defaultTop.sorted { $0.frame.minX < $1.frame.minX }
        var topRowOK = sortedTop.count == 5 && sortedTop.allSatisfy { $0.frame.minY == 62 && $0.frame.maxX <= uiRoot.bounds.maxX }
        for i in 1..<sortedTop.count where sortedTop[i - 1].frame.maxX > sortedTop[i].frame.minX { topRowOK = false }
        check(topRowOK && (uiPicker?.frame.width ?? 0) <= AppController.pickerMaxWidth
              && (uiPicker?.frame.width ?? 0) >= 140,
              "default top row keeps picker, new, rename, delete and import on one row without overlap")
        check(uiImport?.title == "导入文档…"
              && uiImport?.frame.minY == uiPicker?.frame.minY
              && uiImport?.frame.midY == uiPicker?.frame.midY,
              "import document button shares the library row rather than occupying the section heading row")
        check(abs((uiImport?.frame.midY ?? 0) - ui.sectionLabel.frame.midY) > 10,
              "import document button is no longer on the script section heading line")

        // More menu rows on a narrow window; import stays visible.
        ui.editorWindow.setContentSize(NSSize(width: 430, height: 680))
        ui.layoutControls()
        uiRoot.layoutSubtreeIfNeeded()
        let narrowTop = [uiPicker, uiNew, uiMore, uiImport].compactMap { $0 }.filter { !$0.isHidden }
        var narrowRowOK = narrowTop.count == 4 && narrowTop.allSatisfy {
            $0.frame.minY == 62 && $0.frame.minX >= 0 && $0.frame.maxX <= uiRoot.bounds.maxX + 0.5
        }
        let narrowSorted = narrowTop.sorted { $0.frame.minX < $1.frame.minX }
        for i in 1..<narrowSorted.count where narrowSorted[i - 1].frame.maxX > narrowSorted[i].frame.minX { narrowRowOK = false }
        let narrowOK = (uiRoot.bounds.width <= 430.5)
            && uiRename?.isHidden == true && uiDelete?.isHidden == true && uiMore?.isHidden == false
            && uiImport?.isHidden == false && narrowRowOK
            && uiMore?.title == "更多 ▾" && (uiMore?.frame.width ?? 0) >= 64
        check(narrowOK, "narrow window collapses only rename/delete into More and keeps picker, new and import on the row")
        let moreMenu = ui.makeMoreScriptsMenu()
        check(moreMenu.items.map(\.title) == ["重命名…", "删除…"]
              && moreMenu.items.allSatisfy { $0.target === ui && $0.action != nil && $0.isEnabled },
              "More menu contains enabled Rename and Delete actions wired to the controller")
        ui.editorWindow.setContentSize(NSSize(width: 500, height: 680))
        ui.layoutControls()
        uiRoot.layoutSubtreeIfNeeded()

        // Modal rename: pre-filled title, inline validation, styled buttons, no system sheet.
        ui.requestRenameCurrentScript()
        guard let renameOverlay = ui.renameOverlay else { fatalError("rename overlay missing") }
        check(ui.editorWindow.attachedSheet == nil && renameOverlay.superview === uiRoot
              && renameOverlay.frame.equalTo(uiRoot.bounds),
              "rename opens as an in-window overlay rather than an NSAlert sheet")
        check(renameOverlay.titleLabel.stringValue == "重命名稿件"
              && renameOverlay.primaryButton.title == "重命名" && renameOverlay.primaryButton.style == .primary
              && renameOverlay.secondaryButton.title == "取消" && renameOverlay.secondaryButton.style == .secondary,
              "rename dialog uses the themed card, coral primary and muted cancel buttons")
        check(renameOverlay.textField.stringValue == "稿件 1",
              "rename field is pre-filled with the current script title")
        renameOverlay.textField.stringValue = "   "
        renameOverlay.attemptConfirm()
        check(renameOverlay.errorLabel.stringValue.contains("不能为空") && !renameOverlay.errorLabel.isHidden
              && ui.renameOverlay != nil && ui.currentScript?.title == "稿件 1",
              "empty rename shows an inline error and keeps the dialog open with no change")
        renameOverlay.textField.stringValue = "第一篇"
        renameOverlay.attemptConfirm()
        check(ui.renameOverlay == nil && ui.currentScript?.title == "第一篇" && uiPicker?.title == "第一篇",
              "valid rename commits, closes the overlay and updates the picker")
        ui.newScript()
        ui.renameCurrentScript(to: "第二篇")
        ui.requestRenameCurrentScript()
        guard let duplicateOverlay = ui.renameOverlay else { fatalError("duplicate rename overlay missing") }
        duplicateOverlay.textField.stringValue = "第一篇"
        duplicateOverlay.attemptConfirm()
        check(duplicateOverlay.errorLabel.stringValue.contains("同名") && ui.renameOverlay != nil
              && ui.currentScript?.title == "第二篇" && ui.scripts.first?.title == "第一篇",
              "duplicate rename is flagged inline without changing either script")
        duplicateOverlay.textField.stringValue = "第二篇终稿"
        duplicateOverlay.attemptConfirm()
        check(ui.renameOverlay == nil && ui.currentScript?.title == "第二篇终稿",
              "rename succeeds after correcting a duplicate name")
        ui.requestRenameCurrentScript()
        guard let cancelOverlay = ui.renameOverlay else { fatalError("cancel rename overlay missing") }
        cancelOverlay.textField.stringValue = "不应保存"
        cancelOverlay.cancel()
        check(ui.renameOverlay == nil && ui.currentScript?.title == "第二篇终稿",
              "cancel closes the rename dialog without changing the title")
        check(ui.scriptDropdown == nil && ui.isScriptDropdownOpen == false,
              "rename keeps any previous dropdown closed")

        // Dropdown with nine scripts scrolls, keeps the active row visible and closes on Escape.
        for index in 3...9 {
            ui.newScript()
            ui.renameCurrentScript(to: "稿件 \(index)")
        }
        ui.openScriptDropdown()
        guard let nineDropdown = ui.scriptDropdown else { fatalError("nine-script dropdown missing") }
        nineDropdown.layoutSubtreeIfNeeded()
        let clipHeight = nineDropdown.scrollView.contentSize.height
        check(nineDropdown.rows.count == 9 && nineDropdown.preferredHeight() <= 214.5
              && nineDropdown.frame.height <= 214.5 && nineDropdown.frame.maxY <= uiRoot.bounds.maxY + 0.5,
              "dropdown with nine scripts caps its height to six visible rows and stays inside the window")
        check(nineDropdown.scrollView.hasVerticalScroller
              && nineDropdown.documentView.frame.height > clipHeight + 1
              && nineDropdown.activeIndex == 8 && nineDropdown.rows[8].isActive,
              "long dropdown is scrollable with the active script highlighted")
        let dropdownOriginY = nineDropdown.scrollView.contentView.bounds.origin.y
        check(dropdownOriginY > 0, "long dropdown scrolls to reveal the highlighted current script")
        nineDropdown.handleKeyCode(126)
        check(nineDropdown.activeIndex == 7 && nineDropdown.rows[7].isActive,
              "up arrow moves highlight one row in a long dropdown")
        nineDropdown.handleKeyCode(53)
        check(ui.scriptDropdown == nil && !ui.isScriptDropdownOpen,
              "Escape closes a long dropdown without switching")

        // Footer: no-whitespace character count, blank-line section count, short shortcut hint.
        ui.editorTextView.string = "   \n\n"
        ui.textDidChange(Notification(name: NSText.didChangeNotification, object: ui.editorTextView))
        check(ui.statusLabel.stringValue == "字数 0 · 段数 0",
              "footer counts zero characters and zero sections for whitespace-only text")
        ui.editorTextView.string = "第一段\n\n第二段"
        ui.textDidChange(Notification(name: NSText.didChangeNotification, object: ui.editorTextView))
        check(ui.statusLabel.stringValue == "字数 6 · 段数 2",
              "footer chars exclude whitespace and blank lines delimit sections")
        ui.editorTextView.string = "第一段\n\n"
        ui.textDidChange(Notification(name: NSText.didChangeNotification, object: ui.editorTextView))
        check(ui.statusLabel.stringValue == "字数 3 · 段数 1",
              "footer ignores trailing blank lines after the last section")
        check(ui.hintLabel.stringValue == "Space 开始/暂停（编辑区除外） · T 重录 · R 顶部 · 拖动提词窗可移动",
              "footer shows the concise shortcut hint including the editor exception")
        uiRoot.layoutSubtreeIfNeeded()
        let hintBelowStatus = ui.hintLabel.frame.minY >= ui.statusLabel.frame.maxY
        let statusBelowActions = ui.statusLabel.frame.minY >= (uiRetake?.frame.maxY ?? 0)
        let footerNoOverlap = ui.statusLabel.frame.maxX <= ui.signatureButton.frame.minX
            && ui.hintLabel.frame.maxX <= ui.signatureButton.frame.minX
            && ui.signatureButton.frame.maxX <= uiRoot.bounds.maxX
        check(hintBelowStatus && statusBelowActions && footerNoOverlap,
              "footer status and shortcut hint sit left of signature without overlap and below action buttons")

        // Semantic versions: numeric components, prerelease ordering and invalid input.
        check(SemanticVersion("1.10.0")! > SemanticVersion("1.9.0")!,
              "semantic version compares 1.10.0 as newer than 1.9.0")
        check(SemanticVersion("v1.6.0")! == SemanticVersion("1.6.0")! && SemanticVersion("1.5")! == SemanticVersion("1.5.0")!,
              "semantic version accepts v prefix and normalizes missing patch")
        check(SemanticVersion("1.5.0")! > SemanticVersion("1.5.0-beta.2")!
              && SemanticVersion("1.5.0-beta.2")! > SemanticVersion("1.5.0-beta.1")!,
              "semantic version orders releases ahead of prereleases and prereleases numerically")
        check(SemanticVersion("not-a-version") == nil && SemanticVersion("1.x.0") == nil,
              "semantic version rejects malformed strings")

        func makeReleaseJSON(tag: String, html: String = "https://github.com/mazaoshe/mac-teleprompter/releases/tag/v1.6.0") -> Data {
            let object: [String: Any] = [
                "tag_name": tag,
                "html_url": html,
                "assets": [[
                    "name": "Teleprompter-macOS.zip",
                    "browser_download_url": "https://github.com/mazaoshe/mac-teleprompter/releases/download/v1.6.0/Teleprompter-macOS.zip"
                ]]
            ]
            return (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
        }
        let parsedRelease = try? UpdateChecker.parseRelease(data: makeReleaseJSON(tag: "v1.6.0"))
        check(parsedRelease?.version.description == "1.6.0"
              && parsedRelease?.releaseURL.absoluteString.hasSuffix("/releases/tag/v1.6.0") == true
              && parsedRelease?.downloadURL?.lastPathComponent == "Teleprompter-macOS.zip",
              "GitHub release payload parses tag, release page and ZIP asset")
        let newerOutcome = try? UpdateChecker.evaluate(currentVersion: "1.5.0", release: parsedRelease!)
        check(newerOutcome == .updateAvailable(current: "1.5.0", latest: "1.6.0",
                                               releaseURL: parsedRelease!.releaseURL),
              "update evaluation reports a newer GitHub release with its page URL")
        let currentOutcome = try? UpdateChecker.evaluate(currentVersion: "1.6.0", release: parsedRelease!)
        check(currentOutcome == .upToDate(current: "1.6.0", latest: "1.6.0"),
              "update evaluation reports up to date when versions match")
        if let tenRelease = try? UpdateChecker.parseRelease(data: makeReleaseJSON(tag: "v1.10.0")),
           let olderCurrent = try? UpdateChecker.evaluate(currentVersion: "1.9.0", release: tenRelease) {
            check(olderCurrent == .updateAvailable(current: "1.9.0", latest: "1.10.0", releaseURL: tenRelease.releaseURL),
                  "update evaluation uses semantic ordering for 1.10.0 over 1.9.0")
        } else {
            check(false, "1.10.0 fixture parses for update evaluation")
        }
        check((try? UpdateChecker.parseRelease(data: Data("not json".utf8))) == nil
              && (try? UpdateChecker.parseRelease(data: Data("{}".utf8))) == nil,
              "malformed or versionless release payload is rejected")

        // Menu entry + injectable mock responses, no network.
        check(ui.checkUpdatesMenuItem?.title == "检查更新…" && ui.checkUpdatesMenuItem?.target === ui
              && ui.checkUpdatesMenuItem?.tag == 120
              && NSApp.mainMenu?.items.first?.submenu?.items.contains(where: { $0 === ui.checkUpdatesMenuItem }) == true,
              "app menu contains a Check for Updates item wired to the controller")
        var requestedURL: URL?
        var fetchCount = 0
        var pendingCompletion: ((Result<Data, UpdateCheckError>) -> Void)?
        ui.updateDataProvider = { url, completion in
            fetchCount += 1
            requestedURL = url
            pendingCompletion = completion
        }
        var openedURLs: [URL] = []
        ui.openURLAction = { openedURLs.append($0) }
        let uiPopover = ui.makeProfilePopover()
        let uiProfileButtons = (uiPopover.contentViewController?.view.subviews ?? []).compactMap { $0 as? PopoverActionButton }
        let uiProfileCheck = uiProfileButtons.first(where: { $0.title == "检查更新" })
        check(uiProfileCheck != nil && ui.profileCheckButton === uiProfileCheck,
              "profile popover Check for Updates button is wired to the shared update flow")
        check(ui.profileStatusLabel?.stringValue.contains("可手动检查") == true,
              "profile popover starts with a concise manual-check status")
        uiProfileCheck?.performClick(nil)
        check(fetchCount == 1 && ui.isCheckingForUpdates
              && ui.profileCheckButton?.title == "检查中…" && ui.profileCheckButton?.isEnabled == false
              && ui.profileStatusLabel?.stringValue.contains("正在检查") == true,
              "profile Check for Updates click uses the shared async check flow and shows checking state")
        ui.checkForUpdates(nil)
        check(fetchCount == 1 && requestedURL == UpdateChecker.latestReleaseURL
              && ui.isCheckingForUpdates && ui.checkUpdatesMenuItem?.isEnabled == false
              && ui.updateNoticeOverlay == nil,
              "check update starts one asynchronous request, disables the menu item and does not block on a prompt")
        ui.checkForUpdates(nil)
        check(fetchCount == 1, "repeated clicks while a request is in flight do not start another request")
        pendingCompletion?(.success(makeReleaseJSON(tag: "v1.7.0", html: "https://github.com/mazaoshe/mac-teleprompter/releases/tag/v1.7.0")))
        guard let updateOverlay = ui.updateNoticeOverlay else { fatalError("update overlay missing") }
        check(!ui.isCheckingForUpdates && ui.checkUpdatesMenuItem?.isEnabled == true
              && ui.checkUpdatesMenuItem?.title == "检查更新…"
              && ui.profileCheckButton?.title == "检查更新" && ui.profileCheckButton?.isEnabled == true
              && ui.profileStatusLabel?.stringValue == "有新版本 v1.7.0",
              "update response re-enables the menu item, clears checking state and updates profile status")
        let newerRelease = try? UpdateChecker.parseRelease(data: makeReleaseJSON(tag: "v1.7.0", html: "https://github.com/mazaoshe/mac-teleprompter/releases/tag/v1.7.0"))
        check(ui.lastUpdateOutcome == .updateAvailable(current: "1.6.1", latest: "1.7.0",
                                                       releaseURL: newerRelease!.releaseURL)
              && updateOverlay.titleLabel.stringValue == "发现新版本 1.7.0"
              && updateOverlay.messageLabel.stringValue.contains("1.7.0")
              && updateOverlay.primaryButton.title == "前往下载" && updateOverlay.secondaryButton?.title == "稍后",
              "available update shows latest version with Download and Later in the themed notice")
        check(ui.editorWindow.attachedSheet == nil && updateOverlay.superview === uiRoot,
              "update notice is an in-window themed overlay, not a system alert sheet")
        updateOverlay.primaryButton.performClick(nil)
        check(openedURLs == [newerRelease!.releaseURL] && ui.updateNoticeOverlay == nil,
              "Download action opens the matching Release page and dismisses the notice")

        ui.updateDataProvider = { _, completion in completion(.success(makeReleaseJSON(tag: "v1.7.0", html: "https://github.com/mazaoshe/mac-teleprompter/releases/tag/v1.7.0"))) }
        ui.checkForUpdates(nil)
        guard let laterOverlay = ui.updateNoticeOverlay else { fatalError("later update overlay missing") }
        laterOverlay.secondaryButton?.performClick(nil)
        check(openedURLs.count == 1 && ui.updateNoticeOverlay == nil,
              "Later dismisses the update notice without opening a browser")

        ui.updateDataProvider = { _, completion in completion(.success(makeReleaseJSON(tag: "v1.6.1"))) }
        ui.checkForUpdates(nil)
        guard let currentOverlay = ui.updateNoticeOverlay else { fatalError("up-to-date overlay missing") }
        check(ui.lastUpdateOutcome == .upToDate(current: "1.6.1", latest: "1.6.1")
              && currentOverlay.titleLabel.stringValue == "已是最新版本"
              && currentOverlay.messageLabel.stringValue.contains("1.6.1")
              && currentOverlay.primaryButton.title == "好" && currentOverlay.secondaryButton == nil,
              "up-to-date response shows a short latest-version notice with one acknowledgement")
        currentOverlay.primaryButton.performClick(nil)
        check(ui.updateNoticeOverlay == nil, "up-to-date notice closes from its acknowledgement button")

        ui.updateDataProvider = { _, completion in completion(.failure(.network)) }
        ui.checkForUpdates(nil)
        guard let networkOverlay = ui.updateNoticeOverlay else { fatalError("network failure overlay missing") }
        check(networkOverlay.titleLabel.stringValue == "无法检查更新"
              && networkOverlay.messageLabel.stringValue.contains("网络")
              && networkOverlay.primaryButton.title == "好" && networkOverlay.secondaryButton == nil,
              "network failure produces a short friendly notice without crashing")
        networkOverlay.primaryButton.performClick(nil)

        ui.updateDataProvider = { _, completion in completion(.failure(.http(500))) }
        ui.checkForUpdates(nil)
        check(ui.updateNoticeOverlay?.messageLabel.stringValue.contains("HTTP 500") == true,
              "server failure reports the HTTP status without blocking")
        ui.updateNoticeOverlay?.primaryButton.performClick(nil)

        ui.updateDataProvider = { _, completion in completion(.success(Data("broken".utf8))) }
        ui.checkForUpdates(nil)
        check(ui.updateNoticeOverlay?.messageLabel.stringValue.contains("格式异常") == true
              && ui.isCheckingForUpdates == false,
              "malformed update response produces a clear parse-error notice")
        ui.updateNoticeOverlay?.primaryButton.performClick(nil)

        // Automatic startup check: one async request per launch, visible banner only for a newer release.
        let autoNew = AppController(loadSettings: false)
        autoNew.buildUI()
        autoNew.layoutControls()
        autoNew.editorWindow.contentView?.layoutSubtreeIfNeeded()
        var autoFetches = 0
        var autoPending: ((Result<Data, UpdateCheckError>) -> Void)?
        autoNew.updateDataProvider = { _, completion in
            autoFetches += 1
            autoPending = completion
        }
        check(!autoNew.hasStartedAutomaticUpdateCheck && autoNew.updateBannerButton.isHidden,
              "console starts with no visible update banner and no automatic check yet")
        autoNew.startAutomaticUpdateCheck()
        autoNew.startAutomaticUpdateCheck()
        check(autoNew.hasStartedAutomaticUpdateCheck && autoFetches == 1 && autoNew.isCheckingForUpdates,
              "startup automatic update check runs once per launch and awaits the async response")
        check(autoNew.updateNoticeOverlay == nil && autoNew.updateBannerButton.isHidden,
              "automatic check does not block the UI or show a banner before a result arrives")
        autoPending?(.success(makeReleaseJSON(tag: "v1.7.0", html: "https://github.com/mazaoshe/mac-teleprompter/releases/tag/v1.7.0")))
        let autoRootBounds = autoNew.editorWindow.contentView?.bounds ?? .zero
        check(autoNew.updateNoticeOverlay == nil && !autoNew.isCheckingForUpdates,
              "automatic newer-release result does not pop a blocking overlay")
        check(!autoNew.updateBannerButton.isHidden
              && autoNew.updateBannerButton.title == "发现新版本 v1.7.0 · 查看"
              && autoNew.updateBannerButton.frame.width >= 150
              && autoNew.updateBannerButton.frame.maxX <= autoRootBounds.maxX
              && autoNew.updateBannerButton.frame.minY >= 0
              && autoNew.profileUpdateStatusText() == "有新版本 v1.7.0",
              "automatic newer-release result shows a clickable console banner and shared profile status")
        var autoOpened: [URL] = []
        autoNew.openURLAction = { autoOpened.append($0) }
        autoNew.updateBannerButton.performClick(nil)
        let autoExpectedURL = URL(string: "https://github.com/mazaoshe/mac-teleprompter/releases/tag/v1.7.0")!
        check(autoNew.updateNoticeOverlay?.titleLabel.stringValue == "发现新版本 1.7.0"
              && autoNew.updateNoticeOverlay?.primaryButton.title == "前往下载"
              && autoNew.updateNoticeOverlay?.secondaryButton?.title == "稍后",
              "clicking the update banner reuses the themed notice with Download and Later")
        autoNew.updateNoticeOverlay?.primaryButton.performClick(nil)
        check(autoOpened == [autoExpectedURL] && autoNew.updateNoticeOverlay == nil,
              "Download from the banner notice opens the release page")
        autoNew.updateDataProvider = { _, completion in completion(.success(makeReleaseJSON(tag: "v1.6.1"))) }
        autoNew.checkForUpdates(nil)
        check(autoNew.updateNoticeOverlay?.titleLabel.stringValue == "已是最新版本",
              "manual check after an automatic result still uses the themed notice")
        autoNew.updateNoticeOverlay?.primaryButton.performClick(nil)
        check(autoNew.updateBannerButton.isHidden
              && autoNew.lastUpdateOutcome == .upToDate(current: "1.6.1", latest: "1.6.1")
              && autoNew.profileUpdateStatusText() == "已是最新版本",
              "manual up-to-date result hides the shared banner and updates profile status")

        let autoLatest = AppController(loadSettings: false)
        autoLatest.buildUI()
        autoLatest.updateDataProvider = { _, completion in completion(.success(makeReleaseJSON(tag: "v1.6.1"))) }
        autoLatest.startAutomaticUpdateCheck()
        check(autoLatest.updateBannerButton.isHidden && autoLatest.updateNoticeOverlay == nil
              && !autoLatest.isCheckingForUpdates
              && autoLatest.profileUpdateStatusText() == "已是最新版本",
              "automatic check finding no newer version stays silent with no banner")

        let autoFail = AppController(loadSettings: false)
        autoFail.buildUI()
        autoFail.updateDataProvider = { _, completion in completion(.failure(.network)) }
        autoFail.startAutomaticUpdateCheck()
        check(autoFail.updateBannerButton.isHidden && autoFail.updateNoticeOverlay == nil
              && !autoFail.isCheckingForUpdates
              && autoFail.profileUpdateStatusText() == "检查失败，请稍后重试",
              "automatic check failure stays silent with no banner or error alert")

        print(failures.isEmpty ? "SELFTEST PASS" : "SELFTEST FAIL: \(failures.count) check(s)")
        return failures.isEmpty
    }
}

// MARK: - Entry point

let app = NSApplication.shared
var appController: AppController?
let isSelfTest = CommandLine.arguments.contains("--selftest")

func saveSnapshot(of view: NSView, to path: String) {
    view.layoutSubtreeIfNeeded()
    view.displayIfNeeded()
    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: rep)
    if let data = rep.representation(using: .png, properties: [:]) {
        try? data.write(to: URL(fileURLWithPath: path))
    }
}

if let idx = CommandLine.arguments.firstIndex(of: "--snapshot"), idx + 1 < CommandLine.arguments.count {
    app.setActivationPolicy(.prohibited)
    let controller = AppController(loadSettings: false)
    controller.buildUI()
    controller.editorWindow.contentView?.layoutSubtreeIfNeeded()
    controller.editorWindow.contentView?.subviews.forEach { $0.layoutSubtreeIfNeeded() }
    controller.editorWindow.contentView?.layout()
    saveSnapshot(of: controller.editorWindow.contentView!, to: CommandLine.arguments[idx + 1] + "-editor.png")
    saveSnapshot(of: controller.prompterWindow.contentView!, to: CommandLine.arguments[idx + 1] + "-prompter.png")
    exit(0)
}

if isSelfTest {
    app.setActivationPolicy(.prohibited)
    let controller = AppController(loadSettings: false)
    controller.buildUI()
    let ok = SelfTest.run(controller)
    exit(ok ? 0 : 1)
} else {
    appController = AppController(loadSettings: true)
    app.delegate = appController
    app.setActivationPolicy(.regular)
    app.run()
}
