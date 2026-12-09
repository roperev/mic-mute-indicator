import AppKit
import CryptoKit
import SwiftUI

@main
struct SettingsWindowTests: App {
    @StateObject private var fixture = SettingsFixture()

    var body: some Scene {
        WindowGroup {
            SettingsLauncher()
        }
        Settings {
            SettingsView(selectedTab: $fixture.tab,
                expandAdvancedDetails: !CommandLine.arguments.contains("--screenshots"),
                expandFirmwareDetails: CommandLine.arguments.contains("--firmware-layout"))
                .environmentObject(fixture.controller)
                .preferredColorScheme(CommandLine.arguments.contains("--light") ? .light : .dark)
                .background(SettingsSizeProbe(fixture: fixture))
        }
    }
}

private struct SettingsLauncher: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Text("Testing Settings")
            .onAppear {
                DispatchQueue.main.async { openSettings() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
                    fputs("Settings window test timed out.\n", stderr)
                    exit(1)
                }
            }
    }
}

private final class SettingsFixture: ObservableObject {
    @Published var tab = 0
    let controller: AppController
    let initialSettings: AppSettings

    init() {
        let screenshots = CommandLine.arguments.contains("--screenshots")
        Self.testColorEntry()
        if !screenshots {
            DispatchQueue.main.async { Self.testNotchGlow() }
        }
        var settings = AppSettings()
        precondition(settings.callStartRainbow)
        settings.matrix.light.enabled = true
        if screenshots {
            settings.kuando.enabled = false
        } else {
            settings.callStartRainbow = false
            settings.blinkStick.enabled = true
            settings.homeAssistant.light.enabled = true
            settings.webhook.light.enabled = true
            settings.matrix.colorStyles.muted = .tinted
            settings.matrix.colorStyles.notInMeeting = .solid
            settings.matrix.light.colors.notInMeeting = .off
            settings.axPollInterval = 0.7
            settings.effects.muted = StateEffect(effect: .flash, rateHz: 2)
        }
        initialSettings = settings
        controller = AppController(measurementSettings: settings, matrix: MatrixLight(discover: { [] }))
        if screenshots {
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: "Resources/Firmware/manifest.json"))
                let manifest = try JSONDecoder().decode(FirmwareManifest.self, from: data)
                controller.showSettingsScreenshotSample(manifest)
                precondition(controller.micState == .notInMeeting && controller.problem == nil)
                precondition(controller.firmware.selectedState.appearance == .ready)
            } catch {
                fatalError("Could not load the firmware version for Settings screenshots: \(error)")
            }
        } else if CommandLine.arguments.contains("--firmware-layout") {
            // Opt-in real-board read-only check; default test fixtures never access hardware.
            controller.firmware.start()
        }
    }

    static func testColorEntry() {
        var color = RGB.green
        for invalid in ["", "#", "#FFF", "FF000", "#FF00000", "#GG0000", "off", "#12 345"] {
            var entry = HexColorEntry(color: color)
            entry.text = invalid
            precondition(!entry.apply(to: &color) && entry.error != nil && color == .green)
        }
        var entry = HexColorEntry(color: color)
        entry.text = "  ff8000\n"
        precondition(entry.apply(to: &color) && entry.text == "#FF8000" && entry.error == nil)
        precondition(color == RGB(r: 255, g: 128, b: 0))
        entry.text = "#000000"
        precondition(entry.apply(to: &color) && color.isOff)
        entry.text = "#abcdef"
        precondition(entry.apply(to: &color) && entry.text == "#ABCDEF")
        entry.text = "#bad"
        precondition(!entry.apply(to: &color) && color.hex == "#ABCDEF")
        entry.text = "#FFFFFF"
        precondition(entry.apply(to: &color) && entry.error == nil)
        print("Custom hex entry validates before commit, preserves values on error, and supports off.")
    }

    static func testNotchGlow() {
        let screen = CGRect(x: -1600, y: 200, width: 1600, height: 1000)
        let left = CGRect(x: -1600, y: 1168, width: 700, height: 32)
        let right = CGRect(x: -700, y: 1168, width: 700, height: 32)
        precondition(NotchGeometry.rect(screen: screen, topInset: 32, left: left, right: right) ==
            CGRect(x: -900, y: 1168, width: 200, height: 32))
        precondition(NotchGeometry.rect(screen: screen, topInset: 0, left: left, right: right) == nil)
        precondition(NotchGeometry.rect(screen: screen, topInset: 32, left: nil, right: right) == nil)
        precondition(NotchGeometry.rect(screen: screen, topInset: 32, left: right, right: left) == nil)
        for state in MicState.allCases {
            precondition(NotchGeometry.visible(state: state, enabled: true, paused: false, unavailable: false) ==
                (state == .unmuted || state == .muted))
            precondition(!NotchGeometry.visible(state: state, enabled: false, paused: false, unavailable: false))
            precondition(!NotchGeometry.visible(state: state, enabled: true, paused: true, unavailable: false))
            precondition(!NotchGeometry.visible(state: state, enabled: true, paused: false, unavailable: true))
        }
        let glow = NotchGlow()
        let smallGlowBaselines: [(Double, String)] = [
            (0.5, "bea86de9428497e8814502bd999c5bc56ad6db562bb3322b4381097c01d93c30"),
            (0.625, "f190c26654405f3ad4a16ec8540ae7030431f9ceee586b8492ca8368a19f453a"),
            (0.85, "2f2693dff2705ec67d9f1de10285561556bf409cf677a5872f71d2bd9d4da4b8")
        ]
        for (size, baseline) in smallGlowBaselines {
            guard let image = NotchGlow.image(size: CGSize(width: 488, height: 110),
                notchWidth: 200, notchHeight: 38, scale: 2, live: true, glowSize: size),
                  let bitmap = image.representations.first as? NSBitmapImageRep,
                  let bytes = bitmap.bitmapData else { fatalError("Missing small glow fixture") }
            let data = Data(bytes: bytes, count: bitmap.bytesPerRow * bitmap.pixelsHigh)
            let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            precondition(hash == baseline, "50-85% glow must remain pixel-identical")
        }
        guard let sample = NotchGlow.image(size: CGSize(width: 488, height: 80),
            notchWidth: 200, notchHeight: 32, scale: 2, live: true),
              let pixels = sample.representations.first as? NSBitmapImageRep else {
            fatalError("Missing notch glow rendering fixture")
        }
        func color(_ x: Int, _ y: Int) -> NSColor {
            pixels.colorAt(x: x * 2, y: y * 2)!.usingColorSpace(.deviceRGB)!
        }
        precondition(color(244, 48).alphaComponent > 0.15,
                     "Default halo must extend twice as far as the original")
        precondition(color(344, 1).alphaComponent > 0.2 &&
                     color(344, 1).alphaComponent > color(360, 1).alphaComponent &&
                     color(360, 1).alphaComponent > color(376, 1).alphaComponent &&
                     color(376, 1).alphaComponent < 0.1,
                     "Top serifs must fade gradually over a long stretch instead of ending brightly")
        precondition(color(440, 1).alphaComponent < 0.03,
                     "Serifs must taper to transparent")
        precondition(abs(color(112, 1).alphaComponent - color(376, 1).alphaComponent) < 0.02)
        precondition(color(244, 32).redComponent > 0.9 && color(244, 32).greenComponent < 0.03,
                     "Live glow must be saturated deep red")
        for size in [0.1, 0.5, 0.625, 1.0, 1.5] {
            guard let image = NotchGlow.image(size: CGSize(width: 1400, height: 110),
                notchWidth: 200, notchHeight: 38, scale: 2, live: true, glowSize: size),
                  let bitmap = image.representations.first as? NSBitmapImageRep else {
                fatalError("Missing size-dependent glow fixture")
            }
            func alpha(_ x: Int, _ y: Int) -> CGFloat {
                bitmap.colorAt(x: x * 2, y: y * 2)!.alphaComponent
            }
            precondition(alpha(700, 38) > 0.9, "All sizes must illuminate the notch bottom")
            if size == 0.1 {
                precondition(alpha(709, 38) > 0.9 && alpha(716, 38) < 0.01,
                             "10% glow must span only the central tenth of the notch")
                precondition(alpha(700, 43) < 0.01 && alpha(800, 10) == 0,
                             "10% glow must be thinner and stay under the notch")
            } else if size == 0.5 {
                precondition(alpha(800, 10) == 0 && alpha(830, 1) == 0,
                             "Smallest glow must not reach up the sides or onto the bezel")
                precondition(alpha(830, 38) < 0.01,
                             "Smallest glow must stay close to the notch width")
                precondition(alpha(750, 38) > 0.9 && alpha(770, 38) < 0.02,
                             "Smallest glow must span only the central half of the notch")
            } else if size == 0.625 {
                precondition(abs(alpha(784, 38) - alpha(774, 48)) < 0.04,
                             "Growing endpoints must feather radially, not reveal a masked fill")
                precondition(alpha(800, 10) < 0.01,
                             "The growing line must reach the bottom corners before the sides")
            } else {
                precondition(alpha(800, 10) > 0.3, "Larger glows must wrap the notch sides")
                precondition(size == 1 ? alpha(900, 1) < 0.02 : alpha(900, 1) > 0.03,
                             "Largest wings must reach substantially farther than the default")
                let inner = size == 1 ? 800 : 840
                precondition(alpha(inner, 1) > alpha(inner + 30, 1) &&
                             alpha(inner + 30, 1) > alpha(inner + 60, 1),
                             "Both large sizes must taper across a wide endpoint region")
            }
        }
        glow.update(state: .muted, visible: true, time: 0)
        let notchedScreens = NSScreen.screens.filter {
            NotchGeometry.rect(screen: $0.frame, topInset: $0.safeAreaInsets.top,
                               left: $0.auxiliaryTopLeftArea, right: $0.auxiliaryTopRightArea) != nil
        }
        precondition(glow.panels.count == notchedScreens.count)
        for panel in glow.panels {
            precondition(panel.ignoresMouseEvents && !panel.isOpaque && !panel.hasShadow)
            precondition(panel.styleMask.contains(.nonactivatingPanel))
            precondition(panel.alphaValue == 1)
            let coveringWindow = NSPanel(contentRect: panel.frame,
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            coveringWindow.level = .screenSaver
            coveringWindow.ignoresMouseEvents = true
            // Nonshared windows are deliberately omitted from Core Graphics' window list.
            panel.sharingType = .readOnly
            defer { panel.sharingType = .none }
            coveringWindow.orderFrontRegardless()
            defer { coveringWindow.orderOut(nil) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            guard let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]],
                  let glowIndex = windows.firstIndex(where: {
                      ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == panel.windowNumber
                  }),
                  let coverIndex = windows.firstIndex(where: {
                      ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == coveringWindow.windowNumber
                  }) else {
                fatalError("Could not verify notch glow window stacking")
            }
            precondition(glowIndex < coverIndex,
                         "Notch glow must remain above other windows even when they are ordered front")
            guard let image = (panel.contentView as? NSImageView)?.image,
                  let bitmap = image.representations.first as? NSBitmapImageRep else {
                fatalError("Missing rendered notch glow")
            }
            let scale = CGFloat(bitmap.pixelsHigh) / image.size.height
            let notchHeight = image.size.height - 48
            let centerX = bitmap.pixelsWide / 2
            let green = bitmap.colorAt(x: centerX, y: Int(notchHeight * scale))!
                .usingColorSpace(.deviceRGB)!
            precondition(green.greenComponent > 0.98 && green.redComponent < 0.01 &&
                         green.blueComponent < 0.1, "Muted green must be vivid, not mint or gray")
            let edge = bitmap.colorAt(x: centerX, y: Int(notchHeight * scale))!.alphaComponent
            let middle = bitmap.colorAt(x: centerX, y: Int((notchHeight + 16) * scale))!.alphaComponent
            let tail = bitmap.colorAt(x: centerX, y: Int((notchHeight + 40) * scale))!.alphaComponent
            precondition(edge > middle && middle > tail && tail < 0.03,
                         "Glow must feather continuously outward instead of drawing a solid stroke")
        }
        let defaultFrames = glow.panels.map(\.frame)
        glow.update(state: .muted, visible: true, time: 0, size: 0.5)
        precondition(zip(glow.panels, defaultFrames).allSatisfy { $0.frame.width < $1.width })
        let halfSizeFrames = glow.panels.map(\.frame)
        glow.update(state: .muted, visible: true, time: 0, size: 0.1)
        precondition(zip(glow.panels, halfSizeFrames).allSatisfy {
            $0.frame.width < $1.width && $0.frame.height < $1.height
        }, "The overlay must accept sizes below 50%")
        glow.update(state: .muted, visible: true, time: 0, size: 1.5)
        precondition(zip(glow.panels, defaultFrames).allSatisfy { $0.frame.width > $1.width })
        glow.update(state: .unmuted, visible: true, time: 0)
        precondition(glow.panels.allSatisfy { $0.alphaValue == 1 })
        if CommandLine.arguments.contains("--capture"), let view = glow.panels.first?.contentView {
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                fatalError("Could not capture notch glow")
            }
            view.cacheDisplay(in: view.bounds, to: image)
            guard let data = image.representation(using: .png, properties: [:]) else {
                fatalError("Could not encode notch glow")
            }
            do {
                try data.write(to: URL(fileURLWithPath: "build/notch-glow-preview.png"))
            } catch {
                fatalError("Could not save notch glow: \(error)")
            }
        }
        glow.update(state: .unmuted, visible: false, time: 0)
        precondition(glow.panels.isEmpty)
        print("Notch geometry, visibility, click-through panels and cleanup passed (\(notchedScreens.count) notched displays).")
    }
}

