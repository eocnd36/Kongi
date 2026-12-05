import AppKit
import ClaudeUsageCore
import SwiftUI

struct MenuBarLabel: View {
    @ObservedObject var store: UsageStore
    @AppStorage(AppSettings.menuBarStyle) private var styleRaw = MenuBarStyle.sessionAndWeekly.rawValue
    @AppStorage(AppSettings.menuBarCodex) private var showCodex = true
    @ObservedObject private var tasks = AppServices.shared.tasks
    @AppStorage(AppSettings.islandEnabled) private var islandOn = true

    private var style: MenuBarStyle { MenuBarStyle(rawValue: styleRaw) ?? .sessionAndWeekly }

    var body: some View {
        HStack(spacing: 4) {
            if store.snapshot == nil, store.error != nil {
                Image(systemName: "exclamationmark.circle")
            } else {
                // 메뉴바 라벨은 아이콘 하나와 글자 하나만 그리고 글자 속 그림은 버려서, 한 장의 그림으로 그립니다 (너비도 미리 알 수 있음).
                Image(nsImage: fitted)
            }
        }
        .accessibilityLabel(Text("Claude usage"))
    }

    private func claudeText(_ style: MenuBarStyle) -> String? {
        MenuBarFormatter.text(style: style, snapshot: store.snapshot, now: store.now, countdown: Formatters.countdown)
    }

    /// Codex 확장이 올린 한도 위젯: 5시간, 표시 형식이 '세션 · 주간'이면 주간도 (확장을 끄면 위젯도 사라짐)
    private func codexText(_ style: MenuBarStyle) -> String? {
        guard showCodex, style != .iconOnly, style != .hidden,
              let fiveHour = tasks.widgets.first(where: { $0.id == "codex-5h" }) else { return nil }
        if style == .sessionAndWeekly, let weekly = tasks.widgets.first(where: { $0.id == "codex-week" }) {
            return "\(fiveHour.value) · \(weekly.value)"
        }
        return fiveHour.value
    }

    /// 노치 화면에서 라벨이 길어져 아일랜드 날개 밑으로 들어가면, 들어갈 때까지 줄여 보입니다:
    /// 고른 형식 → 세션만(Codex도 5시간만) → Codex 빼기 → 게이지만.
    private var fitted: NSImage {
        let percent = store.session?.percent
        var candidates = [(claudeText(style), codexText(style))]
        if style != .iconOnly {
            candidates += [(claudeText(.sessionOnly), codexText(.sessionOnly)), (claudeText(.sessionOnly), nil), (nil, nil)]
        }
        let images = candidates.map { MenuBarImage.image(percent: percent, claude: $0.0, codex: $0.1) }
        guard let room = MenuBarRoom.width(islandOn: islandOn) else { return images[0] }
        return images.first { $0.size.width + MenuBarRoom.padding <= room } ?? images[images.count - 1]
    }
}

/// 이 앱의 메뉴바 항목이 오른쪽 끝을 그대로 두고 왼쪽으로 늘어날 수 있는 너비 (아일랜드 오른쪽 끝까지).
/// 노치 화면만: 노치가 없으면 아일랜드가 상태 아이콘 왼쪽으로 비켜 서므로 제한 없음(nil).
enum MenuBarRoom {
    /// 메뉴바 단추가 그림 양옆에 두는 여백
    static let padding: CGFloat = 10

    static func width(islandOn: Bool) -> CGFloat? {
        guard islandOn,
              let window = NSApp?.windows.first(where: { String(describing: type(of: $0)).contains("StatusBarWindow") && $0.isVisible }),
              let screen = window.screen,
              // 아일랜드가 뜨는 화면 (IslandController와 같은 규칙: 노치 화면, 없으면 주 화면)
              screen == (NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main) else { return nil }
        let metrics = IslandMetrics.current(for: screen)
        guard metrics.hasNotch else { return nil }
        // 알림이 떠 넓어진 날개 기준. 펼친 카드는 잠깐이라 뺌.
        return window.frame.maxX - (screen.frame.midX + metrics.notchWidth / 2 + IslandMetrics.eventWing + 6)
    }
}

/// 메뉴바 그림: [게이지] Claude 숫자  [</>] Codex 숫자 (Codex·숫자는 없으면 뺌).
/// 평소에는 템플릿(메뉴바 색에 맞춰 흑/백)이고, Claude가 90% 이상이면 게이지만 빨갛게 그립니다.
enum MenuBarImage {
    private static var cache: [String: NSImage] = [:]

