import AppKit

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
    private var style: Style = .secondary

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
        let str = NSAttributedString(string: title, attributes: attributes)
        let size = str.size()
        let rect = NSRect(x: (bounds.width - size.width) / 2,
                          y: (bounds.height - size.height) / 2,
                          width: size.width, height: size.height)
        str.draw(in: rect)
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

// MARK: - App controller

final class AppController: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSWindowDelegate {
    static let sampleScript = """
    欢迎使用本地提词器。

    把这一段替换成你的口播稿，可以直接粘贴多行文字。

    开始：点击「开始 (Space)」按钮，或点一下提词窗后按空格。
    暂停 / 继续：提词窗内按空格。
    手动滚动：在提词窗内用滚轮、触控板或方向键，自动滚动会暂时停下，松手后从当前位置继续。
    回到开头：按 R 或点击「回到顶部」。
    拖动窗口：按住提词窗内任意位置拖动；拖动边缘可调整大小。
    编辑器里的空格会正常输入文字。
    """

    private let defaults = UserDefaults.standard
    private let loadSettings: Bool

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
    var narrowPresetButton: CoralButton!
    var readingLineButton: CoralButton!
    var signatureButton: NSButton!
    private var profilePopover: NSPopover?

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
    private var initialScript: String

    static let narrowPresetSize = NSSize(width: 460, height: 300)
    static let readingLineHeight: CGFloat = 4

    init(loadSettings: Bool) {
        self.loadSettings = loadSettings
        if loadSettings {
            self.initialScript = defaults.string(forKey: "script") ?? AppController.sampleScript
            if defaults.object(forKey: "opacity") != nil {
                opacity = CGFloat(defaults.double(forKey: "opacity"))
            }
            if defaults.object(forKey: "fontSize") != nil {
                fontSize = CGFloat(defaults.double(forKey: "fontSize"))
            }
            if defaults.object(forKey: "speed") != nil {
                speed = CGFloat(defaults.double(forKey: "speed"))
            }
            if defaults.object(forKey: "showReadingLine") != nil {
                isReadingLineVisible = defaults.bool(forKey: "showReadingLine")
            }
        } else {
            self.initialScript = AppController.sampleScript
        }
        opacity = min(max(opacity, 0.25), 1.0)
        fontSize = min(max(fontSize, 24), 96)
        speed = min(max(speed, 10), 200)
        super.init()
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        buildUI()
        showInitialWindows()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        saveSettings()
    }

    func windowWillClose(_ notification: Notification) {
        guard let win = notification.object as? NSWindow else { return }
        if win === prompterWindow {
            setPlaying(false)
        }
    }

