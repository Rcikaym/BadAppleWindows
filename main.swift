import AppKit
import AVFoundation
import UniformTypeIdentifiers

struct Tile: Hashable {
    let columns: Range<Int>
    var rows: Range<Int>

    var area: Int { columns.count * rows.count }

    func frame(in stage: CGRect, columns gridWidth: Int, rows gridHeight: Int) -> CGRect {
        let dx = stage.width / CGFloat(gridWidth)
        let dy = stage.height / CGFloat(gridHeight)
        let left = (stage.minX + CGFloat(columns.lowerBound) * dx).rounded()
        let right = (stage.minX + CGFloat(columns.upperBound) * dx).rounded()
        let bottom = (stage.maxY - CGFloat(rows.upperBound) * dy).rounded()
        let top = (stage.maxY - CGFloat(rows.lowerBound) * dy).rounded()
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }
}

func tiles(columns: Int, rows: Int, lit: (Int, Int) -> Bool) -> [Tile] {
    var mask = (0..<rows).flatMap { y in (0..<columns).map { x in lit(x, y) } }
    var result: [Tile] = []
    for y in 0..<rows {
        for x in 0..<columns where mask[y * columns + x] {
            var best = Tile(columns: x..<(x + 1), rows: y..<(y + 1))
            var right = columns
            // Pick the largest rectangle starting here so wide windows can extend into narrower rows.
            for bottom in y..<rows {
                var end = x
                while end < right && mask[bottom * columns + end] { end += 1 }
                right = end
                if right == x { break }
                let candidate = Tile(columns: x..<right, rows: y..<(bottom + 1))
                if candidate.area >= best.area { best = candidate }
            }
            result.append(best)
            for row in best.rows {
                for column in best.columns { mask[row * columns + column] = false }
            }
        }
    }
    return result.sorted {
        if $0.area != $1.area { return $0.area > $1.area }
        if $0.rows.lowerBound != $1.rows.lowerBound { return $0.rows.lowerBound < $1.rows.lowerBound }
        return $0.columns.lowerBound < $1.columns.lowerBound
    }
}

let pixelFormat = kCVPixelFormatType_32BGRA

func frameTiles(_ buffer: CVPixelBuffer, columns: Int, rows: Int) -> [Tile] {
    guard CVPixelBufferGetPixelFormatType(buffer) == pixelFormat,
          CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return [] }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let pixels = CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to: UInt8.self) else { return [] }
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    let width = CVPixelBufferGetWidth(buffer)
    let height = CVPixelBufferGetHeight(buffer)
    return tiles(columns: columns, rows: rows) { x, y in
        let sx = (2 * x + 1) * width / (2 * columns)
        let sy = (2 * y + 1) * height / (2 * rows)
        let index = sy * stride + sx * 4
        return 19 * Int(pixels[index]) + 183 * Int(pixels[index + 1]) + 54 * Int(pixels[index + 2]) >= 128 * 256
    }
}

final class TileWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Playback already places each tile inside the selected screen, including the menu-bar area.
        frameRect
    }
}