    static func image(percent: Double?, claude: String?, codex: String?) -> NSImage {
        let gauge = GaugeIcon.image(percent: percent)
        let critical = !gauge.isTemplate
        if claude == nil, codex == nil { return gauge }
        let key = "\(Int(percent?.rounded() ?? -1))|\(claude ?? "")|\(codex ?? "-")"
        if let cached = cache[key] { return cached }
        if cache.count > 64 { cache.removeAll() }

        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
        let mark = codex == nil ? nil : NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: "Codex")?
            .withSymbolConfiguration(.init(pointSize: font.pointSize - 2, weight: .semibold))
        // 빨간 게이지일 때는 템플릿이 아니므로 글자는 그리는 순간의 메뉴바 모양에 맞는 색(labelColor)으로
        let color: NSColor = critical ? .labelColor : .black
        func text(_ string: String) -> NSAttributedString {
            NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color])
        }
        let claudeText = claude.map { text($0) }
        let codexText = codex.map { text($0) }
        let gap: CGFloat = 4, groupGap: CGFloat = 9
        let markSize = mark?.size ?? .zero
        var width = gauge.size.width
        if let codexText { width += groupGap + markSize.width + gap + codexText.size().width }
        if let claudeText { width += gap + claudeText.size().width }
        let height = max(gauge.size.height, ceil(font.ascender - font.descender) + 2)

        let image = NSImage(size: NSSize(width: ceil(width), height: height), flipped: false) { rect in
            var x: CGFloat = 0
            gauge.draw(in: NSRect(x: x, y: (rect.height - gauge.size.height) / 2, width: gauge.size.width, height: gauge.size.height))
            x += gauge.size.width
            let baseline = (rect.height - (font.ascender - font.descender)) / 2 - font.descender
            if let claudeText {
                x += gap
                claudeText.draw(at: NSPoint(x: x, y: baseline + font.descender))
                x += claudeText.size().width
            }
            guard let codexText else { return true }
            x += groupGap
            if let mark {
                let tinted = NSImage(size: markSize, flipped: false) { inner in
                    mark.draw(in: inner)
                    color.set()
                    inner.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: NSRect(x: x, y: (rect.height - markSize.height) / 2, width: markSize.width, height: markSize.height))
                x += markSize.width + gap
            }
            codexText.draw(at: NSPoint(x: x, y: baseline + font.descender))
            return true
        }
        image.isTemplate = !critical
        image.accessibilityDescription = [claude, codex.map { "Codex \($0)" }].compactMap { $0 }.joined(separator: ", ")
        cache[key] = image
        return image
    }
}

/// 메뉴바용 원형 게이지. 평소에는 템플릿 이미지(메뉴바 색에 맞춰 흑/백)로 그리고,
/// 90% 이상이면 한눈에 보이도록 빨간색으로 그립니다.
enum GaugeIcon {
    private static var cache: [Int: NSImage] = [:]

    static func image(percent: Double?) -> NSImage {
        let key = percent.map { Int($0.rounded()) } ?? -1
        if let cached = cache[key] { return cached }

        let critical = key >= 90
        let size = NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            let lineWidth: CGFloat = 2.2
            let ring = rect.insetBy(dx: lineWidth / 2 + 1, dy: lineWidth / 2 + 1)
            let center = NSPoint(x: rect.midX, y: rect.midY)

            let trackColor = critical ? NSColor.secondaryLabelColor : NSColor.black.withAlphaComponent(0.3)
            trackColor.setStroke()
            let track = NSBezierPath(ovalIn: ring)
            track.lineWidth = lineWidth
            track.stroke()

            if key > 0 {
                let arc = NSBezierPath()
                arc.appendArc(
                    withCenter: center,
                    radius: ring.width / 2,
                    startAngle: 90,
                    endAngle: 90 - 360 * CGFloat(min(key, 100)) / 100,
                    clockwise: true
                )
                arc.lineWidth = lineWidth
                arc.lineCapStyle = .round
                (critical ? NSColor.systemRed : NSColor.black).setStroke()
                arc.stroke()
            }
            return true
        }
        image.isTemplate = !critical
        cache[key] = image
        return image
    }
}