    // MARK: Menu (needed so paste / copy / undo work in the editor)

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu(title: "提词器")
        appMenu.addItem(withTitle: "关于提词器", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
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
        renderPrompter(resetScroll: true)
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

        subtitleLabel = NSTextField(labelWithString: "本地提词 · 简洁 · 不联网")
        subtitleLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        subtitleLabel.textColor = Palette.sub
        root.addSubview(subtitleLabel)

        sectionLabel = NSTextField(labelWithString: "提词脚本")
        sectionLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        sectionLabel.textColor = Palette.sub
        root.addSubview(sectionLabel)

        let (scroll, tv) = makeScrollTextView(editable: true, prompter: false)
        editorScroll = scroll
        editorTextView = tv
        editorTextView.delegate = self
        editorTextView.font = NSFont.systemFont(ofSize: 14.5)
        editorTextView.textContainerInset = NSSize(width: 4, height: 4)
        editorTextView.string = initialScript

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

        signatureButton = NSButton(title: "社长杨鹏鹏 · 版本 V1.2", target: self, action: #selector(signaturePressed(_:)))
        signatureButton.isBordered = false
        signatureButton.focusRingType = .none
        signatureButton.alignment = .right
        signatureButton.attributedTitle = NSAttributedString(
            string: "社长杨鹏鹏 · 版本 V1.2",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: Palette.accent,
                .underlineStyle: NSUnderlineStyle.single.rawValue,
            ]
        )
        signatureButton.toolTip = "点击查看简介与 GitHub"
        signatureButton.tag = 104
        root.addSubview(signatureButton)

        hintLabel = NSTextField(wrappingLabelWithString: "Space 开始/暂停，T 重录本段，R 回到顶部；窄窗可拖动并随时退出恢复原窗口，阅读线仅作起读参考。")
        hintLabel.font = NSFont.systemFont(ofSize: 11)
        hintLabel.textColor = Palette.sub
        hintLabel.maximumNumberOfLines = 0
        hintLabel.lineBreakMode = .byWordWrapping
        root.addSubview(hintLabel)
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

        let sectionY: CGFloat = 66
        sectionLabel.frame = NSRect(x: pad + 2, y: sectionY, width: 160, height: 14)
        let editorTop: CGFloat = sectionY + 20

        let slidersH: CGFloat = 112
        let presetsH: CGFloat = 34
        let buttonsH: CGFloat = 34
        let hintH: CGFloat = 32
        let footerH: CGFloat = 18
        let bottomPad: CGFloat = 16
        let gaps: CGFloat = 14 + 8 + 8 + 8 + 6
        let editorH = max(120, b.height - editorTop - slidersH - presetsH - buttonsH - hintH - footerH - gaps - bottomPad)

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

        let gap: CGFloat = 8
        let totalW = w - 2 * pad
        let presetW = (totalW - gap) / 2
        narrowPresetButton.frame = NSRect(x: pad, y: y, width: presetW, height: presetsH)
        readingLineButton.frame = NSRect(x: pad + presetW + gap, y: y, width: presetW, height: presetsH)
        y += presetsH + 8

        let primaryW = (totalW - gap * 3) / 4
        let sideW = primaryW
        playButton.frame = NSRect(x: pad, y: y, width: primaryW, height: buttonsH)
        if let reset = root.viewWithTag(102) {
            reset.frame = NSRect(x: pad + primaryW + gap, y: y, width: sideW, height: buttonsH)
        }
        if let show = root.viewWithTag(103) {
            show.frame = NSRect(x: pad + primaryW + gap + sideW + gap, y: y, width: sideW, height: buttonsH)
        }
        root.viewWithTag(105)?.frame = NSRect(x: pad + (primaryW + gap) * 3, y: y, width: sideW, height: buttonsH)
        y += buttonsH + 8

        hintLabel.frame = NSRect(x: pad + 2, y: y, width: w - 2 * pad - 4, height: hintH)

        let sigSize = signatureButton.attributedTitle.size()
        let sigW = min(w - 2 * pad, ceil(sigSize.width) + 8)
        signatureButton.frame = NSRect(x: w - pad - sigW, y: b.height - bottomPad - footerH, width: sigW, height: footerH)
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

    // MARK: About signature

    @objc private func signaturePressed(_ sender: Any?) {
        if profilePopover == nil {
            profilePopover = makeProfilePopover()
        }
        guard let button = signatureButton else { return }
        profilePopover?.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
    }

    func makeProfilePopover() -> NSPopover {
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true

        let vc = NSViewController()
        let v = LayoutView(frame: NSRect(x: 0, y: 0, width: 340, height: 176))
        vc.view = v

        let name = NSTextField(labelWithString: "社长杨鹏鹏")
        name.font = NSFont.systemFont(ofSize: 17, weight: .bold)
        name.textColor = Palette.ink
        name.frame = NSRect(x: 20, y: 18, width: 300, height: 24)
        v.addSubview(name)

        let accent = NSView(frame: NSRect(x: 20, y: 46, width: 28, height: 3))
        accent.wantsLayer = true
        accent.layer?.backgroundColor = Palette.accent.cgColor
        accent.layer?.cornerRadius = 1.5
        v.addSubview(accent)

        let bio = NSTextField(wrappingLabelWithString: "码造社社长，独立开发者，15 年全栈开发经验。\n专注 AI 工具、Obsidian 与个人知识管理，持续做产品、写代码、记录实践。")
        bio.font = NSFont.systemFont(ofSize: 12)
        bio.textColor = Palette.sub
        bio.frame = NSRect(x: 20, y: 58, width: 300, height: 46)
        v.addSubview(bio)

        let link = CoralButton(title: "GitHub · github.com/mazaoshe", style: .primary, target: self, action: #selector(openGitHub(_:)))
        link.frame = NSRect(x: 20, y: 116, width: 214, height: 30)
        v.addSubview(link)

        let ver = NSTextField(labelWithString: "提词器 · 版本 V1.2")
        ver.font = NSFont.systemFont(ofSize: 10)
        ver.textColor = Palette.sub
        ver.alignment = .right
        ver.frame = NSRect(x: 216, y: 124, width: 104, height: 16)
        v.addSubview(ver)

        pop.contentViewController = vc
        return pop
    }

    @objc private func openGitHub(_ sender: Any?) {
        if let url = URL(string: "https://github.com/mazaoshe") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Actions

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
        guard (notification.object as? NSTextView) === editorTextView else { return }
        setPlaying(false)
        renderPrompter(resetScroll: true)
        saveSettings()
    }

    private func saveSettings() {
        guard loadSettings else { return }
        defaults.set(editorTextView.string, forKey: "script")
        defaults.set(Double(opacity), forKey: "opacity")
        defaults.set(Double(fontSize), forKey: "fontSize")
        defaults.set(Double(speed), forKey: "speed")
        defaults.set(isReadingLineVisible, forKey: "showReadingLine")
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

        // 14. Font size control updates prompter font
        c.fontSlider.doubleValue = 64
        c.fontSizeChanged(c.fontSlider)
        let font = c.prompterTextView.font?.pointSize ?? 0
        check(abs(font - 64) < 0.5, "font size slider updates prompter font to 64 pt (got \(font))")

        // 15. Signature mark in bottom-right of script editor area
        c.editorWindow.contentView?.layoutSubtreeIfNeeded()
        c.editorWindow.contentView?.layout()
        let sig = c.signatureButton!
        check(sig.attributedTitle.string.contains("社长杨鹏鹏") && sig.attributedTitle.string.contains("版本 V1.2"), "signature mark shows 社长杨鹏鹏 and 版本 V1.2")
        let winH = c.editorWindow.contentView?.bounds.height ?? 0
        check(sig.frame.maxX <= (c.editorWindow.contentView?.bounds.width ?? 0) + 0.5 && sig.frame.minY > c.editorScroll.frame.maxY && sig.frame.maxY <= winH, "signature mark sits at bottom-right of the script editor area")
        let pop = c.makeProfilePopover()
        let subviews = pop.contentViewController?.view.subviews ?? []
        let texts = subviews.compactMap { ($0 as? NSTextField)?.stringValue } + subviews.compactMap { ($0 as? NSButton)?.title }
        check(texts.contains(where: { $0.contains("码造社") }), "profile popover contains concise bio")
        check(texts.contains(where: { $0.contains("github.com/mazaoshe") }), "profile popover contains GitHub link")
        check(texts.contains(where: { $0.contains("版本 V1.2") }), "profile popover shows version V1.2")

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

        print(failures.isEmpty ? "SELFTEST PASS" : "SELFTEST FAIL: \(failures.count) check(s)")
        return failures.isEmpty
    }
}

// MARK: - Entry point

let app = NSApplication.shared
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
    let controller = AppController(loadSettings: true)
    app.delegate = controller
    app.setActivationPolicy(.regular)
    app.run()
}