@MainActor
final class PlayerController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let clip = Bundle.main.url(forResource: "Bad Apple", withExtension: "mp4")
    private let controls = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 430, height: 40),
        styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false
    )
    private lazy var playButton = NSButton(title: "Play Bad Apple", target: self, action: #selector(playOrPause))
    private lazy var stopButton = NSButton(title: "Stop", target: self, action: #selector(stop))
    private var visible: [Tile: NSWindow] = [:]
    private var spare: [NSWindow] = []
    private var stage = CGRect.zero
    private var playbackKeyMonitor: Any?
    private var player: AVPlayer?
    private var output: AVPlayerItemVideoOutput?
    private var clock: Timer?
    private var lastURL: URL?
    private var paused = false
    private var checkedTracks = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menus = NSMenu()
        let application = NSMenuItem()
        application.submenu = NSMenu()
        application.submenu?.addItem(withTitle: "Quit Bad Apple Windows",
                                     action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menus.addItem(application)
        let playback = NSMenuItem()
        playback.submenu = NSMenu(title: "Playback")
        playback.submenu?.addItem(withTitle: "Open Video…", action: #selector(openVideo), keyEquivalent: "o").target = self
        if let pause = playback.submenu?.addItem(withTitle: "Play / Pause", action: #selector(playOrPause), keyEquivalent: " ") {
            pause.target = self
            pause.keyEquivalentModifierMask = []
        }
        playback.submenu?.addItem(withTitle: "Stop", action: #selector(stop), keyEquivalent: ".").target = self
        menus.addItem(playback)
        NSApp.mainMenu = menus

        let open = NSButton(title: "Open Video…", target: self, action: #selector(openVideo))
        stopButton.isEnabled = false
        playbackKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.player != nil, self.controls.attachedSheet == nil,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else { return event }
            switch event.charactersIgnoringModifiers {
            case "\u{1b}": self.stop()
            case " ": self.playOrPause()
            default: return event
            }
            return nil
        }
        playButton.keyEquivalent = "\r"

        let buttons = NSStackView(views: [playButton, stopButton, open])
        buttons.spacing = 8
        buttons.translatesAutoresizingMaskIntoConstraints = false
        if let view = controls.contentView {
            view.addSubview(buttons)
            NSLayoutConstraint.activate([
                buttons.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                buttons.centerYAnchor.constraint(equalTo: view.centerYAnchor),
                buttons.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -32)
            ])
        }

        controls.title = "Bad Apple Windows"
        controls.delegate = self
        controls.isReleasedWhenClosed = false
        controls.isRestorable = false
        controls.level = .floating
        if let screen = NSScreen.main?.visibleFrame {
            controls.setFrameOrigin(NSPoint(x: screen.midX - controls.frame.width / 2, y: screen.minY + 6))
        }
        lastURL = clip
        if clip == nil {
            playButton.title = "Play"
            playButton.isEnabled = false
            controls.title = "Choose a local Bad Apple video to play."
        }
        controls.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }

    func windowWillMiniaturize(_ notification: Notification) { stop() }

    func applicationWillTerminate(_ notification: Notification) {
        if let playbackKeyMonitor { NSEvent.removeMonitor(playbackKeyMonitor) }
        stop()
    }

    @objc private func openVideo() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.movie]
        picker.allowsMultipleSelection = false
        let wasPlaying = player != nil && !paused
        if wasPlaying { playOrPause() }
        picker.beginSheetModal(for: controls) { [weak self] response in
            if response == .OK, let url = picker.url {
                self?.play(url)
            } else if wasPlaying, self?.paused == true {
                self?.playOrPause()
            }
        }
    }

    @objc private func playOrPause() {
        guard let player else {
            if let lastURL { play(lastURL) }
            return
        }
        paused.toggle()
        if paused {
            player.pause()
            controls.makeKeyAndOrderFront(nil)
        } else {
            player.play()
            if !stage.isEmpty { controls.orderOut(nil) }
        }
        playButton.title = paused ? "Resume" : "Pause"
        controls.title = paused ? "Paused" : lastURL?.lastPathComponent ?? "Playing"
    }

    private func play(_ url: URL) {
        stop()
        lastURL = url
        let item = AVPlayerItem(url: url)
        let output = AVPlayerItemVideoOutput(outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat])
        item.add(output)
        output.suppressesPlayerRendering = true
        let player = AVPlayer(playerItem: item)
        self.player = player
        self.output = output
        // Poll the player timebase. If the WindowServer falls behind, the next update uses the current audio time.
        let clock = Timer(timeInterval: 1.0 / 20, target: self, selector: #selector(draw), userInfo: nil, repeats: true)
        clock.tolerance = 0.002
        RunLoop.main.add(clock, forMode: .common)
        self.clock = clock
        NotificationCenter.default.addObserver(self, selector: #selector(finished), name: .AVPlayerItemDidPlayToEndTime, object: item)
        playButton.title = "Pause"
        playButton.isEnabled = true
        stopButton.isEnabled = true
        controls.title = "Loading \(url.lastPathComponent)…"
        player.play()
    }

    @objc private func finished() {
        stop()
        controls.title = "Playback finished."
    }

    @objc private func stop() {
        if let item = player?.currentItem {
            NotificationCenter.default.removeObserver(self, name: .AVPlayerItemDidPlayToEndTime, object: item)
        }
        player?.pause()
        clock?.invalidate()
        clock = nil
        output = nil
        player = nil
        paused = false
        checkedTracks = false
        if !stage.isEmpty {
            NSApp.presentationOptions = []
            if !controls.isVisible { controls.makeKeyAndOrderFront(nil) }
            stage = .zero
        }
        for window in visible.values {
            window.orderOut(nil)
            spare.append(window)
        }
        visible.removeAll()
        stopButton.isEnabled = false
        playButton.isEnabled = lastURL != nil
        playButton.title = lastURL == clip && clip != nil ? "Play Bad Apple" : "Play"
        controls.title = "Bad Apple Windows"
    }

    @objc private func draw() {
        guard let player, let item = player.currentItem, let output else { return }
        if item.status == .failed || player.status == .failed {
            let error = item.error ?? player.error
            stop()
            controls.title = error?.localizedDescription ?? "This video could not be played."
            return
        }
        if !checkedTracks, item.status == .readyToPlay {
            checkedTracks = true
            guard item.tracks.contains(where: { $0.assetTrack?.mediaType == .video && $0.isEnabled }) else {
                stop()
                controls.title = "Choose a file with a video track."
                return
            }
        }
        guard !paused else { return }
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard time.isValid, output.hasNewPixelBuffer(forItemTime: time),
              let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return }

        let controlCenter = CGPoint(x: controls.frame.midX, y: controls.frame.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(controlCenter) }) ?? NSScreen.main else { return }
        let bounds = screen.frame
        let columns = max(1, Int(bounds.width / 16))
        let rows = max(1, Int(bounds.height / 16))
        let resized = stage != bounds
        if stage.isEmpty {
            NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
            controls.orderOut(nil)
        }
        stage = bounds

        // ponytail: keep the desktop responsive by capping native windows at 80.
        // Pack more of the mask into each window before raising this cap.
        let desired = frameTiles(buffer, columns: columns, rows: rows).prefix(80)
        let wanted = Set(desired)
        let retired = visible.keys.filter { !wanted.contains($0) }.compactMap { visible.removeValue(forKey: $0) }
        var reusable = retired
        for tile in desired {
            let existing = visible[tile]
            if existing != nil && !resized { continue }
            let retained = existing ?? reusable.popLast()
            let window = retained ?? spare.popLast() ?? makeTileWindow()
            let frame = tile.frame(in: stage, columns: columns, rows: rows)
            for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                if let button = window.standardWindowButton(kind) {
                    button.isHidden = button.frame.maxX + 6 > frame.width || button.frame.maxY + 6 > frame.height
                }
            }
            window.setFrame(frame, display: true)
            if retained == nil { window.orderFront(nil) }
            visible[tile] = window
        }
        for window in reusable {
            window.orderOut(nil)
            spare.append(window)
        }
    }

    private func makeTileWindow() -> NSWindow {
        let window = TileWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 50),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: true)
        window.appearance = NSAppearance(named: .aqua)
        window.titleVisibility = .hidden
        window.toolbarStyle = .expanded
        window.isMovable = false
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.isExcludedFromWindowsMenu = true
        window.animationBehavior = .none
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.backgroundColor = NSColor(white: 0.98, alpha: 1)
        return window
    }
}