private struct NotchScreenshot: View {
    var body: some View {
        HStack(spacing: 12) {
            panel(label: "Live", live: true)
            panel(label: "Muted", live: false)
        }
        .padding(12)
        .background(Color(white: 0.09))
        .environment(\.colorScheme, .dark)
    }

    private func panel(label: String, live: Bool) -> some View {
        let glowSize = CGSize(width: 356, height: 86)
        guard let glow = NotchGlow.image(size: glowSize, notchWidth: 200, notchHeight: 38,
                                       scale: 2, live: live) else {
            fatalError("Could not render the notch screenshot")
        }
        return VStack(spacing: 8) {
            ZStack(alignment: .top) {
                Color(red: 0.09, green: 0.10, blue: 0.13)
                Image(nsImage: glow)
                UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9)
                    .fill(.black)
                    .frame(width: 200, height: 38)
            }
            .frame(width: glowSize.width, height: glowSize.height)
            Text(label)
                .font(.headline)
        }
    }
}

private struct SettingsSizeProbe: NSViewRepresentable {
    let fixture: SettingsFixture

    func makeNSView(context: Context) -> Probe { Probe(fixture: fixture) }
    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        let fixture: SettingsFixture
        private var scheduled = false

        init(fixture: SettingsFixture) {
            self.fixture = fixture
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("Test probe is created programmatically") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, !scheduled else { return }
            scheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.inspect(tab: 0) }
        }

        private func inspect(tab: Int) {
            fixture.tab = tab
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
                guard let window = self.window, let content = window.contentView, window.isVisible else {
                    fputs("SwiftUI Settings did not appear.\n", stderr)
                    exit(1)
                }
                precondition(abs(self.bounds.width - 760) < 1 && abs(self.bounds.height - 1030) < 1)
                self.capture(content, name: "tab-\(tab)")
                if tab == 1 && !CommandLine.arguments.contains("--screenshots") {
                    self.inspectLowerLights(content)
                } else if tab < 3 {
                    self.inspect(tab: tab + 1)
                } else {
                    self.inspectColorPopover()
                }
            }
        }

        private func inspectLowerLights(_ content: NSView) {
            guard let scroll = scrollView(in: content), let document = scroll.documentView else {
                fputs("Lights form did not expose a scrollable document.\n", stderr)
                exit(1)
            }
            let original = scroll.contentView.bounds.origin
            let bottom = document.isFlipped
                ? max(0, document.bounds.height - scroll.contentView.bounds.height) : 0
            scroll.contentView.scroll(to: NSPoint(x: original.x, y: bottom))
            scroll.reflectScrolledClipView(scroll.contentView)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                self.capture(content, name: "lights-network-outputs")
                scroll.contentView.scroll(to: original)
                scroll.reflectScrolledClipView(scroll.contentView)
                self.inspect(tab: 2)
            }
        }

        private func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, !view.isHiddenOrHasHiddenAncestor,
               let document = scroll.documentView,
               document.bounds.height > scroll.contentView.bounds.height + 100 {
                return scroll
            }
            return view.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
        }

        private func inspectColorPopover() {
            guard let content = window?.contentView else { exit(1) }
            let popover = NSPopover()
            popover.contentViewController = NSHostingController(rootView:
                ColorSwatchChooser(selection: Binding(
                    get: { self.fixture.controller.settings.matrix.light.colors.muted },
                    set: { self.fixture.controller.settings.matrix.light.colors.muted = $0 }),
                    dismiss: { popover.close() })
                .preferredColorScheme(CommandLine.arguments.contains("--light") ? .light : .dark))
            popover.show(relativeTo: NSRect(x: 150, y: 450, width: 10, height: 10),
                of: content, preferredEdge: .maxX)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                precondition(popover.isShown)
                self.capture(popover.contentViewController!.view, name: "color-popover")
                popover.close()
                self.finish()
            }
        }

        private func capture(_ view: NSView, name: String) {
            guard CommandLine.arguments.contains("--capture") else { return }
            guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
                fputs("Could not capture Settings layout.\n", stderr)
                exit(1)
            }
            view.cacheDisplay(in: view.bounds, to: image)
            do {
                guard let data = image.representation(using: .png, properties: [:]) else {
                    fputs("Could not encode Settings capture.\n", stderr)
                    exit(1)
                }
                let appearance = CommandLine.arguments.contains("--light") ? "light" : "dark"
                try data.write(to: URL(fileURLWithPath: "build/settings-\(appearance)-\(name).png"))
            } catch {
                fputs("Settings capture failed: \(error)\n", stderr)
                exit(1)
            }
        }

        private func captureNotchScreenshot() throws {
            let renderer = ImageRenderer(content: NotchScreenshot())
            renderer.scale = 2
            guard let image = renderer.cgImage,
                  let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: URL(fileURLWithPath: "build/settings-dark-notch-glow.png"))
        }

        private func finish() {
            do {
                precondition(fixture.controller.settings == fixture.initialSettings,
                    "Browsing Settings must not rewrite saved choices")
                let decoded = try JSONDecoder().decode(AppSettings.self,
                    from: JSONEncoder().encode(fixture.controller.settings))
                precondition(decoded == fixture.initialSettings)
                if CommandLine.arguments.contains("--screenshots") {
                    if CommandLine.arguments.contains("--capture") { try captureNotchScreenshot() }
                } else {
                    precondition(!decoded.callStartRainbow)
                }
            } catch {
                fputs("Settings round-trip failed: \(error)\n", stderr)
                exit(1)
            }
            print("All four Settings tabs render at 760 x 1030 and preserve the fixture's saved settings.")
            window?.close()
            fixture.controller.shutdown()
            exit(0)
        }
    }
}