func selfTest() {
    var buffer: CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil, 3, 3, pixelFormat, nil, &buffer) == kCVReturnSuccess)
    guard let buffer else { fatalError("Could not create test buffer") }
    precondition(CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess)
    let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(buffer)
    let pattern = [[true, true, false], [true, true, false], [false, false, true]]
    for (y, row) in pattern.enumerated() {
        for (x, lit) in row.enumerated() {
            let address = bytes + y * stride + x * 4
            address[0] = lit ? 255 : 0
            address[1] = lit ? 255 : 0
            address[2] = lit ? 255 : 0
            address[3] = 255
        }
    }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    let expected = [Tile(columns: 0..<2, rows: 0..<2), Tile(columns: 2..<3, rows: 2..<3)]
    precondition(frameTiles(buffer, columns: 3, rows: 3) == expected)
    precondition(expected[0].frame(in: CGRect(x: 8, y: 10, width: 30, height: 60), columns: 3, rows: 3)
                 == CGRect(x: 8, y: 30, width: 20, height: 40))
    let stepped = tiles(columns: 4, rows: 3) { x, y in x < 4 - y }
    precondition(stepped.first == Tile(columns: 0..<2, rows: 0..<3))
    for y in 0..<3 {
        for x in 0..<4 {
            let coverage = stepped.filter { $0.columns.contains(x) && $0.rows.contains(y) }.count
            precondition(coverage == (x < 4 - y ? 1 : 0))
        }
    }
    print("Mask, rectangle packing and AppKit coordinates passed.")
}

if CommandLine.arguments.contains("--self-test") {
    selfTest()
} else {
    MainActor.assumeIsolated {
        let app = NSApplication.shared
        let controller = PlayerController()
        app.setActivationPolicy(.regular)
        app.delegate = controller
        withExtendedLifetime(controller) { app.run() }
    }
}
